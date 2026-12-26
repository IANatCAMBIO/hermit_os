/*
 * icon_draw.c — draws an app's icon from a description of its shape.
 */
#include "icon_draw.h"

#include <ApplicationServices/ApplicationServices.h>
#include <dispatch/dispatch.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

enum { samples_across = 2 };        /* per pixel, each way */

/* One sample of the picture. */
typedef struct {
    vec color;
    vec normal;
    float depth;
    int part;                       /* 0 where there is only background */
} sample_t;

/* ── For describing a shape ─────────────────────────────────────────────── */

/*
 * lattice — a fixed pseudo-random number for a point of the integer grid.
 *
 * Inputs:
 *   x, y, z — the point
 *
 * Output:
 *   0..1.
 */
static float
lattice(int x, int y, int z)
{
    uint32_t h = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u + (uint32_t)z * 2147483647u;

    h = (h ^ (h >> 13)) * 1274126177u;
    return (float)((h ^ (h >> 16)) & 0xffff) / 65535.0f;
}

/*
 * noise — see icon_draw.h.
 */
float
noise(vec p)
{
    float total = 0, weight = 0.57f;

    for (int octave = 0; octave < 3; octave++) {
        int ix = (int)floorf(p.x), iy = (int)floorf(p.y), iz = (int)floorf(p.z);
        float fx = ramp(0, 1, p.x - (float)ix), fy = ramp(0, 1, p.y - (float)iy), fz = ramp(0, 1, p.z - (float)iz);
        float value = 0;

        for (int corner = 0; corner < 8; corner++) {
            int cx = corner & 1, cy = corner >> 1 & 1, cz = corner >> 2;

            value += lattice(ix + cx, iy + cy, iz + cz) * (cx ? fx : 1 - fx) * (cy ? fy : 1 - fy) * (cz ? fz : 1 - fz);
        }
        total += value * weight;
        weight *= 0.5f;
        p = scale(p, 2.03f);
    }
    return total;
}

/*
 * segment — see icon_draw.h.
 */
float
segment(vec p, vec a, vec b)
{
    vec pa = add(p, scale(a, -1)), ba = add(b, scale(a, -1));

    return length3(add(pa, scale(ba, -clamp01(dot(pa, ba) / dot(ba, ba)))));
}

/*
 * turned — see icon_draw.h.
 */
vec
turned(vec p, int count, float offset, int *index)
{
    float slice = 2 * (float)M_PI / (float)count;
    float angle = atan2f(p.x, p.z), nearest = roundf(angle / slice - offset);
    float rest = angle - (nearest + offset) * slice, rho = hypotf(p.x, p.z);

    if (index != NULL) {
        *index = (int)nearest;
    }
    return (vec){ rho * sinf(rest), p.y, rho * cosf(rest) };
}

/* ── Light ──────────────────────────────────────────────────────────────── */

/*
 * normal_at — which way the surface faces.
 *
 * Inputs:
 *   icon — the icon
 *   p    — a point on it
 *   e    — how far apart to measure: the detail it sees
 *
 * Output:
 *   the unit normal.
 */
static vec
normal_at(const icon_t *icon, vec p, float e)
{
    static const vec corners[] = { { 1, -1, -1 }, { -1, -1, 1 }, { -1, 1, -1 }, { 1, 1, 1 } };
    vec n = { 0, 0, 0 };

    for (int i = 0; i < 4; i++) {
        n = add(n, scale(corners[i], icon->scene(add(p, scale(corners[i], e))).distance));
    }
    return unit(n);
}

/*
 * shade — the colour of a point on the surface, lit.
 *
 * Inputs:
 *   icon — the icon
 *   p    — the point
 *   n    — its normal
 *   eye  — the unit direction from it to the eye
 *   what — its material
 *
 * Output:
 *   the colour, linear.
 */
static vec
shade(const icon_t *icon, vec p, vec n, vec eye, int what)
{
    const vec key = unit((vec){ -0.85f, 0.85f, 0.62f }), rim = unit((vec){ 0.95f, 0.15f, -0.25f });
    float open = 0, bend = 0, lit = 1;

    /* How open the point is to the sky, and how sharp the edge it is on. */
    for (int i = 1; i <= 4; i++) {
        float step = 0.045f * (float)i;

        open += (step - icon->scene(add(p, scale(n, step))).distance) / powf(1.7f, (float)i);
    }
    open = clamp01(1 - 3.4f * open);
    bend = clamp01(-icon->scene(add(p, scale(n, -0.030f))).distance > 0.0f
                   ? (0.030f + icon->scene(add(p, scale(n, -0.030f))).distance) * 45 : 0);

    /* Its shadow. */
    for (float t = 0.03f; t < 1.6f;) {
        float d = icon->scene(add(p, scale(key, t))).distance;

        lit = fminf(lit, 9 * d / t);
        if (lit < 0.01f) {
            break;
        }
        t += fmaxf(d * 0.6f, 0.008f);
    }
    lit = clamp01(lit);

    float facing = dot(n, key), diffuse = clamp01(facing) * lit;
    float sky = 0.5f + 0.5f * n.y, grazing = powf(1 - clamp01(dot(n, eye)), 3);
    float back = clamp01(dot(n, rim)) * (0.25f + 0.75f * grazing);
    float gleam = clamp01(dot(n, unit(add(key, eye))));
    vec base = icon->color(p, what);
    vec light = add(scale((vec){ 1.00f, 0.88f, 0.72f }, 2.3f * diffuse),
                    scale((vec){ 0.52f, 0.46f, 0.50f }, (0.25f + 0.55f * sky) * open));
    float gloss = icon->gloss(what, gleam);

    light = add(light, scale((vec){ 0.60f, 0.72f, 1.00f }, 0.9f * back * open));
    light = add(light, scale((vec){ 1.0f, 0.90f, 0.70f }, 1.2f * bend * diffuse));

    vec color = { base.x * light.x, base.y * light.y, base.z * light.z };

    color = scale(color, 0.35f + 0.65f * open);
    return add(color, scale((vec){ 1.0f, 0.86f, 0.74f }, gloss * lit));
}

/* ── The picture ────────────────────────────────────────────────────────── */

/*
 * trace — one sample: what the ray through it meets.
 *
 * Inputs:
 *   icon — the icon
 *   u, v — where on the picture, -1..1, v up
 *
 * Output:
 *   the sample.
 */
static sample_t
trace(const icon_t *icon, float u, float v)
{
    const vec from = add(icon->target, icon->eye);
    const vec ahead = unit(add(icon->target, scale(from, -1))), right = unit(cross(ahead, (vec){ 0, 1, 0 }));
    const vec up = cross(right, ahead);
    const vec ray = unit(add(ahead, add(scale(right, u * icon->half_view), scale(up, v * icon->half_view))));
    sample_t sample = { { 0, 0, 0 }, { 0, 0, 0 }, 1e6f, 0 };

    for (float t = icon->near; t < icon->far;) {
        vec p = add(from, scale(ray, t));
        hit_t hit = icon->scene(p);

        if (hit.distance < 0.0008f) {
            sample.normal = normal_at(icon, p, 0.0025f);
            sample.color = shade(icon, p, sample.normal, scale(ray, -1), hit.material);
            sample.depth = t;
            sample.part = hit.part;
            break;
        }
        t += hit.distance * 0.7f;
    }
    return sample;
}

/*
 * ink_at — how much ink a sample gets: all of it beside the background, less
 * between two parts or across a step in depth.
 *
 * Inputs:
 *   samples — the picture
 *   side    — how many samples across it is
 *   x, y    — the sample
 *   reach   — the outline's width, in samples
 *
 * Output:
 *   0..1.
 */
static float
ink_at(const sample_t *samples, int side, int x, int y, int reach)
{
    const sample_t *here = &samples[y * side + x];
    float ink = 0;

    for (int dy = -reach; dy <= reach; dy++) {
        for (int dx = -reach; dx <= reach; dx++) {
            int nx = x + dx, ny = y + dy;
            float away = hypotf((float)dx, (float)dy) / (float)reach;

            if (away > 1 || nx < 0 || ny < 0 || nx >= side || ny >= side) {
                continue;
            }
            const sample_t *there = &samples[ny * side + nx];

            if (there->part == 0) {
                ink = fmaxf(ink, 0.93f);
            } else if (away < 0.55f && (there->part != here->part || fabsf(there->depth - here->depth) > 0.12f)) {
                ink = fmaxf(ink, 0.72f);
            }
        }
    }
    return ink;
}

/*
 * encoded — a linear component as an sRGB byte, brightest parts eased in.
 *
 * Inputs:
 *   x — the component, 0 or more
 *
 * Output:
 *   0..1.
 */
static float
encoded(float x)
{
    x = x * (1 + x / 6.0f) / (1 + x * 0.72f);
    return clamp01(x <= 0.0031308f ? 12.92f * x : 1.055f * powf(x, 1 / 2.4f) - 0.055f);
}

/*
 * write_png — write the picture to a file.
 *
 * Inputs:
 *   pixels — RGBA bytes, premultiplied, top row first
 *   size   — its width and height
 *   path   — the file
 *
 * Output:
 *   whether it was written.
 */
static bool
write_png(uint8_t *pixels, int size, const char *path)
{
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, (size_t)size, (size_t)size, 8, (size_t)size * 4, space,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
    CGImageDestinationRef file = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
    bool written = false;

    if (file != NULL) {
        CGImageDestinationAddImage(file, image, NULL);
        written = CGImageDestinationFinalize(file);
        CFRelease(file);
    }
    CFRelease(url);
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return written;
}

/*
 * icon_draw_main — see icon_draw.h.
 */
int
icon_draw_main(const icon_t *icon, int argc, char **argv)
{
    const int size = argc == 3 ? atoi(argv[1]) : 0;

    if (size < 16 || size > 4096) {
        fprintf(stderr, "usage: %s <size in pixels, 16 to 4096> <file.png>\n", argv[0]);
        return 2;
    }
    const int side = size * samples_across, reach = (int)fmaxf(1, (float)side * 0.0052f);
    sample_t *samples = malloc((size_t)side * (size_t)side * sizeof *samples);
    uint8_t *pixels = malloc((size_t)size * (size_t)size * 4);

    if (samples == NULL || pixels == NULL) {
        fprintf(stderr, "%s: out of memory\n", argv[0]);
        return 1;
    }
    dispatch_apply((size_t)side, DISPATCH_APPLY_AUTO, ^(size_t row) {
        for (int x = 0; x < side; x++) {
            samples[row * (size_t)side + (size_t)x] = trace(icon, ((float)x + 0.5f) / (float)side * 2 - 1,
                                                            1 - ((float)row + 0.5f) / (float)side * 2);
        }
    });
    dispatch_apply((size_t)size, DISPATCH_APPLY_AUTO, ^(size_t row) {
        for (int x = 0; x < size; x++) {
            float sum[4] = { 0, 0, 0, 0 };

            for (int i = 0; i < samples_across * samples_across; i++) {
                int sx = x * samples_across + i % samples_across, sy = (int)row * samples_across + i / samples_across;
                const sample_t *sample = &samples[sy * side + sx];

                if (sample->part != 0) {
                    vec color = blend(sample->color, (vec){ 0.010f, 0.005f, 0.003f }, ink_at(samples, side, sx, sy, reach));

                    sum[0] += encoded(color.x);
                    sum[1] += encoded(color.y);
                    sum[2] += encoded(color.z);
                    sum[3] += 1;
                }
            }
            for (int c = 0; c < 4; c++) {
                pixels[(row * (size_t)size + (size_t)x) * 4 + (size_t)c] =
                    (uint8_t)lroundf(sum[c] / (samples_across * samples_across) * 255);
            }
        }
    });

    bool written = write_png(pixels, size, argv[2]);

    if (!written) {
        fprintf(stderr, "%s: could not write %s\n", argv[0], argv[2]);
    }
    free(samples);
    free(pixels);
    return written ? 0 : 1;
}
