// SPDX-License-Identifier: GPL-2.0-only
// Pure decision logic: what charge target should macOS have right now?
// No system calls apart from looking up the time zone, so tests/policy_test.c can walk through whole charge cycles.
#pragma once
#include <stdbool.h>

#define TARGET_NONE 100              // no limit: macOS charges to full
#define FULL_EXPIRY (24 * 3600)      // a "charge to full" request ends after a day
#define SCHEDULE_WAIT (12 * 3600)    // unplugged at the scheduled time: for how long plugging in still starts it
#define OVERSHOOT 2                  // points a charge may run past the limit without starting a new round

typedef enum { MODE_APP = 0, MODE_APPLE = 1 } Mode;
typedef enum { PH_CHARGING, PH_HOLDING, PH_BATTERY, PH_HOT, PH_FULL, PH_APPLE, PH_DRAINING } Phase;

typedef struct {
    Mode mode;
    int limit;              // 20..100, 100 = no limit
    int range;              // recharge at limit - range; 0 = right away
    bool heat;
    double heat_stop, heat_resume;
    long full_requested;    // time of the last "charge to full" press, 0 = none/cancelled
    int power_mode;         // macOS energy mode: 0 automatic, 1 low power, 2 high power
    bool power_adapter;     // the power source it is for: the charger or the battery
    double power_requested; // time of the click, 0 = never
    bool schedule;          // charge to full on these days, starting at this time
    int schedule_days;      // bit 0 = Sunday, 6 = Saturday
    int schedule_minute;    // minutes after midnight, local time
    double schedule_from;   // only times after this count: the last change to the schedule, or a stopped charge
} Config;

typedef struct {
    int percent;
    bool adapter, charging, full;
    bool sleeping;          // the Mac is about to sleep, so nobody checks the heat for a while
    double temperature;     // NAN when no sensor could be read
    long now;
    int level;              // the level macOS's limit goes by, see limit_level
    double exact;           // exact level in percent, NAN when unknown
} Reading;

typedef struct {
    int hold;               // level being held below the limit, 0 = none
    bool topping_up;        // charging up to the limit
    bool going_down;        // was plugged in above the limit: battery use down to the recharge level
    bool resting;           // plugged in at or below the limit with nothing left to charge or use
    int last_limit, last_range;
    bool hot;
    int heat_hold;
    long full_done;         // full_requested value that has been completed
    bool full_reached;
    bool full_on_adapter;   // the adapter was seen since "charge to full" was pressed
    double power_done;      // power_requested value that has been dealt with
} State;

typedef struct { int target; Phase phase; bool full_active, scheduled; } Decision;

void config_clamp(Config *c);
void state_init(State *s);
Decision decide(const Config *c, const Reading *r, State *s);
int limit_level(int percent, double exact);
long schedule_last(const Config *c, long now);
bool power_due(const Config *c, double now, State *s);
const char *phase_name(Phase p);
