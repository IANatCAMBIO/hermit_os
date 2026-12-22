#!/bin/zsh
# =============================================================================
# generate.sh — has Gemini paint the file-type art listed in types.tsv, one
# picture per message, through the Hermit OS Browser control socket.
#
# Usage:   generate.sh TAB_ID [extension ...]     (default: every type)
#   TAB_ID — a Browser tab open on the Gemini chat that sets the style
# Output:  art/<extension>.png, 800x800 with a transparent background.
#          Art that exists is skipped, so a stopped run resumes; delete a
#          file to have it painted again.
# Exit:    0 all present, 1 some types failed, 2 Gemini reported a limit or
#          the tab cannot be driven (stops at once).
# Needs:   curl, jq, sips; Browser running with its control socket on.
# =============================================================================
setopt no_nomatch
here=${0:A:h}
sock="$HOME/Library/Application Support/Hermit OS/browser/control.sock"
tab=$1
[[ -n $tab ]] || { echo "usage: generate.sh TAB_ID [extension ...]" >&2; exit 2; }
shift
wait_seconds=240
work=$(mktemp -d) || exit 2
trap 'rm -rf $work' EXIT

# page_eval — runs JavaScript ($1, with $2 as the string `arg`) in the tab;
# prints the JSON answer.
page_eval() {
    jq -n --arg js "$1" --arg arg "$2" '{js: ("const arg=" + ($arg|tojson) + ";" + $js)}' |
        curl -s -m 60 --unix-socket "$sock" -X POST "http://browser/tabs/$tab/eval" \
             -H 'Content-Type: application/json' -d @-
}

# reload_page — reloads the tab, for a page that stopped answering, and gives
# the chat time to come back.
reload_page() {
    curl -s -m 60 --unix-socket "$sock" -X POST "http://browser/tabs/$tab/reload" >/dev/null
    sleep 15
}

send_js='
const box = document.querySelector("div.ql-editor[contenteditable=true]");
if (!box) throw new Error("no prompt box");
box.focus();
document.execCommand("selectAll");
document.execCommand("insertText", false, arg);
await new Promise(r => setTimeout(r, 600));
if (!box.innerText.includes(arg.slice(0, 60))) throw new Error("prompt not entered");
const before = document.querySelectorAll("model-response").length;
const send = document.querySelector("button[aria-label=\"Send message\"]");
if (!send) throw new Error("no send button");
send.click();
return before;'

# State of the reply after the first arg replies: busy, image or text. Gemini
# answers at 800 or 2048 px; the picture is handed over at 800.
poll_js='
const all = document.querySelectorAll("model-response");
if (all.length <= Number(arg)) return {state: "busy"};
const last = all[all.length - 1];
const img = [...last.querySelectorAll("img.image")].find(i => i.complete && i.naturalWidth > 400);
const stop = [...document.querySelectorAll("button[aria-label]")]
    .some(b => /^stop/i.test(b.getAttribute("aria-label")));
if (stop) return {state: "busy"};
if (!img) return {state: "text", text: last.innerText.slice(0, 600)};
const c = document.createElement("canvas");
c.width = c.height = 800;
const x = c.getContext("2d");
x.imageSmoothingQuality = "high";
x.drawImage(img, 0, 0, 800, 800);
const d = x.getImageData(0, 0, c.width, c.height).data, w = c.width, h = c.height;
let clear = 0;
for (let k = 3; k < d.length; k += 4) if (d[k] === 0) clear++;
const a = (px, py) => d[(py * w + px) * 4 + 3];
return {state: "image", w: img.naturalWidth, h: img.naturalHeight, clear: clear / (w * h),
        corners: a(0, 0) + a(w - 1, 0) + a(0, h - 1) + a(w - 1, h - 1),
        png: c.toDataURL("image/png").split(",")[1]};'

# paint — one attempt at type $1, object $2.
# Returns 0 saved, 1 failed, 2 stop the run.
paint() {
    local prompt answer before state text checks deadline other quiet=0
    prompt="Create one image: a fantasy game item icon of $2. Match the hand-painted style, thick dark outline, rich color and lighting of the icons above, but with NO nameplate or text label. One single centered object with a bold, simple silhouette that is still recognizable when tiny, filling most of an 800x800 square, on a fully transparent background with no ground shadow. No letters, numbers, words or logos anywhere in the image."
    answer=$(page_eval "$send_js" "$prompt")
    before=$(jq -r '.value // empty' <<< "$answer")
    [[ -n $before ]] || { echo "$1: cannot send: $answer" >&2; return 2; }
    deadline=$((SECONDS + wait_seconds))
    while (( SECONDS < deadline )); do
        sleep 3
        page_eval "$poll_js" "$before" > $work/reply.json
        state=$(jq -r '.value.state // "error"' $work/reply.json)
        [[ $state == image ]] && break
        # A reply can show text for a moment before its image arrives.
        if [[ $state == text ]]; then
            (( ++quiet >= 7 )) && break
        else
            quiet=0
        fi
    done
    if [[ $state != image ]]; then
        text=$(jq -r '.value.text // .error // "timed out"' $work/reply.json)
        echo "$1: no image ($state): $text" >&2
        grep -qiE 'limit|quota|too many|try again (later|tomorrow)|upgrade' <<< "$text" && return 2
        [[ $state == text ]] || reload_page
        return 1
    fi
    checks=$(jq -r '.value | if .w == .h and .w >= 800 and .corners < 40 and
                    .clear > 0.05 and .clear < 0.9 then "ok"
                    else "\(.w)x\(.h) clear \(.clear) corners \(.corners)" end' $work/reply.json)
    [[ $checks == ok ]] || { echo "$1: rejected: $checks" >&2; return 1; }
    jq -r '.value.png' $work/reply.json | /usr/bin/base64 -D > $work/art.png
    [[ $(sips -g pixelWidth $work/art.png 2>/dev/null) == *": 800" ]] || {
        echo "$1: could not save the picture" >&2; return 2; }
    for other in $here/art/*.png(N); do
        cmp -s $other $work/art.png || continue
        echo "$1: rejected: same picture as ${other:t}" >&2
        return 1
    done
    mv $work/art.png $here/art/$1.png
}

failed=()
while IFS=$'\t' read -r ext other_exts object; do
    [[ $ext == \#* || -z $object ]] && continue
    (( $# == 0 || ${@[(Ie)$ext]} )) || continue
    [[ -s $here/art/$ext.png ]] && continue
    started=$SECONDS
    paint $ext "$object"; code=$?
    (( code == 1 )) && { paint $ext "$object"; code=$?; }
    (( code == 2 )) && { echo "stopped at $ext" >&2; exit 2; }
    if (( code == 0 )); then echo "$ext: saved in $((SECONDS - started)) s"; else failed+=($ext); fi
done < $here/types.tsv
(( $#failed == 0 )) || { echo "failed: $failed" >&2; exit 1; }
