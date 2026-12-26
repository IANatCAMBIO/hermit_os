/*
 * icon_draw.h — draws an app's icon from a description of its shape, inked as
 * the other apps' painted icons are.
 *
 * The shape is a signed distance field (a function giving the distance from
 * any point to its surface), drawn by marching a ray through it for every
 * sample.  The picture is then inked: a dark line wherever two parts meet and
 * around the outside.  The background is transparent.
 *
 * An app's tools/draw_icon.c says what the shape is and what it is made of,
 * and gives that to icon_draw_main; lib/make/draw_icon.mk builds and runs it.
 *
 * Space: y is up, and the front faces +z.  Colours are linear.
 */
#ifndef ICON_DRAW_H
#define ICON_DRAW_H

#include <math.h>

typedef struct {
    float x, y, z;
} vec;

/* The nearest surface: how far, what it is made of (the app's own numbers),
 * and which part it is, from 1, for the ink. */
typedef struct {
    float distance;
    int material;
    int part;
} hit_t;

/* An icon. */
typedef struct {
    /* scene — the nearest surface to a point. */
    hit_t (*scene)(vec p);
    /* color — the colour of a material at a point, before it is lit. */
    vec (*color)(vec p, int material);
    /* gloss — how much a material shines, given how nearly it reflects the
     * light at the eye, 0..1. */
    float (*gloss)(int material, float gleam);
    vec target;                 /* the middle of the picture                    */
    vec eye;                    /* where it is seen from, relative to that      */
    float half_view;            /* half the picture's width, per unit of depth  */
    float near, far;            /* the depths between which everything is       */
} icon_t;

/* ── Vectors ────────────────────────────────────────────────────────────── */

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

/* ── For describing a shape ─────────────────────────────────────────────── */

/*
 * noise — smooth noise, three octaves of it.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   about 0..1.
 */
float noise(vec p);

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
float segment(vec p, vec a, vec b);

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
vec turned(vec p, int count, float offset, int *index);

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
nearer(hit_t *hit, float distance, int material, int part)
{
    if (distance < hit->distance) {
        *hit = (hit_t){ distance, material, part };
    }
}

/* ── Drawing ────────────────────────────────────────────────────────────── */

/*
 * icon_draw_main — the whole of a program "draw_icon <size in pixels>
 * <file.png>".
 *
 * Inputs:
 *   icon       — the icon
 *   argc, argv — main's
 *
 * Output:
 *   main's: 0 when the file was written, 1 otherwise, 2 on bad usage.
 */
int icon_draw_main(const icon_t *icon, int argc, char **argv);

#endif /* ICON_DRAW_H */
