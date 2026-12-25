/*
 * motion_test.c — the motion detector on drawn images.
 */
#include "motion.h"

#include <stdlib.h>

#include "test_check.h"

enum { width = 960, height = 540 };

static uint8_t image[width * height];

/*
 * draw — a flat room with one brighter box in it, plus some sensor noise.
 *
 * Inputs:
 *   room       — the room's brightness
 *   x, y, w, h — the box; w = 0 for none
 */
static void
draw(int room, int x, int y, int w, int h)
{
    for (int i = 0; i < width * height; i++) {
        int col = i % width, row = i / width;
        bool inside = col >= x && col < x + w && row >= y && row < y + h;

        image[i] = (uint8_t)(room + rand() % 11 + (inside ? 40 : 0));
    }
}

/*
 * look — run the drawn image through a model.
 *
 * Inputs:
 *   model — the model
 *
 * Output:
 *   the largest moving object.
 */
static motion_object_t
look(motion_model_t *model)
{
    return motion_update(model, image, width, height, width);
}

/*
 * settle — teach a fresh model the empty room.
 *
 * Inputs:
 *   model — receives the settled model
 */
static void
settle(motion_model_t *model)
{
    *model = (motion_model_t){ 0 };
    for (int i = 0; i < MOTION_SETTLE_IMAGES; i++) {
        draw(20, 0, 0, 0, 0);
        look(model);
    }
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when all passed, 1 otherwise.
 */
int
main(void)
{
    static motion_model_t model;
    motion_object_t object;

    settle(&model);
    draw(20, 0, 0, 0, 0);
    check(look(&model).area == 0, "an empty, noisy room has no motion");

    draw(20, 480, 180, 120, 300);
    object = look(&model);
    check(object.area > 0.06 && object.area < 0.08, "a person-sized box has its own size");
    check(object.left > 0.48 && object.left < 0.52 && object.top > 0.31 && object.top < 0.35,
          "and its own place");

    settle(&model);
    draw(20, 100, 480, 60, 40);
    object = look(&model);
    check(object.area > 0 && object.area < 0.01, "a cat-sized box is small");

    settle(&model);
    draw(45, 0, 0, 0, 0);
    check(look(&model).area == 0, "a change of exposure is not motion");

    settle(&model);
    for (int i = 0; i < 300; i++) {
        draw(20, 480, 180, 120, 300);
        object = look(&model);
    }
    check(object.area == 0, "something left standing becomes part of the room");

    model = (motion_model_t){ 0 };
    for (int i = 0; i < 100; i++) {
        draw(20, 480, 180, i % 2 ? 120 : 0, 300);
        object = look(&model);
    }
    check(object.area == 0, "blinking lights are learned");

    check(motion_update(&model, image, 10, 10, 10).area == 0, "an image smaller than the grid is ignored");
    return check_result();
}
