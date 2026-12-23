/*
 * shared_loop.h — the main loop for plain C: timers, "run this on the main
 * thread next" and "run this on a background thread", on Grand Central
 * Dispatch.  The main queue is drained by NSApplication's run loop, and by
 * CFRunLoopRun in a test; a program that runs neither gets no callbacks.
 *
 * Timers are named by an id: 0 is "no timer", ids are never reused, and
 * cancelling one that has already fired or been cancelled does nothing, so
 * a caller can keep an id without tracking whether the timer is alive.
 *
 * Timers run on the monotonic clock, which stops while the machine sleeps:
 * one that spans a sleep fires late by the length of the sleep.
 *
 * The timer functions are for the main thread only; shared_main_async and
 * shared_background may be called from any thread.
 *
 * Objective-C code is free to use dispatch_after and blocks for its own UI
 * timing: this is for the C cores, and for callbacks that need a destroy
 * hook.
 */

#ifndef SHARED_LOOP_H
#define SHARED_LOOP_H

/* A callback taking the caller's context pointer. */
typedef void (*shared_loop_fn)(void *user_data);

/*
 * shared_timer_once — call `fn` once on the main queue after `seconds`.
 *
 * Inputs:
 *   seconds   — delay; values below 0 are treated as 0
 *   fn        — the callback, not NULL
 *   user_data — passed to fn and to destroy
 *   destroy   — called exactly once when the timer is finished with
 *               user_data: after fn returns, or when the timer is cancelled
 *               before firing; may be NULL
 *
 * Output:
 *   the timer id (never 0), or 0 when fn is NULL or the timer cannot be
 *   created — in which case destroy is NOT called.
 */
unsigned int shared_timer_once(double seconds, shared_loop_fn fn,
                                  void *user_data, shared_loop_fn destroy);

/*
 * shared_timer_every — call `fn` on the main queue every `seconds`,
 * first after one full period, until cancelled.
 *
 * Inputs:
 *   seconds   — the period; must be greater than 0
 *   fn        — the callback, not NULL
 *   user_data — passed to fn and to destroy
 *   destroy   — called exactly once, when the timer is cancelled; may be
 *               NULL
 *
 * Output:
 *   the timer id (never 0), or 0 on invalid input or failure — in which
 *   case destroy is NOT called.
 */
unsigned int shared_timer_every(double seconds, shared_loop_fn fn,
                                   void *user_data, shared_loop_fn destroy);

/*
 * shared_timer_cancel — stop a timer.  After this returns fn is never
 * called again.  Cancelling from inside the timer's own callback is safe:
 * destroy then runs when the callback returns, not underneath it.
 *
 * Inputs:
 *   id — a timer id; 0 and ids no longer live are ignored
 */
void shared_timer_cancel(unsigned int id);

/*
 * shared_main_async — call `fn` on the main queue, after the current
 * main-queue work has finished.  This is how a background thread hands a
 * result back, and how main-thread code defers work "until after this
 * event".
 *
 * Inputs:
 *   fn        — the callback, not NULL
 *   user_data — passed to fn, which owns it from here
 */
void shared_main_async(shared_loop_fn fn, void *user_data);

/*
 * shared_background — call `fn` on a background thread, at utility
 * priority; jobs run side by side, each with its own autorelease pool.  fn
 * must not touch what the main thread owns: the app's data, its database
 * connection, its settings, the interface.  It hands its result back with
 * shared_main_async.
 *
 * Inputs:
 *   fn        — the work, not NULL
 *   user_data — passed to fn, which owns it from here
 */
void shared_background(shared_loop_fn fn, void *user_data);

#endif /* SHARED_LOOP_H */
