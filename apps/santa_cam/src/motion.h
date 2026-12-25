/*
 * motion.h — finds large moving objects in a series of brightness images.
 * Plain C: no camera, no display.
 *
 * Each image is averaged down to a coarse grid, which removes most of a dark
 * room's sensor noise, and compared with a slowly learned picture of the
 * empty room.  The largest connected patch that differs is the object.
 */
#ifndef SANTA_CAM_MOTION_H
#define SANTA_CAM_MOTION_H

#include <stddef.h>
#include <stdint.h>

#define MOTION_COLS  96
#define MOTION_ROWS  54
#define MOTION_CELLS (MOTION_COLS * MOTION_ROWS)

/* Images used only to learn the room, before any motion is reported. */
#define MOTION_SETTLE_IMAGES 25

/* What the detector has learned.  All zeroes is a fresh model. */
typedef struct {
    float  background[MOTION_CELLS];  /* usual brightness, 0–255            */
    float  flicker[MOTION_CELLS];     /* usual distance from it: tree lights */
    size_t images;                    /* how many it has seen                */
} motion_model_t;

/* The largest moving object, in fractions of the image; origin top left. */
typedef struct {
    double area;                      /* 0 when nothing moved */
    double left, top, right, bottom;  /* its bounding box     */
} motion_object_t;

/*
 * motion_update — compare an image with the learned room, then learn from it.
 *
 * Inputs:
 *   model  — the model, updated
 *   luma   — 8-bit brightness, row by row
 *   width  — pixels per row, at least MOTION_COLS
 *   height — rows, at least MOTION_ROWS
 *   stride — bytes from one row to the next
 *
 * Output:
 *   the largest moving object; all zeroes when there is none, while the
 *   model is settling, or when the image is smaller than the grid.
 */
motion_object_t motion_update(motion_model_t *model, const uint8_t *luma,
                              size_t width, size_t height, size_t stride);

#endif /* SANTA_CAM_MOTION_H */
