/*
 * draw_icon.c — draws Pomodoro's icon: a round red tomato that is a kitchen
 * timer, with a dial's marks and a pointer.  lib/icon_draw does the drawing.
 *
 * Usage: draw_icon <size in pixels> <file.png>
 *
 * Space: y is up, the seam is at y = 0, and the front, where the pointer is,
 * faces +z.
 */
#include "icon_draw.h"

#include <stddef.h>

/* What a point of the surface is made of. */
enum {
    material_none,
    material_skin,
    material_leaf,
    material_enamel,         /* the marks and the pointer */
};

/* Half the tomato's width and height. */
static const float half_w = 1.0f, half_h = 0.90f;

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
base_color(vec p, int what)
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
 * gloss — how much a material shines.
 *
 * Inputs:
 *   what  — the material
 *   gleam — how nearly it reflects the light at the eye, 0..1
 *
 * Output:
 *   how much.
 */
static float
gloss(int what, float gleam)
{
    return what == material_skin ? 0.75f * powf(gleam, 60) + 0.10f * powf(gleam, 9) : 0.12f * powf(gleam, 20);
}

/*
 * main — draw the icon, seen from a little above and to one side, far off, so
 * that little converges.
 *
 * Output:
 *   icon_draw_main's.
 */
int
main(int argc, char **argv)
{
    static const icon_t icon = { scene, base_color, gloss, { 0.02f, 0.115f, 0 }, { 1.2f, 3.6f, 10.2f },
                                 0.1010f, 8.5f, 13.5f };

    return icon_draw_main(&icon, argc, argv);
}
