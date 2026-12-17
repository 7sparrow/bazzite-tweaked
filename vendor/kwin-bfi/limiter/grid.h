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
