// When the game may go on after a present: at fixed points of the strobe, "lead" before every lit refresh.
// The points come from the screen's clock, so the game can't drift away from the strobe, whatever lead is.
// (The principle is the one of the just-in-time release in artzox's BFI Presenter.)
#pragma once
#include <stdint.h>

static int64_t grid_floor(int64_t a, int64_t b) { const int64_t q = a / b; return q * b > a ? q - 1 : q; }

// *last = the point the last frame was released at (0 = none). Returns the time to wait for, 0 = go on right away
static int64_t grid_release(int64_t now, int64_t *last, int64_t anchor, int64_t cycle, int64_t lead)
{
    const int64_t base = anchor - lead;
    if (*last > now + 3 * cycle || *last < now - 3 * cycle) *last = 0;
    // one point per frame. Not exactly one cycle, as lead may have moved
    const int64_t from = *last ? *last + cycle * 6 / 10 : now;
    const int64_t next = base - grid_floor(base - from, cycle) * cycle;
    if (next <= now) {
        // late: go on now, and wait for the next point again after that. No burst to catch up
        *last = base + grid_floor(now - base, cycle) * cycle;
        return 0;
    }
    *last = next;
    return next;
}

// 12-18 SLEW: a release schedule that never jumps. The old grid_release() snapped onto the newest grid point every frame,
// so a lead change of X moved the very next release by X (5-13 ms at once) = one very short or long frame for the game,
// and its "last + 0.6 cycle" rule could even pick the grid point after the intended one. Here the schedule runs on by
// one cycle per frame and only slides towards the wanted phase, at most `slew` per frame (2x that when far off).
// A big error always slides EARLIER (more lead = never a missed lit refresh; costs at most one skipped game frame).
// *sched = the last scheduled release (0 = none). Returns the time to wait for, 0 = go on right away.
// *late is set to 1 when the game came after its scheduled point (no burst to catch up then).
static int64_t grid_wrap(int64_t x, int64_t cycle)
{
    // into [-cycle/2, cycle/2)
    int64_t r = x - grid_floor(x, cycle) * cycle;
    if (r >= cycle / 2) r -= cycle;
    return r;
}

static int64_t grid_slew(int64_t now, int64_t *sched, int64_t anchor, int64_t cycle, int64_t lead, int64_t slew, int *late)
{
    const int64_t base = anchor - lead;
    *late = 0;
    if (!*sched || *sched > now + 3 * cycle || *sched < now - 3 * cycle) {
        // fresh start (or the game was away): the first wanted point from now on, as before
        *sched = base - grid_floor(base - now, cycle) * cycle;
        if (*sched < now) *sched += cycle;
        return *sched;
    }
    const int64_t candidate = *sched + cycle;
    int64_t err = grid_wrap(base - candidate, cycle); // + = wanted point is later
    if (err > cycle / 4) err -= cycle;                // far off: go the earlier way
    const int64_t far = 2 * slew;
    const int64_t step = err < -4 * slew || err > 4 * slew ? far : slew;
    const int64_t corr = err > step ? step : err < -step ? -step : err;
    int64_t next = candidate + corr;
    if (next <= now) {
        // late: go on now; the schedule keeps its phase, the next point is the first one after now
        *late = 1;
        while (next + cycle <= now) next += cycle;
        *sched = next;
        return 0;
    }
    *sched = next;
    return next;
}
