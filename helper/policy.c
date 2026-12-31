// SPDX-License-Identifier: GPL-2.0-only
#include "policy.h"
#include <math.h>
#include <string.h>
#include <time.h>

static int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

void config_clamp(Config *c) {
    if (c->mode != MODE_APPLE) c->mode = MODE_APP;
    c->limit = clampi(c->limit, 20, 100);
    c->range = clampi(c->range, 0, 30);
    if (c->limit - c->range < 15) c->range = c->limit - 15;
    if (!(c->heat_stop >= 28 && c->heat_stop <= 45)) c->heat_stop = 35;
    if (!(c->heat_resume >= 20 && c->heat_resume <= c->heat_stop - 1)) c->heat_resume = c->heat_stop - 3;
    if (c->full_requested < 0) c->full_requested = 0;
    c->power_mode = clampi(c->power_mode, 0, 2);
    c->schedule_days &= 127;
    c->schedule_minute = clampi(c->schedule_minute, 0, 24 * 60 - 1);
}

void state_init(State *s) { memset(s, 0, sizeof *s); s->topping_up = true; }

const char *phase_name(Phase p) {
    static const char *names[] = { "charging", "holding", "battery", "hot", "full", "apple", "draining" };
    return names[p];
}

// Is there a new click on an energy mode? Each one is carried out once and not kept up, so a mode
// chosen later in Apple's menu stays. A click nobody handled within a minute is dropped.
bool power_due(const Config *c, double now, State *s) {
    if (c->power_requested == s->power_done) return false;
    s->power_done = c->power_requested;
    double age = now - c->power_requested;
    return age > -5 && age < 60;
}

// The latest scheduled time that has come, 0 = none. A time that was already past when the schedule was set doesn't count.
long schedule_last(const Config *c, long now) {
    time_t t = now; struct tm today;
    if (!c->schedule || !c->schedule_days || !localtime_r(&t, &today)) return 0;
    for (int back = 0; back <= 7; back++) {
        struct tm day = today;
        day.tm_mday -= back; day.tm_hour = c->schedule_minute / 60; day.tm_min = c->schedule_minute % 60; day.tm_sec = 0; day.tm_isdst = -1;
        time_t at = mktime(&day);   // also works out the weekday
        if (at > 0 && at <= now && (c->schedule_days >> day.tm_wday & 1)) return at > c->schedule_from ? at : 0;
    }
    return 0;
}

// macOS's limit doesn't go by the percentage it shows. It stops charging once the exact level reaches
// the limit minus one, so an exact 57.04% counts as 58. While charging the two agree, but on battery
// the shown one runs up to 4 points high. Holding at the shown level would then start a charge.
int limit_level(int percent, double exact) {
    if (isnan(exact) || exact < percent - 10 || exact > percent + 1) return percent;
    return clampi((int)floor(exact) + 1, 0, percent);
}

// Hold the battery where it is. While it charges, keep the earlier target so a charge
// that runs past it is stopped instead of chased upward. Once at rest this goes by the shown level:
// the exact one drifts down a little, and a target below the shown level would start using the battery.
static int follow(int hold, const Reading *r, bool resting) {
    int level = clampi(resting ? r->percent : r->level, 10, 99);
    if (hold == 0 || !r->charging) return level;
    return level < hold ? level : hold;
}

Decision decide(const Config *c, const Reading *r, State *s) {
    Decision d = { TARGET_NONE, PH_CHARGING, false, false };

    if (c->limit != s->last_limit || c->range != s->last_range) {
        s->last_limit = c->limit; s->last_range = c->range;
        s->topping_up = r->percent < c->limit; s->going_down = s->resting = false; s->hold = 0;
    }

    // Charge to full: until the Mac is unplugged after reaching full, or a day has passed.
    // The schedule makes the same request as the button. Whichever came last counts, and finishing it finishes both.
    long planned = schedule_last(c, r->now), request = planned > c->full_requested ? planned : c->full_requested;
    if (s->full_done > r->now + 300) s->full_done = 0;   // the clock was set back
    if (request <= s->full_done) s->full_reached = s->full_on_adapter = false;
    else {
        long age = r->now - request;
        // Unplugged at the scheduled time: it starts when the charger comes, but not half a day later.
        bool missed = request == planned && age > SCHEDULE_WAIT && !s->full_reached && !(r->adapter && s->full_on_adapter);
        if (r->adapter && (r->full || r->percent >= 100)) s->full_reached = true;
        // It can fill up and be unplugged while the Mac sleeps: nearly full on battery counts too.
        if (s->full_on_adapter && !r->adapter && r->percent >= 95) s->full_reached = true;
        if (r->adapter) s->full_on_adapter = true;
        if ((s->full_reached && !r->adapter) || missed || age > FULL_EXPIRY || age < -300) {
            s->full_done = request; s->full_reached = s->full_on_adapter = false; s->hold = 0;
        } else { d.full_active = true; d.scheduled = request == planned; }
    }

    int target;
    if (d.full_active || c->limit >= 100) {
        s->hold = 0; s->going_down = s->resting = false; target = TARGET_NONE;
    } else {
        // The limit is a target. Above it, macOS runs the Mac from the battery down to the recharge level,
        // also with the charger in, and then it charges up to the limit. At or below the limit it stays put
        // until the recharge level.
        int low = c->limit - c->range;
        if (!r->adapter) s->resting = false;
        if (r->percent <= low) { s->topping_up = true; s->going_down = false; }
        else if (r->percent >= c->limit && (!r->adapter || r->level >= c->limit)) {
            if (s->topping_up && r->adapter) s->resting = true;   // charged up to the limit
            s->topping_up = false;
        }
        if (r->adapter && r->percent <= c->limit && r->level >= r->percent && !s->topping_up && !s->going_down) s->resting = true;
        // A charge can end a little over the limit. That is no reason to go all the way down again.
        bool above = r->percent > c->limit && !((s->resting || s->topping_up) && r->percent <= c->limit + OVERSHOOT);
        if (above) {
            s->topping_up = s->resting = false;
            if (r->adapter) s->going_down = true;
        }
        if (s->topping_up) { s->hold = 0; target = c->limit; }
        // At rest a little over the limit: stay, unless macOS would charge for that. Then the limit is right again.
        else if (s->resting && r->percent > c->limit) { s->hold = 0; target = r->level >= r->percent ? r->percent : c->limit; }
        // On battery too: a Mac plugged in while asleep then never charges past the limit.
        else if (above || s->going_down) { s->hold = 0; target = low; }
        else target = s->hold = follow(s->hold, r, s->resting);
    }

    // Heat pause, also during a full charge. Never below 20%: an empty battery comes first.
    bool usable = c->heat && !isnan(r->temperature) && r->percent >= 20;
    double stop = c->heat_stop;
    if (r->sleeping) stop = fmax(c->heat_resume + 0.5, c->heat_stop - 2);   // pause early before sleep
    if (!usable) s->hot = false;
    else if (!s->hot && r->temperature >= stop) { s->hot = true; s->heat_hold = 0; }
    else if (s->hot && r->temperature <= c->heat_resume) s->hot = false;
    if (s->hot) {
        // With the charger in, hold the shown level, also when the exact one is lower. A target below the shown level runs the Mac from
        // the battery, which uses it up for nothing and keeps it warm. The price is a few points of charge at most, until the two agree.
        s->heat_hold = follow(s->heat_hold, r, r->adapter);
        if (s->heat_hold < target) target = s->heat_hold;
    } else s->heat_hold = 0;

    // macOS uses the battery while the shown level is above the target, and charges while the exact one is below the target
    // minus one. After a while on battery both can be true, and it isn't known which wins. So never ask for both: a target
    // at the exact level leaves only the first, and the shown level still gets down to where it should.
    if (r->adapter && r->percent > target && r->level < target) target = clampi(r->level, 10, 99);

    d.target = target;
    if (c->mode == MODE_APPLE) { d.phase = PH_APPLE; d.full_active = d.scheduled = false; }
    else if (!r->adapter) d.phase = PH_BATTERY;
    else if (s->going_down) d.phase = PH_DRAINING;   // nothing is charging, so there is nothing for the heat pause to stop
    else if (s->hot) d.phase = PH_HOT;
    else if (d.full_active) d.phase = PH_FULL;
    else if (r->charging && r->percent < target) d.phase = PH_CHARGING;
    else d.phase = r->percent < target ? PH_CHARGING : PH_HOLDING;
    return d;
}
