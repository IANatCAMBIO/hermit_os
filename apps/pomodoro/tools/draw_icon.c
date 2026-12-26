/*
 * draw_icon.c — draws Pomodoro's icon: a round red tomato that is a kitchen
 * timer, with a dial's marks and a pointer, inked as the other apps' icons are.
 *
 * Usage: draw_icon <size in pixels> <file.png>
 *
 * The timer is a signed distance field (a function giving the distance from
 * any point to its surface), drawn by marching a ray through it for every
 * sample.  The picture is then inked: a dark line wherever two parts meet
 * and around the outside.  The background is transparent.
 *
 * Space: y is up, the seam is at y = 0, and the front, where the
 * pointer is, faces +z.
 */
#include <ApplicationServices/ApplicationServices.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

enum { samples_across = 2 };        /* per pixel, each way */

typedef struct {
    float x, y, z;
} vec;

/* What a point of the surface is made of. */
typedef enum {
    material_none,
    material_skin,
    material_leaf,
    material_enamel,         /* the marks and the pointer */
} material_t;

/* The nearest surface: how far, what it is, and which part, for the ink. */
typedef struct {
    float distance;
    material_t material;
    int part;
} hit_t;

/* One sample of the picture. */
typedef struct {
    vec color;
    vec normal;
    float depth;
    int part;                       /* 0 where there is only background */
} sample_t;

/* Half the tomato's width and height. */
static const float half_w = 1.0f, half_h = 0.90f;

/* ── Vectors and noise ──────────────────────────────────────────────────── */

/* add, scale, dot, length3, unit, cross — the usual operations. */
static inline vec add(vec a, vec b) { return (vec){ a.x + b.x, a.y + b.y, a.z + b.z }; }
static inline vec scale(vec a, float k) { return (vec){ a.x * k, a.y * k, a.z * k }; }
static inline float dot(vec a, vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline float length3(vec a) { return sqrtf(dot(a, a)); }
static inline vec unit(vec a) { return scale(a, 1.0f / fmaxf(length3(a), 1e-9f)); }
static inline vec
cross(vec a, vec b)
{
    return (vec){ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x };
}

/* clamp01, blend, ramp — hold to 0..1; mix two colours; a smooth step. */
static inline float clamp01(float x) { return x < 0 ? 0 : x > 1 ? 1 : x; }
static inline vec blend(vec a, vec b, float t) { return add(scale(a, 1 - t), scale(b, t)); }
static inline float
ramp(float from, float to, float x)
{
    float t = clamp01((x - from) / (to - from));

    return t * t * (3 - 2 * t);
}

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
 * noise — smooth noise, three octaves of it.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   about 0..1.
 */
static float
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

/* ── The shape ──────────────────────────────────────────────────────────── */

/*
 * tomato_distance — the distance to the plain tomato, near enough to march
 * by: a squashed ball, faintly ribbed, with a hollow at the top.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   the distance, negative inside.
 */
static float
tomato_distance(vec p)
{
    float rho = hypotf(p.x, p.z), high = ramp(-0.2f, 0.8f, p.y);
    float rib = 1 + 0.045f * high * powf(fabsf(cosf(atan2f(p.x, p.z) * 2.5f + 0.5f)), 6);
    float y = p.y + 0.20f * high * expf(-rho * rho / 0.09f);
    vec q = { p.x * rib / half_w, y / half_h, p.z * rib / half_w };
    vec g = { q.x / half_w, q.y / half_h, q.z / half_w };
    float k = length3(q);

    return k * (k - 1) / fmaxf(length3(g), 1e-6f);
}

/*
 * segment — the distance to a line between two points.
 *
 * Inputs:
 *   p    — where
 *   a, b — its ends
 *
 * Output:
 *   the distance.
 */
static float
segment(vec p, vec a, vec b)
{
    vec pa = add(p, scale(a, -1)), ba = add(b, scale(a, -1));

    return length3(add(pa, scale(ba, -clamp01(dot(pa, ba) / dot(ba, ba)))));
}

/*
 * turned — a point turned about the axis into the nearest of a number of
 * equal slices, so that one thing drawn at the front appears in every slice.
 *
 * Inputs:
 *   p      — where
 *   count  — how many slices
 *   offset — how far the first is from the front, in slices
 *   index  — receives which slice; may be NULL
 *
 * Output:
 *   the point.
 */
static vec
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

/*
 * triangle — the distance to an upright equilateral triangle, in the plane.
 *
 * Inputs:
 *   x, y — where, from its centre
 *   r    — from its centre to the middle of a side
 *
 * Output:
 *   the distance to the nearest side's line, negative inside.
 */
static float
triangle(float x, float y, float r)
{
    return fmaxf(fabsf(x) * 0.866f + y * 0.5f, -y) - r;
}

/*
 * nearer — keep the nearer of a surface and another.
 *
 * Inputs:
 *   hit      — the nearest so far; updated
 *   distance — the other's distance
 *   material — its material
 *   part     — which part it is
 */
static inline void
nearer(hit_t *hit, float distance, material_t material, int part)
{
    if (distance < hit->distance) {
        *hit = (hit_t){ distance, material, part };
    }
}

/*
 * scene — the whole timer.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   the nearest surface.
 */
static hit_t
scene(vec p)
{
    const float body = tomato_distance(p), rho = hypotf(p.x, p.z);
    float skin = body;
    hit_t hit = { 1e9f, material_none, 0 };

    /* The seam the upper half turns on, and the marks above it. */
    if (fabsf(body) < 0.15f && fabsf(p.y) < 0.6f) {
        int index;
        vec q = turned(p, 26, 0, &index);
        float top = index % 2 == 0 ? 0.36f : 0.25f;
        float mark = segment((vec){ q.x, p.y, 0 }, (vec){ 0, 0.14f, 0 }, (vec){ 0, top, 0 }) - 0.034f;

        skin += 0.028f * (1 - ramp(0.010f, 0.026f, fabsf(p.y)));
        nearer(&hit, fmaxf(mark, fabsf(body) - 0.013f), material_enamel, 2);
        if (p.z > 0) {
            float pointer = triangle(p.x, p.y + 0.29f, 0.075f) - 0.020f;

            nearer(&hit, fmaxf(pointer, fabsf(body) - 0.018f), material_enamel, 3);
        }
    }
    nearer(&hit, skin, material_skin, 1);

    /* Six leaves lying on it, their tips lifting, and the stalk. */
    if (p.y > 0) {
        vec q = turned(p, 6, 0.5f, NULL);
        float along = clamp01(rho / 0.80f);
        float half = 0.21f * powf(1 - along, 0.85f) * ramp(-0.35f, 0.45f, along);
        float lift = 0.030f + 0.13f * powf(along, 4) - 0.25f * fmaxf(half - fabsf(q.x), 0) * fabsf(q.x);
        float leaf = fmaxf(fmaxf(fabsf(q.x) - half, rho - 0.80f), fabsf(body - lift) - 0.024f);
        float bend = 0.10f * ramp(0.65f, 1.15f, p.y);
        float stalk = segment(p, (vec){ bend, 0.60f, 0 }, (vec){ bend, 1.08f, 0 }) - 0.060f
                    - 0.030f * ramp(0.95f, 1.10f, p.y);

        nearer(&hit, leaf * 0.7f, material_leaf, 4);
        nearer(&hit, stalk * 0.8f, material_leaf, 5);
    }
    return hit;
}

/*
 * normal_at — which way the surface faces.
 *
 * Inputs:
 *   p — a point on it
 *   e — how far apart to measure: the detail it sees
 *
 * Output:
 *   the unit normal.
 */
static vec
normal_at(vec p, float e)
{
    static const vec corners[] = { { 1, -1, -1 }, { -1, -1, 1 }, { -1, 1, -1 }, { 1, 1, 1 } };
    vec n = { 0, 0, 0 };

    for (int i = 0; i < 4; i++) {
        n = add(n, scale(corners[i], scene(add(p, scale(corners[i], e))).distance));
    }
    return unit(n);
}

/* ── Colour ─────────────────────────────────────────────────────────────── */

/*
 * base_color — the colour of a material before it is lit.
 *
 * Inputs:
 *   p    — a point on the surface
 *   what — its material
 *
 * Output:
 *   the colour, linear.
 */
static vec
base_color(vec p, material_t what)
{
    float mottle = noise(scale(p, 5));

    switch (what) {
    case material_leaf:
        return blend((vec){ 0.030f, 0.120f, 0.018f }, (vec){ 0.110f, 0.290f, 0.040f }, ramp(0.3f, 0.7f, mottle));
    case material_enamel:
        return (vec){ 0.78f, 0.62f, 0.40f };
    default:
        return blend((vec){ 0.460f, 0.016f, 0.009f }, (vec){ 0.540f, 0.026f, 0.011f }, ramp(0.3f, 0.7f, mottle));
    }
}

/*
 * shade — the colour of a point on the surface, lit.
 *
 * Inputs:
 *   p    — the point
 *   n    — its normal
 *   eye  — the unit direction from it to the eye
 *   what — its material
 *
 * Output:
 *   the colour, linear.
 */
static vec
shade(vec p, vec n, vec eye, material_t what)
{
    const vec key = unit((vec){ -0.85f, 0.85f, 0.62f }), rim = unit((vec){ 0.95f, 0.15f, -0.25f });
    float open = 0, bend = 0, lit = 1;

    /* How open the point is to the sky, and how sharp the edge it is on. */
    for (int i = 1; i <= 4; i++) {
        float step = 0.045f * (float)i;

        open += (step - scene(add(p, scale(n, step))).distance) / powf(1.7f, (float)i);
    }
    open = clamp01(1 - 3.4f * open);
    bend = clamp01(-scene(add(p, scale(n, -0.030f))).distance > 0.0f
                   ? (0.030f + scene(add(p, scale(n, -0.030f))).distance) * 45 : 0);

    /* Its shadow. */
    for (float t = 0.03f; t < 1.6f;) {
        float d = scene(add(p, scale(key, t))).distance;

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
    vec base = base_color(p, what);
    vec light = add(scale((vec){ 1.00f, 0.88f, 0.72f }, 2.3f * diffuse),
                    scale((vec){ 0.52f, 0.46f, 0.50f }, (0.25f + 0.55f * sky) * open));
    float gloss = what == material_skin ? 0.75f * powf(gleam, 60) + 0.10f * powf(gleam, 9) : 0.12f * powf(gleam, 20);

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
 *   u, v — where on the picture, -1..1, v up
 *
 * Output:
 *   the sample.
 */
static sample_t
trace(float u, float v)
{
    /* From a little above and to one side, far off, so that little converges. */
    const vec target = { 0.02f, 0.115f, 0 }, from = add(target, (vec){ 1.2f, 3.6f, 10.2f });
    const vec ahead = unit(add(target, scale(from, -1))), right = unit(cross(ahead, (vec){ 0, 1, 0 }));
    const vec up = cross(right, ahead);
    const float half_view = 0.1010f;
    const vec ray = unit(add(ahead, add(scale(right, u * half_view), scale(up, v * half_view))));
    sample_t sample = { { 0, 0, 0 }, { 0, 0, 0 }, 1e6f, 0 };

    for (float t = 8.5f; t < 13.5f;) {
        vec p = add(from, scale(ray, t));
        hit_t hit = scene(p);

        if (hit.distance < 0.0008f) {
            sample.normal = normal_at(p, 0.0025f);
            sample.color = shade(p, sample.normal, scale(ray, -1), hit.material);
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
 * main — draw the icon.
 *
 * Output:
 *   0 when the file was written, 1 otherwise, 2 on bad usage.
 */
int
main(int argc, char **argv)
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
            samples[row * (size_t)side + (size_t)x] = trace(((float)x + 0.5f) / (float)side * 2 - 1,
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
