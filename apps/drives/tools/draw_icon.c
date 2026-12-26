/*
 * draw_icon.c — draws Drives' icon: an oak cask with bronze hoops, resting in
 * a cloud.  A cylinder is the old sign for a disk; this one is held up by the
 * cloud its contents are in.  lib/icon_draw does the drawing.
 *
 * Usage: draw_icon <size in pixels> <file.png> [cask]
 *
 * With "cask" it is the cask alone, filling the picture, for the menu bar,
 * where the cloud would leave it too small.
 *
 * Space: y is up, the middle of the cask is at the origin, and the front,
 * where the bung is, faces +z.
 */
#include "icon_draw.h"

#include <stddef.h>
#include <string.h>

/* What a point of the surface is made of. */
enum {
    material_none,
    material_oak,           /* the staves */
    material_lid,
    material_bronze,
    material_cloud,
};

/* The parts, for the ink. */
enum { part_staves = 1, part_lid, part_hoops, part_rivets, part_bung, part_cloud };

enum { stave_count = 18 };

/* Half the cask's height, and how far down the lid is set. */
static const float half_h = 0.86f, lid_depth = 0.10f;

/* A puff of the cloud. */
typedef struct {
    vec middle;
    float r;
} puff_t;

/* ── The shape ──────────────────────────────────────────────────────────── */

/*
 * cask_radius — how wide the cask is: widest at the middle.
 *
 * Inputs:
 *   y — at this height
 *
 * Output:
 *   the radius.
 */
static float
cask_radius(float y)
{
    return 0.76f - 0.17f * (y / half_h) * (y / half_h);
}

/*
 * cloud_distance — the distance to the cloud: puffs run together.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   the distance.
 */
static float
cloud_distance(vec p)
{
    static const puff_t puffs[] = {
        { { -0.92f, -0.70f, 0.22f }, 0.34f }, { { -0.58f, -0.78f, 0.62f }, 0.31f },
        { { -0.14f, -0.86f, 0.82f }, 0.33f }, { { 0.36f, -0.80f, 0.76f }, 0.35f },
        { { 0.84f, -0.72f, 0.36f }, 0.37f },  { { -1.28f, -0.90f, 0.16f }, 0.23f },
        { { 1.24f, -0.88f, 0.20f }, 0.26f },  { { 0.80f, -0.46f, -0.30f }, 0.36f },
        { { -0.80f, -0.40f, -0.26f }, 0.36f }, { { -1.12f, -0.62f, -0.10f }, 0.24f },
        { { 1.10f, -0.62f, -0.06f }, 0.26f }, { { -0.74f, -0.56f, 0.52f }, 0.19f },
        { { 0.64f, -0.60f, 0.66f }, 0.20f },  { { 0.12f, -0.98f, 0.98f }, 0.24f },
        { { -0.48f, -0.98f, 0.86f }, 0.22f }, { { 0.70f, -0.96f, 0.72f }, 0.25f },
        { { -0.92f, -0.96f, 0.54f }, 0.23f }, { { 0.00f, -0.98f, 0.20f }, 0.62f },
    };
    const float soft = 0.075f;
    float nearest = 10;      /* no more than this: a huge one would swallow the rest in the mixing */

    for (size_t i = 0; i < sizeof puffs / sizeof puffs[0]; i++) {
        float d = length3(add(p, scale(puffs[i].middle, -1))) - puffs[i].r;
        float mix = clamp01(0.5f + 0.5f * (nearest - d) / soft);

        nearest = nearest * (1 - mix) + d * mix - soft * mix * (1 - mix);
    }
    if (nearest < 0.15f) {
        nearest += 0.075f * (0.5f - noise(scale(p, 4.2f)));     /* billows */
    }
    return fmaxf(nearest, -1.16f - p.y) * 0.8f;     /* flat underneath */
}

/*
 * cask — the cask.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   the nearest surface.
 */
static hit_t
cask(vec p)
{
    static const float hoops[] = { 0.70f, 0.34f, -0.34f, -0.70f };
    const float rho = hypotf(p.x, p.z), side = rho - cask_radius(p.y);
    vec stave = turned(p, stave_count, 0.5f, NULL);
    float gap = rho * sinf((float)M_PI / stave_count) - fabsf(stave.x);
    float groove = 0.022f * (1 - ramp(0.0f, 0.022f, gap));
    float wood = fmaxf(side + groove, fabsf(p.y) - half_h);
    float well = fmaxf(rho - cask_radius(half_h) + 0.085f, half_h - lid_depth - p.y);
    float seam = fabsf(p.x * 0.94f + p.z * 0.34f);
    float plank = fabsf(seam - 0.32f * roundf(seam / 0.32f - 0.5f) - 0.16f);
    float lid = p.y - half_h + lid_depth - 0.004f + 0.018f * (1 - ramp(0.004f, 0.018f, plank));
    hit_t hit = { 1e9f, material_none, 0 };

    nearer(&hit, fmaxf(wood, -well) * 0.8f, material_oak, part_staves);
    nearer(&hit, fmaxf(fmaxf(lid, -p.y), rho - cask_radius(half_h) + 0.080f) * 0.8f, material_lid, part_lid);
    for (size_t i = 0; i < sizeof hoops / sizeof hoops[0]; i++) {
        float hoop = fmaxf(fabsf(p.y - hoops[i]) - 0.078f, fabsf(side - 0.012f) - 0.020f) - 0.008f;
        vec around = turned(p, 9, 0.12f, NULL);
        vec rivet = { around.x, p.y - hoops[i], around.z - cask_radius(hoops[i]) - 0.030f };

        nearer(&hit, hoop * 0.8f, material_bronze, part_hoops);
        nearer(&hit, length3(rivet) - 0.034f, material_bronze, part_rivets);
    }
    if (p.z > 0) {
        float bung = hypotf(p.x, p.y);
        float ring = hypotf(bung - 0.135f, p.z - cask_radius(0) - 0.004f) - 0.036f;
        vec knob = { p.x, p.y, (p.z - cask_radius(0)) * 1.6f };

        nearer(&hit, ring, material_bronze, part_bung);
        nearer(&hit, (length3(knob) - 0.105f) * 0.6f, material_lid, part_lid);
    }
    return hit;
}

/*
 * cask_in_cloud — the cask and the cloud.
 *
 * Inputs:
 *   p — where
 *
 * Output:
 *   the nearest surface.
 */
static hit_t
cask_in_cloud(vec p)
{
    hit_t hit = cask(p);

    nearer(&hit, cloud_distance(p), material_cloud, part_cloud);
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
    const vec dark = { 0.085f, 0.028f, 0.010f }, light = { 0.330f, 0.130f, 0.045f };
    float mottle = noise(scale(p, 6));

    switch (what) {
    case material_oak: {
        /* The grain runs up each stave, and no two are the same wood. */
        int index;
        vec stave = turned(p, stave_count, 0.5f, &index);
        float grain = noise((vec){ stave.x * 34 + (float)index * 7.3f, p.y * 2.6f, (float)index * 3.1f });
        float tone = noise((vec){ (float)index * 5.7f, 0.5f, 0.5f });

        return blend(dark, light, ramp(0.25f, 0.80f, 0.62f * grain + 0.38f * tone));
    }
    case material_lid:
        return blend(dark, light, ramp(0.20f, 0.75f, noise((vec){ (p.x * 0.94f + p.z * 0.34f) * 30, p.y * 8,
                                                                  (p.z * 0.94f - p.x * 0.34f) * 2.6f })));
    case material_bronze:
        return blend((vec){ 0.105f, 0.058f, 0.028f }, (vec){ 0.310f, 0.180f, 0.075f }, ramp(0.25f, 0.75f, mottle));
    default:
        return blend((vec){ 0.36f, 0.45f, 0.60f }, (vec){ 0.80f, 0.79f, 0.75f },
                     ramp(-1.15f, -0.55f, p.y + 0.30f * (mottle - 0.5f)));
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
    switch (what) {
    case material_bronze:
        return 0.80f * powf(gleam, 34) + 0.12f * powf(gleam, 6);
    case material_cloud:
        return 0;
    default:
        return 0.10f * powf(gleam, 16);
    }
}

/*
 * main — draw the icon, seen from above so that the lid shows.
 *
 * Output:
 *   icon_draw_main's.
 */
int
main(int argc, char **argv)
{
    static const icon_t icon = { cask_in_cloud, base_color, gloss, { 0.01f, -0.27f, 0.05f }, { 1.5f, 5.0f, 9.6f },
                                 0.1420f, 8.4f, 13.6f };
    static const icon_t alone = { cask, base_color, gloss, { 0, -0.02f, 0 }, { 1.5f, 5.0f, 9.6f },
                                  0.1010f, 8.4f, 13.6f };

    if (argc == 4 && strcmp(argv[3], "cask") == 0) {
        return icon_draw_main(&alone, argc - 1, argv);
    }
    return icon_draw_main(&icon, argc, argv);
}
