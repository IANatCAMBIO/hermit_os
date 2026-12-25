/*
 * motion.c — see motion.h.
 */
#include "motion.h"

#include <math.h>
#include <stdbool.h>
#include <string.h>

/* A cell has changed when it is this many brightness levels from normal ... */
static const float min_change = 8.0f;
/* ... and this many times further than it usually strays. */
static const float flicker_factor = 3.0f;
/* How fast the room is relearned: about 10 s at 5 images a second, so a
 * present left under the tree soon belongs to the room. */
static const float learn_rate = 0.02f;

/*
 * shrink — average an image down to the grid.
 *
 * Inputs:
 *   luma, width, height, stride — as motion_update
 *   cells — receives MOTION_CELLS averages
 */
static void
shrink(const uint8_t *luma, size_t width, size_t height, size_t stride, float *cells)
{
    for (size_t row = 0; row < MOTION_ROWS; row++) {
        size_t y0 = row * height / MOTION_ROWS, y1 = (row + 1) * height / MOTION_ROWS;

        for (size_t col = 0; col < MOTION_COLS; col++) {
            size_t x0 = col * width / MOTION_COLS, x1 = (col + 1) * width / MOTION_COLS;
            uint32_t sum = 0;

            for (size_t y = y0; y < y1; y++) {
                for (size_t x = x0; x < x1; x++) {
                    sum += luma[y * stride + x];
                }
            }
            cells[row * MOTION_COLS + col] = (float)sum / (float)((y1 - y0) * (x1 - x0));
        }
    }
}

/*
 * median_change — the change most of the image shares.  The camera adjusting
 * its exposure shifts every cell; an object shifts only its own.
 *
 * Inputs:
 *   change — MOTION_CELLS differences, each within ±255
 *
 * Output:
 *   their median, to the nearest level.
 */
static float
median_change(const float *change)
{
    size_t counts[511] = { 0 }, seen = 0;
    int level = 0;

    for (size_t i = 0; i < MOTION_CELLS; i++) {
        counts[lroundf(change[i]) + 255]++;
    }
    while ((seen += counts[level]) <= MOTION_CELLS / 2) {
        level++;
    }
    return (float)(level - 255);
}

/*
 * measure_patch — flood-fill one connected patch of changed cells.
 *
 * Inputs:
 *   changed — the changed cells; the patch's are cleared
 *   start   — a changed cell in the patch
 *
 * Output:
 *   the patch's area and bounding box.
 */
static motion_object_t
measure_patch(bool *changed, size_t start)
{
    size_t stack[MOTION_CELLS], depth = 0, count = 0;
    size_t left = MOTION_COLS, right = 0, top = MOTION_ROWS, bottom = 0;

    /* A cell is cleared as it is pushed, so none is pushed twice. */
    changed[start] = false;
    stack[depth++] = start;
    while (depth > 0) {
        size_t cell = stack[--depth];
        size_t col = cell % MOTION_COLS, row = cell / MOTION_COLS;

        count++;
        left = col < left ? col : left;
        right = col > right ? col : right;
        top = row < top ? row : top;
        bottom = row > bottom ? row : bottom;
        for (size_t y = row > 0 ? row - 1 : 0; y <= row + 1 && y < MOTION_ROWS; y++) {
            for (size_t x = col > 0 ? col - 1 : 0; x <= col + 1 && x < MOTION_COLS; x++) {
                size_t next = y * MOTION_COLS + x;

                if (changed[next]) {
                    changed[next] = false;
                    stack[depth++] = next;
                }
            }
        }
    }
    return (motion_object_t){
        .area = (double)count / MOTION_CELLS,
        .left = (double)left / MOTION_COLS,
        .top = (double)top / MOTION_ROWS,
        .right = (double)(right + 1) / MOTION_COLS,
        .bottom = (double)(bottom + 1) / MOTION_ROWS,
    };
}

motion_object_t
motion_update(motion_model_t *model, const uint8_t *luma, size_t width, size_t height, size_t stride)
{
    motion_object_t largest = { 0 };
    float cells[MOTION_CELLS], change[MOTION_CELLS];
    bool changed[MOTION_CELLS];

    if (width < MOTION_COLS || height < MOTION_ROWS) {
        return largest;
    }
    shrink(luma, width, height, stride, cells);
    if (model->images == 0) {
        memcpy(model->background, cells, sizeof cells);
    }
    for (size_t i = 0; i < MOTION_CELLS; i++) {
        change[i] = cells[i] - model->background[i];
    }

    float shared = median_change(change);
    /* While settling, a plain average; after that, a slow one. */
    float rate = fmaxf(learn_rate, 1.0f / (float)(model->images + 1));

    for (size_t i = 0; i < MOTION_CELLS; i++) {
        float distance = fabsf(change[i] - shared);

        changed[i] = distance > fmaxf(min_change, flicker_factor * model->flicker[i]);
        model->flicker[i] += rate * (distance - model->flicker[i]);
        model->background[i] += rate * change[i];
    }
    if (model->images < MOTION_SETTLE_IMAGES) {
        model->images++;
        return largest;
    }
    for (size_t i = 0; i < MOTION_CELLS; i++) {
        if (changed[i]) {
            motion_object_t patch = measure_patch(changed, i);

            if (patch.area > largest.area) {
                largest = patch;
            }
        }
    }
    return largest;
}
