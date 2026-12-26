/*
 * sounds.m — see sounds.h.
 */
#import "sounds.h"

#import <AVFoundation/AVFoundation.h>
#import <Cocoa/Cocoa.h>

/*
 * ticking_player — the looping recording, loaded when first needed.
 *
 * Output:
 *   its player; nil, once logged, if the bundle's file cannot be played.
 */
static AVAudioPlayer *
ticking_player(void)
{
    static AVAudioPlayer *player;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"ticking" withExtension:@"mp3"];
        NSError *error = nil;

        player = url == nil ? nil : [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&error];
        player.numberOfLoops = -1;
        if (player == nil) {
            NSLog(@"the ticking cannot be played: %@", error.localizedDescription ?: @"ticking.mp3 is missing");
        }
    });
    return player;
}

/* sounds_set_ticking — see sounds.h. */
void
sounds_set_ticking(BOOL on)
{
    static BOOL ticking;

    if (on == ticking) {
        return;
    }
    ticking = on;
    if (on) {
        [ticking_player() play];
    } else {
        [ticking_player() stop];
        ticking_player().currentTime = 0;
    }
}

/* sounds_ring — see sounds.h. */
void
sounds_ring(enum pomodoro_event event)
{
    [[NSSound soundNamed:event == POMODORO_EVENT_WORK_ENDED ? @"Glass" : @"Blow"] play];
}
