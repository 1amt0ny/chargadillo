// SPDX-License-Identifier: GPL-2.0-only
#include "../helper/policy.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
static int failed, checks;
#define CHECK(x) do { checks++; if (!(x)) { failed++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
static Config cfg(int limit) { Config c = { MODE_APP, limit, 0, true, 35, 32, 0, 0, false, 0, false, 0, 0, 0 }; config_clamp(&c); return c; }
static Reading rd(int p, bool ac, bool ch, double t) { Reading r = { p, ac, ch, false, false, t, 1000000, p, p - 0.5 }; return r; }
static Reading ex(int shown, double exact, bool ac, bool ch) { Reading r = rd(shown, ac, ch, 30); r.exact = exact; r.level = limit_level(shown, exact); return r; }
// A model of macOS, made from what it recorded on 2026-12-29. With the charger in it runs the Mac from the battery while the
// shown level is above the target, and charges while the exact level is below the target minus one. Using the battery leaves
// the shown level about 2 points above the exact one. At rest the exact level drifts down very slowly.
// Both reasons can apply at once. Which one wins has not been seen, so the way down is tested both ways and for different gaps.
static bool charge_wins; static double gap = 1.9, warmth = 28;
typedef struct { int shown; double exact; bool ch; int down; double charged; const char *last; long now; int lowest, highest; double past; } Mac;
static Decision minute(Mac *m, const Config *c, State *s, bool ac, bool awake, int *target) {
    Reading r = ex(m->shown, m->exact, ac, m->ch); r.now = m->now += 60; r.temperature = warmth;
    Decision d = { *target, PH_BATTERY, false, false };
    if (awake) { d = decide(c, &r, s); *target = d.target; }    // asleep, macOS keeps the last target
    bool use = !ac || (m->shown > *target && !(charge_wins && m->exact < *target - 1)); m->ch = ac && !use && m->exact < *target - 1;
    const char *now = use ? "down" : m->ch ? "up" : "rest";
    if (now != m->last) { m->down += use; m->last = now; }
    double before = m->exact;
    if (use) { m->exact -= awake ? 0.2 : 0.02; if (m->exact + gap < m->shown) m->shown = (int)(m->exact + gap); }
    else if (m->ch) { m->exact = fmin(m->exact + 1.2, *target - 1 + m->past); if (m->exact + 1 > m->shown) m->shown = (int)(m->exact + 1); }
    else { m->exact -= 0.0005; if (m->exact + 1.5 < m->shown) m->shown = (int)(m->exact + 1.5); }
    if (m->ch) m->charged += m->exact - before;
    if (m->shown < m->lowest) m->lowest = m->shown;
    if (m->shown > m->highest) m->highest = m->shown;
    return d;
}
static Mac mac(int shown, double exact) { Mac m = { shown, exact, false, 0, 0, "", 1000000, shown, shown, 0.05 }; return m; }
// What the helper writes to disk and reads back after a restart.
static State restarted(State s) { State n; state_init(&n); n.full_done = s.full_done; n.full_reached = s.full_reached; n.full_on_adapter = s.full_on_adapter; n.last_limit = s.last_limit;
    n.last_range = s.last_range; n.topping_up = s.topping_up; n.going_down = s.going_down; n.resting = s.resting; n.power_done = s.power_done; return n; }
// Local time in 2027. January 4 is a Monday.
static long at(int month, int day, int hour, int minute) { struct tm t = { .tm_year = 127, .tm_mon = month - 1, .tm_mday = day, .tm_hour = hour, .tm_min = minute, .tm_isdst = -1 }; return mktime(&t); }
static Decision look(const Config *c, State *s, long now, int p, bool ac) { Reading r = rd(p, ac, ac && p < 100, 28); r.now = now; r.level = p; return decide(c, &r, s); }
static void schedule_tests(void) {
    State s; Decision d; Config c;
    setenv("TZ", "America/Los_Angeles", 1); tzset();
    long monday = at(1, 4, 6, 0), week = 7 * 86400;
    Config weekly = cfg(55); weekly.schedule = true; weekly.schedule_days = 1 << 1; weekly.schedule_minute = 6 * 60; weekly.schedule_from = at(1, 1, 12, 0);
    // Which time counts: none before the first one after it was set, then always the latest.
    c = weekly; CHECK(schedule_last(&c, monday - 1) == 0 && schedule_last(&c, monday) == monday && schedule_last(&c, monday + week - 1) == monday && schedule_last(&c, monday + week) == monday + week);
    c.schedule_days = 1 << 1 | 1 << 4; CHECK(schedule_last(&c, at(1, 7, 5, 59)) == monday && schedule_last(&c, at(1, 7, 6, 0)) == at(1, 7, 6, 0) && schedule_last(&c, at(1, 10, 23, 0)) == at(1, 7, 6, 0));
    c.schedule_days = 127; for (int day = 2; day <= 60; day++) CHECK(schedule_last(&c, at(1, day, 7, 0)) == at(1, day, 6, 0));
    c.schedule_days = 0; CHECK(schedule_last(&c, monday + 60) == 0); c = weekly; c.schedule = false; CHECK(schedule_last(&c, monday + 60) == 0);
    c = weekly; c.schedule_from = monday + 3 * 3600; CHECK(schedule_last(&c, monday + 4 * 3600) == 0 && schedule_last(&c, monday + week) == monday + week);   // set at 9:00 for 6:00: next week
    // Summer and winter time: 6:00 stays 6:00 on the clock, and a time that is skipped or comes twice still counts once.
    c = weekly; c.schedule_days = 1; CHECK(schedule_last(&c, at(3, 14, 12, 0)) == at(3, 14, 6, 0) && at(3, 14, 6, 0) - at(3, 7, 6, 0) == week - 3600);
    for (int fall = 0; fall <= 1; fall++) {
        long from = fall ? at(11, 7, 0, 0) : at(3, 14, 0, 0), last = 0; int runs = 0;
        c.schedule_minute = fall ? 90 : 150; c.schedule_from = from - 60;
        for (long t = from; t < from + 86400; t += 60) { long l = schedule_last(&c, t); if (l && l != last) runs++; last = l; }
        CHECK(runs == 1);
    }
    // Plugged in at the limit on Monday: starts at 6:00, stays full until it is unplugged, then the limit is back for the week.
    c = weekly; state_init(&s);
    d = look(&c, &s, monday - 60, 55, true); CHECK(!d.full_active && d.target == 55);
    d = look(&c, &s, monday, 55, true); CHECK(d.full_active && d.scheduled && d.target == TARGET_NONE && d.phase == PH_FULL);
    s = restarted(s); d = look(&c, &s, monday + 3600, 80, true); CHECK(d.full_active && d.scheduled);
    d = look(&c, &s, monday + 7200, 100, true); CHECK(d.full_active && d.target == TARGET_NONE);
    d = look(&c, &s, monday + 7300, 99, false); CHECK(!d.full_active && !d.scheduled && d.target == 55);
    s = restarted(s); d = look(&c, &s, monday + 9000, 90, true); CHECK(!d.full_active && d.phase == PH_DRAINING);
    for (long t = monday + 9000; t < monday + week; t += 1800) CHECK(!look(&c, &s, t, 55, t / 1800 % 3 != 0).full_active);
    d = look(&c, &s, monday + week + 20, 55, true); CHECK(d.full_active && d.scheduled);
    // Asleep or shut down at 6:00: starts at the first look with the charger in, up to 12 hours later.
    for (int hours = 0; hours <= 16; hours++) { state_init(&s); look(&c, &s, monday - 7200, 55, true); d = look(&c, &s, monday + hours * 3600 + 840, 55, true); CHECK(d.full_active == (hours < 12)); }
    // Unplugged at 6:00: waits for the charger for 12 hours, and not into the next day.
    for (int hours = 1; hours <= 30; hours++) {
        state_init(&s); for (long t = monday - 3600; t < monday + hours * 3600; t += 1200) { d = look(&c, &s, t, 50, false); CHECK(d.target <= 55 || d.full_active); }
        d = look(&c, &s, monday + hours * 3600, 50, true); CHECK(d.full_active == (hours <= 12)); CHECK(d.full_active || d.target == 55);
    }
    // Unplugged before it was full: goes on with the charger back in, but not half a day later.
    for (int hours = 8; hours <= 14; hours += 6) {
        state_init(&s); look(&c, &s, monday, 55, true); for (long t = monday + 600; t < monday + hours * 3600; t += 1200) look(&c, &s, t, 60, false);
        d = look(&c, &s, monday + hours * 3600, 60, true); CHECK(d.full_active == (hours == 8));
    }
    // Stopped by hand: over for this week, and the next one still comes.
    state_init(&s); look(&c, &s, monday, 55, true); c.schedule_from = monday + 600;
    d = look(&c, &s, monday + 601, 60, true); CHECK(!d.full_active && d.phase == PH_DRAINING); d = look(&c, &s, monday + 7200, 55, true); CHECK(!d.full_active);
    d = look(&c, &s, monday + week, 55, true); CHECK(d.full_active);
    // Changed while it charges: the app turns it into a press of the button, so it goes on and is over after the unplug.
    c = weekly; state_init(&s); look(&c, &s, monday, 55, true); c.schedule_days |= 1 << 5; c.schedule_from = monday + 600; c.full_requested = monday + 600;
    d = look(&c, &s, monday + 601, 60, true); CHECK(d.full_active && !d.scheduled); look(&c, &s, monday + 7200, 100, true); d = look(&c, &s, monday + 7300, 99, false); CHECK(!d.full_active);
    // The button on Sunday evening, still full and plugged in on Monday: one unplug ends both, and neither comes back.
    c = weekly; state_init(&s); c.full_requested = monday - 10 * 3600;
    d = look(&c, &s, monday - 9 * 3600, 70, true); CHECK(d.full_active && !d.scheduled); look(&c, &s, monday - 3600, 100, true);
    d = look(&c, &s, monday + 60, 100, true); CHECK(d.full_active); d = look(&c, &s, monday + 3600, 99, false); CHECK(!d.full_active);
    for (long t = monday + 3700; t < monday + week; t += 3600) CHECK(!look(&c, &s, t, 55, true).full_active);
    c.schedule_from = monday + 5 * 3600; d = look(&c, &s, monday + 5 * 3600 + 5, 55, true); CHECK(!d.full_active);   // also not when the schedule is changed later that day
    // The button works as before between two scheduled charges, and stopping it leaves nothing behind.
    c.full_requested = monday + 2 * 86400; d = look(&c, &s, monday + 2 * 86400 + 5, 55, true); CHECK(d.full_active && !d.scheduled);
    c.full_requested = 0; c.schedule_from = monday + 2 * 86400 + 9; d = look(&c, &s, monday + 2 * 86400 + 10, 56, true); CHECK(!d.full_active && !s.full_on_adapter);
    // Left on the charger, the limit is back after a day. Heat and Apple's own limit come first, as with the button.
    c = weekly; state_init(&s); look(&c, &s, monday, 55, true); d = look(&c, &s, monday + FULL_EXPIRY, 100, true); CHECK(d.full_active);
    d = look(&c, &s, monday + FULL_EXPIRY + 60, 100, true); CHECK(!d.full_active && d.target == 55 && d.phase == PH_DRAINING);
    state_init(&s); Reading warm = rd(60, true, true, 36); warm.now = monday + 60; d = decide(&c, &warm, &s); CHECK(d.scheduled && d.target == 60 && d.phase == PH_HOT);
    c.mode = MODE_APPLE; d = look(&c, &s, monday + 120, 60, true); CHECK(!d.full_active && !d.scheduled && d.phase == PH_APPLE);
    // A clock that ran ahead during a charge and is set right later doesn't block the next one.
    c = weekly; c.schedule = false; state_init(&s); s.full_done = monday + 40 * 86400; c.full_requested = monday; d = look(&c, &s, monday + 5, 55, true); CHECK(d.full_active);
    // Two weeks on the charger, looked at every minute: two full charges of a day at most, at the limit the rest of the time.
    c = weekly; state_init(&s); Mac m = mac(55, 54); m.now = monday - 86400; int t = 100, starts = 0; long full = 0; bool before = false, right = true;
    for (int i = 0; i < 15 * 1440 - 2; i++) {
        d = minute(&m, &c, &s, true, true, &t); starts += d.full_active && !before; before = d.full_active; full += d.full_active;
        long since = (m.now - monday) % week; if (m.now > monday && since > 3 * 86400) right &= m.shown >= 54 && m.shown <= 56;
    }
    CHECK(starts == 2 && full <= 2 * 1441 && m.highest == 100 && right);
}
int main(void) {
    schedule_tests();
    State s; Decision d; Reading r; Config c;
    // Charges to a limit under 80 and holds there.
    c = cfg(60); state_init(&s);
    for (int p = 50; p < 60; p++) { r = rd(p, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == 60 && d.phase == PH_CHARGING); }
    r = rd(60, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 60 && d.phase == PH_HOLDING);
    // Limit lowered below the current level, also in the middle of a charge: use the battery down to it.
    c = cfg(50); r = rd(60, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == 50 && d.phase == PH_DRAINING);
    r = rd(61, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == 50);      // no chasing upward
    r = rd(51, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 50 && d.phase == PH_DRAINING);
    r = rd(50, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 50 && d.phase == PH_HOLDING);
    r = rd(55, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 50 && d.phase == PH_BATTERY);
    r = rd(48, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 50);
    // A charge that ignores the limit never drags the target up with it.
    c = cfg(60); state_init(&s); r = rd(60, 1, 1, 30); decide(&c, &r, &s);
    for (int p = 61; p <= 100; p++) { r = rd(p, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == (p <= 62 ? p : 60)); }
    // Heat: pause, stay paused in the gap, resume, and never under 20%.
    c = cfg(80); state_init(&s);
    r = rd(55, 1, 1, 35.2); d = decide(&c, &r, &s); CHECK(d.target == 55 && d.phase == PH_HOT);
    r = rd(56, 1, 1, 34); d = decide(&c, &r, &s); CHECK(d.target == 55 && d.phase == PH_HOT);
    r = rd(56, 1, 0, 33); d = decide(&c, &r, &s); CHECK(d.target == 56);
    r = rd(56, 1, 0, 32); d = decide(&c, &r, &s); CHECK(d.target == 80 && d.phase == PH_CHARGING);
    r = rd(12, 1, 1, 40); d = decide(&c, &r, &s); CHECK(d.target == 80);
    r = rd(55, 1, 1, NAN); d = decide(&c, &r, &s); CHECK(d.target == 80);
    // The heat pause leaves the battery alone. On 2026-12-31 macOS stopped a point late, so the shown level was above the target and the Mac
    // ran from the battery. The target then followed the exact level down, from 65% to 56% in 24 minutes. The readings here are close to that day's.
    c = cfg(70); state_init(&s); r = ex(63, 62.0, 1, 1); r.temperature = 34.9; decide(&c, &r, &s);
    r = ex(64, 63.0, 1, 1); r.temperature = 35.0; d = decide(&c, &r, &s); CHECK(d.target == 64 && d.phase == PH_HOT);
    r = ex(65, 63.6, 1, 1); r.temperature = 35.2; d = decide(&c, &r, &s); CHECK(d.target == 64);      // still charging: no chasing upward
    r = ex(65, 62.8, 1, 0); r.temperature = 34.5; d = decide(&c, &r, &s); CHECK(d.target == 65 && d.phase == PH_HOT);
    r = ex(65, 63.2, 1, 1); r.temperature = 34.4; d = decide(&c, &r, &s); CHECK(d.target == 65);      // the last bit up to that level doesn't lower it again
    r = ex(64, 60.9, 1, 0); r.temperature = 32.8; d = decide(&c, &r, &s); CHECK(d.target == 64);
    // Two warm hours on the charger, for a pause during a charge and for a warm Mac that is plugged in: the level stays, and cooled down it charges on.
    for (int plugged = 0; plugged <= 1; plugged++) for (gap = 1.2; gap < 4.6; gap += 0.1) {
        state_init(&s); warmth = 35; Mac m = mac(plugged ? 60 : 64, plugged ? 60 - gap + 0.1 : 63); int t = 70;
        if (plugged) for (int i = 0; i < 5; i++) minute(&m, &c, &s, false, true, &t);
        else { m.ch = true; minute(&m, &c, &s, true, true, &t); m.shown = 65; m.exact = 63.6; }
        int from = m.shown; m.lowest = m.highest = from; m.down = 0; m.charged = 0; m.last = "";
        warmth = 33; for (int i = 0; i < 120; i++) { d = minute(&m, &c, &s, true, true, &t); CHECK(d.phase == PH_HOT); }
        CHECK(m.lowest >= from - 1 && m.highest <= from && m.down <= 1 && m.charged < gap);
        warmth = 32; d = minute(&m, &c, &s, true, true, &t); CHECK(d.target == 70 && d.phase == PH_CHARGING);
    }
    gap = 1.9; warmth = 28;
    // Charge to full: survives a short unplug, holds at full, ends when unplugged, then the limit is back.
    c = cfg(70); state_init(&s); c.full_requested = 1000000 - 60;
    r = rd(65, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == TARGET_NONE && d.phase == PH_FULL);
    r = rd(80, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.full_active);
    r = rd(90, 1, 1, 36); d = decide(&c, &r, &s); CHECK(d.target == 90 && d.phase == PH_HOT);
    r = rd(90, 1, 1, 31); d = decide(&c, &r, &s); CHECK(d.target == TARGET_NONE);
    r = rd(100, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.full_active && d.target == TARGET_NONE);
    r = rd(99, 0, 0, 30); d = decide(&c, &r, &s); CHECK(!d.full_active && d.target == 70);
    r = rd(50, 1, 1, 30); d = decide(&c, &r, &s); CHECK(!d.full_active && d.target == 70);
    // Cancelled, and expired.
    c.full_requested = 1000000 - 10; r = rd(75, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.full_active);
    c.full_requested = 0; d = decide(&c, &r, &s); CHECK(!d.full_active && d.target == 70 && d.phase == PH_DRAINING);
    c.full_requested = 1000000 - FULL_EXPIRY - 1; d = decide(&c, &r, &s); CHECK(!d.full_active);
    // Range 60-70: after reaching 70 it follows down and only recharges at 60.
    c = cfg(70); c.range = 10; state_init(&s);
    r = rd(65, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == 70);
    r = rd(70, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 70);
    r = rd(66, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 66 && d.phase == PH_HOLDING);
    r = rd(61, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 61);
    r = rd(60, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 70 && d.phase == PH_CHARGING);
    // Asleep on battery above the limit, then plugged in: never back up past the limit.
    c = cfg(55); c.range = 5; state_init(&s);
    r = rd(60, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.target <= 55 && d.phase == PH_BATTERY);
    r.sleeping = true; d = decide(&c, &r, &s); CHECK(d.target <= 55);
    r = rd(57, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 50 && d.phase == PH_DRAINING);
    // Below the limit without having been plugged in above it: hold through sleep, and recharge only at the lower level.
    c = cfg(55); c.range = 5; state_init(&s); r = rd(56, 0, 0, 30); decide(&c, &r, &s);
    r = rd(53, 0, 0, 30); r.sleeping = true; d = decide(&c, &r, &s); CHECK(d.target == 53);
    r = rd(50, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 55);
    // Trip charge that fills up and is unplugged while the Mac sleeps is over at the next look.
    c = cfg(70); state_init(&s); c.full_requested = 1000000 - 60;
    r = rd(60, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.full_active);
    r = rd(60, 1, 1, 30); r.sleeping = true; d = decide(&c, &r, &s); CHECK(d.full_active && d.target == TARGET_NONE);
    r = rd(98, 0, 0, 30); d = decide(&c, &r, &s); CHECK(!d.full_active && d.target == 70);
    // Pressed on battery when already nearly full: still waits for the adapter.
    state_init(&s); r = rd(96, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.full_active);
    // Warm at bedtime: pause two degrees early, and carry on once it has cooled down.
    c = cfg(80); state_init(&s);
    r = rd(55, 1, 1, 33.5); d = decide(&c, &r, &s); CHECK(d.target == 80);
    r.sleeping = true; d = decide(&c, &r, &s); CHECK(d.target == 55 && d.phase == PH_HOT);
    r = rd(55, 1, 0, 31.5); d = decide(&c, &r, &s); CHECK(d.target == 80);
    // Nonsense settings are pulled back into range.
    Config bad = { 7, -5, 99, true, 500, 500, -3, 9, false, 0, true, 0x7fffff02, 9999, 0 }; config_clamp(&bad);
    CHECK(bad.mode == MODE_APP && bad.limit == 20 && bad.range == 5 && bad.heat_stop == 35 && bad.heat_resume == 32 && bad.full_requested == 0 && bad.power_mode == 2 && bad.schedule_days == 2 && bad.schedule_minute == 1439);
    c = cfg(100); state_init(&s); r = rd(100, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == TARGET_NONE);
    // The level macOS's limit goes by, with the numbers macOS recorded on 2026-12-28 and 29.
    CHECK(limit_level(80, 79.00) == 80 && limit_level(59, 58.01) == 59 && limit_level(58, 57.04) == 58 && limit_level(58, 54.94) == 55);
    CHECK(limit_level(58, NAN) == 58 && limit_level(58, 0) == 58 && limit_level(58, 70) == 58 && limit_level(100, 100) == 100);
    // Plugged in between the recharge level and the limit: nothing is charged, the exact level is held.
    c = cfg(60); c.range = 10; state_init(&s); r = ex(62, 59.0, 0, 0); decide(&c, &r, &s);
    r = ex(59, 56.46, 0, 0); decide(&c, &r, &s); r.adapter = true; d = decide(&c, &r, &s); CHECK(d.target == 57 && d.phase == PH_HOLDING);
    r = ex(57, 56.02, 1, 0); d = decide(&c, &r, &s); CHECK(d.target == 57);
    r = ex(57, 55.98, 1, 0); d = decide(&c, &r, &s); CHECK(d.target == 57);      // at rest a small drift changes nothing
    // Recharge "Right away" charges to the limit at once, from any level below it.
    c = cfg(60); state_init(&s); r = ex(62, 59.0, 0, 0); decide(&c, &r, &s);
    r = ex(59, 57.46, 1, 0); d = decide(&c, &r, &s); CHECK(d.target == 60 && d.phase == PH_CHARGING);
    // Plugged in above the limit: down to the recharge level once, up to the limit once, then two days at rest. The second time
    // macOS stops every charge more than a point late, which may cost a point every few hours but never another trip down.
    for (int late = 0; late <= 1; late++) for (int range = 0; range <= 20; range += 5) for (int start = 41; start <= 100; start += 7) {
        c = cfg(40); c.range = range; config_clamp(&c); state_init(&s);
        Mac m = mac(start, start - 1.6); if (late) m.past = 1.2;
        int t = 100, minutes = 0; bool right = true;
        do { d = minute(&m, &c, &s, true, true, &t); right &= d.phase != PH_DRAINING || d.target == 40 - c.range; }
        while (++minutes < 1440 && (d.phase == PH_DRAINING || m.shown < 40));
        CHECK(right && m.shown >= 40 && m.shown <= 40 + late && m.lowest == 40 - c.range && m.highest == start && m.down == 1 && m.charged < c.range + 1.5);
        m.lowest = m.highest = m.shown; m.down = 0; m.charged = 0; m.last = "";
        for (int i = 0; i < 2 * 1440; i++) { d = minute(&m, &c, &s, true, true, &t); right &= d.phase != PH_DRAINING; }
        CHECK(right && m.lowest >= 40 && m.highest <= 40 + late && m.down <= (late ? 8 : 0) && m.charged < (late ? 10 : 2.5));
    }
    // Whichever of the two reasons wins, and however far the shown level runs ahead, the way down ends and the charge follows.
    for (int wins = 0; wins <= 1; wins++) for (int range = 0; range <= 20; range += 5) {
        int stuck = 0, asked_both = 0;
        charge_wins = wins;
        for (gap = 1.2; gap < 4.6; gap += 0.1) for (int start = 41; start <= 90; start += 7) {
            c = cfg(40); c.range = range; config_clamp(&c); state_init(&s);
            Mac m = mac(start, start - gap + 0.1); int t = 100, i = 0;
            for (; i < 1440; i++) {
                int shown = m.shown; double exact = m.exact;
                d = minute(&m, &c, &s, true, true, &t);
                asked_both += shown > t && exact < t - 1;
                if (d.phase != PH_DRAINING && m.shown >= 39 && !m.ch && i > 5) break;
            }
            stuck += i == 1440 || m.lowest != 40 - c.range;
        }
        CHECK(!stuck); CHECK(!asked_both);
    }
    charge_wins = false; gap = 1.9;
    // A charge that ends 1 or 2 points over the limit stays there. 3 points over is a reason to go down again.
    c = cfg(40); c.range = 5; state_init(&s); r = rd(35, 1, 0, 30); decide(&c, &r, &s);
    r = rd(39, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == 40 && d.phase == PH_CHARGING);
    r = rd(41, 1, 1, 30); d = decide(&c, &r, &s); CHECK(d.target == 41 && d.phase == PH_HOLDING);
    for (int i = 0; i < 3; i++) { r = rd(42, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 42 && d.phase == PH_HOLDING); s = restarted(s); }
    r = rd(43, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 35 && d.phase == PH_DRAINING);
    // Partway down, now at 38%: a helper restart, a replug and sleep all carry on down to 35%, then up to 40%.
    for (int what = 0; what < 4; what++) {
        c = cfg(40); c.range = 5; state_init(&s); Mac m = mac(55, 53.4); int t = 100;
        while (m.shown > 38) minute(&m, &c, &s, true, true, &t);
        if (what == 0) s = restarted(s);
        if (what == 1) for (int i = 0; i < 5; i++) minute(&m, &c, &s, false, true, &t);
        if (what == 2) for (int i = 0; i < 480; i++) minute(&m, &c, &s, true, i % 60 == 0, &t);
        if (what == 3) for (int i = 0; i < 480; i++) minute(&m, &c, &s, true, false, &t);    // never looks for 8 hours
        CHECK(m.lowest >= 34 && m.highest == 55);
        for (int i = 0; i < 600; i++) minute(&m, &c, &s, true, true, &t);
        CHECK(m.lowest >= 34 && m.lowest <= 35 && m.shown >= 39 && m.shown <= 40 && m.charged < 8);
    }
    // Above the limit, unplugged and plugged in again: it goes on. Used on battery to between the two levels first: it stays there.
    c = cfg(40); c.range = 5; state_init(&s); r = rd(55, 1, 0, 30); decide(&c, &r, &s); r = rd(50, 0, 0, 30); d = decide(&c, &r, &s); CHECK(d.target <= 40);
    r = rd(49, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 35 && d.phase == PH_DRAINING);
    state_init(&s); r = rd(55, 0, 0, 30); decide(&c, &r, &s); r = rd(38, 0, 0, 30); decide(&c, &r, &s);
    r = rd(38, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 38 && d.phase == PH_HOLDING);
    // The limit changes on the way down: a lower one goes on, a higher one charges, the same level stays.
    state_init(&s); r = rd(50, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 35);
    c.limit = 30; d = decide(&c, &r, &s); CHECK(d.target == 25 && d.phase == PH_DRAINING);
    c.limit = 60; d = decide(&c, &r, &s); CHECK(d.target == 60 && d.phase == PH_CHARGING);
    c.limit = 50; d = decide(&c, &r, &s); CHECK(d.target == 50 && d.phase == PH_HOLDING);
    c.limit = 49; d = decide(&c, &r, &s); CHECK(d.target == 44 && d.phase == PH_DRAINING);    // one point under is enough when it was set by hand
    // Charge to full on the way down: charges at once, and afterwards goes down again. Heat doesn't stop the way down.
    c = cfg(40); c.range = 5; state_init(&s); r = rd(50, 1, 0, 30); decide(&c, &r, &s);
    c.full_requested = 1000000 - 5; d = decide(&c, &r, &s); CHECK(d.full_active && d.target == TARGET_NONE && d.phase == PH_FULL);
    r = rd(100, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == TARGET_NONE);
    r = rd(99, 0, 0, 30); d = decide(&c, &r, &s); CHECK(!d.full_active && d.target <= 40);
    r = rd(90, 1, 0, 30); d = decide(&c, &r, &s); CHECK(d.target == 35 && d.phase == PH_DRAINING);
    r = rd(80, 1, 0, 37); d = decide(&c, &r, &s); CHECK(d.target == 35 && d.phase == PH_DRAINING);
    r = rd(35, 1, 0, 36); d = decide(&c, &r, &s); CHECK(d.target == 35 && d.phase == PH_HOT);     // too warm to charge: waits
    r = rd(35, 1, 0, 31); d = decide(&c, &r, &s); CHECK(d.target == 40 && d.phase == PH_CHARGING);
    // Energy mode: each click counts once, also after a restart of the helper; an old one is dropped.
    c = cfg(80); state_init(&s); CHECK(!power_due(&c, 1000000, &s));
    c.power_requested = 1000000.25; CHECK(power_due(&c, 1000000.5, &s)); CHECK(!power_due(&c, 1000001, &s));
    c.power_requested = 1000000.75; CHECK(power_due(&c, 1000001, &s));      // a second click within the same second
    c.power_requested = 999000; CHECK(!power_due(&c, 1000001, &s)); CHECK(s.power_done == 999000);
    c.power_requested = 1000900; CHECK(!power_due(&c, 1000001, &s));
    printf("%d checks, %d failed\n", checks, failed);
    return failed != 0;
}
