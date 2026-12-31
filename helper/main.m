// SPDX-License-Identifier: GPL-2.0-only
// charge-control-helper: the small root service behind the Chargadillo menu bar app.
// It reads settings, decides a target (policy.c), and hands it to macOS's own charge limit
// through batt's PowerUI bridge (third_party/batt). macOS does the actual charging control,
// so the last target stays in force while the Mac sleeps or if this service stops.
// apply_target and registered_limit are adapted from batt's powerui.go and registration.go (GPL-2.0),
// rewritten in Objective-C in December 2026. See NOTICE.md.
//
// Usage: run | status | apple-default (root for run and apple-default)
#import <Foundation/Foundation.h>
#import <IOKit/IOMessage.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#include <fcntl.h>
#include <math.h>
#include <notify.h>
#include <sys/stat.h>
#include <unistd.h>
#include "policy.h"
#include "sensors.h"
#include "../third_party/batt/powerui.h"

#define DIR_PATH    @"/Library/Application Support/ChargeControl"
#define CONFIG_PATH "/Library/Application Support/ChargeControl/config.json"
#define STATE_PATH  DIR_PATH @"/state.json"
#define STATUS_PATH DIR_PATH @"/status.json"
#define HISTORY_PATH DIR_PATH @"/history.csv"
#define LOG_PATH    @"/Library/Logs/ChargeControl.log"
#define CHANGED     "local.chargecontrol.config"

static Config gConfig;
static State gState;
static bool gAppleApplied;
static int gLastTarget = -1;
static NSString *gError, *gNotice;
static bool gSleeping;
static long gLastStep;
static NSMutableArray<NSDate *> *gRepairs;
static NSDate *gBackoffUntil;
static io_connect_t gPower;

// ---- Files ---------------------------------------------------------------------------

static void trim(NSString *path, unsigned long long max) {
    if ([[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize] <= max) return;
    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSArray *lines = [s componentsSeparatedByString:@"\n"];
    NSArray *keep = [lines subarrayWithRange:NSMakeRange(lines.count / 2, lines.count - lines.count / 2)];
    [[keep componentsJoinedByString:@"\n"] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod(path.fileSystemRepresentation, 0644);
}

static void append(NSString *path, NSString *line, unsigned long long max) {
    trim(path, max);
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0644);
    if (fd < 0) return;
    NSData *d = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    (void)write(fd, d.bytes, d.length);
    close(fd);
}

static void note(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void note(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap]; va_end(ap);
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    append(LOG_PATH, [NSString stringWithFormat:@"%@  %@", [f stringFromDate:NSDate.date], m], 1 << 20);
}

static void write_json(NSDictionary *d, NSString *path) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:nil];
    [data writeToFile:path options:NSDataWritingAtomic error:nil];
    chmod(path.fileSystemRepresentation, 0644);
}

// The settings file belongs to the user, so treat its contents as untrusted: numbers only,
// clamped to safe ranges. Its folder belongs to root, so it cannot be swapped for a link.
static bool load_config(Config *out) {
    int fd = open(CONFIG_PATH, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return false;
    struct stat st; char buf[4096]; ssize_t n = -1;
    if (!fstat(fd, &st) && S_ISREG(st.st_mode)) n = read(fd, buf, sizeof buf);
    close(fd);
    if (n <= 0 || n == sizeof buf) return false;
    id o = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:buf length:(NSUInteger)n] options:0 error:nil];
    if (![o isKindOfClass:NSDictionary.class]) return false;
    double (^num)(NSString *, double) = ^(NSString *k, double fallback) {
        id v = o[k];
        double d = [v isKindOfClass:NSNumber.class] ? [v doubleValue] : fallback;
        return isfinite(d) && fabs(d) < 1e11 ? d : fallback;
    };
    Config c = { num(@"apple", 0) != 0 ? MODE_APPLE : MODE_APP, (int)num(@"limit", 80), (int)num(@"range", 0),
                 num(@"heat", 1) != 0, num(@"heatStop", 35), num(@"heatResume", 32), (long)num(@"fullRequested", 0),
                 (int)num(@"powerMode", 0), num(@"powerAdapter", 0) != 0, num(@"powerRequested", 0),
                 num(@"scheduleOn", 0) != 0, (int)num(@"scheduleDays", 0), (int)num(@"scheduleMinute", 0), num(@"scheduleFrom", 0) };
    config_clamp(&c);
    *out = c;
    return true;
}

static void load_state(void) {
    state_init(&gState);
    NSData *d = [NSData dataWithContentsOfFile:STATE_PATH];
    NSDictionary *o = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if (![o isKindOfClass:NSDictionary.class]) return;
    gState.full_done = [o[@"fullDone"] longValue];
    gState.full_reached = [o[@"fullReached"] boolValue];
    gState.full_on_adapter = [o[@"fullOnAdapter"] boolValue];
    gState.last_limit = [o[@"lastLimit"] intValue];
    gState.last_range = [o[@"lastRange"] intValue];
    gState.topping_up = [o[@"toppingUp"] boolValue];
    gState.going_down = [o[@"goingDown"] boolValue];
    gState.resting = [o[@"resting"] boolValue];
    gState.power_done = [o[@"powerDone"] doubleValue];
    gAppleApplied = [o[@"appleApplied"] boolValue];
}

static void save_state(void) {
    static NSDictionary *last;
    NSDictionary *o = @{ @"fullDone": @(gState.full_done), @"fullReached": @(gState.full_reached), @"fullOnAdapter": @(gState.full_on_adapter), @"lastLimit": @(gState.last_limit),
                         @"lastRange": @(gState.last_range), @"toppingUp": @(gState.topping_up), @"goingDown": @(gState.going_down), @"resting": @(gState.resting), @"powerDone": @(gState.power_done), @"appleApplied": @(gAppleApplied) };
    if ([o isEqual:last]) return;
    last = o; write_json(o, STATE_PATH);
}

// ---- macOS charge limit --------------------------------------------------------------

static NSString *take(char *err) {
    NSString *s = err ? @(err) : @"unknown error";
    free(err);
    return s;
}

// Runs pmset and returns what it prints, nil if it could not start. Don't use NSTask's waitUntilExit for this: it keeps
// the run loop going, so another step could run in the middle of this one, which would then carry on with an old
// battery reading. Seen just after a wake.
static NSString *pmset(NSString *arguments) {
    FILE *f = popen([NSString stringWithFormat:@"LC_ALL=C /usr/bin/pmset %@ 2>/dev/null", arguments].UTF8String, "r");
    if (!f) return nil;
    NSMutableData *d = [NSMutableData data]; char buf[4096]; size_t n;
    while ((n = fread(buf, 1, sizeof buf, f)) > 0) [d appendBytes:buf length:n];
    pclose(f);
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

// The limit powerd is enforcing: 0 = none, -1 = could not tell.
static int registered_limit(void) {
    NSString *s = pmset(@"-g battlimit");
    if (!s) return -1;
    if ([s containsString:@"No battery level limits set"]) return 0;
    if (![s containsString:@"Battery level limits:"]) return -1;
    int found = 0;
    NSRegularExpression *rows = [NSRegularExpression regularExpressionWithPattern:@"\\{[^{}]*\\}" options:0 error:nil];
    NSRegularExpression *soc = [NSRegularExpression regularExpressionWithPattern:@"chargeSocLimitSoc\\s*=\\s*(\\d+)" options:0 error:nil];
    for (NSTextCheckingResult *m in [rows matchesInString:s options:0 range:NSMakeRange(0, s.length)]) {
        NSString *row = [s substringWithRange:m.range];
        if (![row containsString:@"manualChargeLimit"]) continue;
        if ([row rangeOfString:@"Terminated\\s*=\\s*1" options:NSRegularExpressionSearch].length) continue;
        NSTextCheckingResult *v = [soc firstMatchInString:row options:0 range:NSMakeRange(0, row.length)];
        if (v) found = [row substringWithRange:[v rangeAtIndex:1]].intValue;
    }
    return found;
}

// Same order as batt's powerui.go: write the exact target and ask the agent to reload it.
// 100 releases the limit. Returns 1 if something changed, 0 if it was already right, -1 on error.
static int apply_target(int target) {
    int pref = 0, pref_on = 0, agent = 0, agent_on = 0; char *err = NULL;
    if (batt_powerui_get_preferences(&pref, &pref_on, &err) || batt_powerui_get_limit(&agent, &agent_on, &err)) {
        gError = take(err); return -1;
    }
    if (target >= 100) {
        if (!pref_on && !agent_on && registered_limit() <= 0) return 0;
        if (!agent_on && batt_powerui_enable(&err)) { gError = take(err); return -1; }   // it only disables while enabled
        if (batt_powerui_disable(&err)) { gError = take(err); return -1; }
        return 1;
    }
    if (pref_on && agent_on && pref == target && agent == target) return 0;
    if (!agent_on) {
        // Save the target first, so enabling does not start from Apple's 80% default.
        if (batt_powerui_write_preferences(target, &err) || batt_powerui_enable(&err)) { gError = take(err); return -1; }
        usleep(200000);
    }
    if (batt_powerui_write_preferences(target, &err)) { gError = take(err); return -1; }
    for (int i = 0; i < 10; i++) {
        usleep(100000);
        if (!batt_powerui_get_limit(&agent, &agent_on, &err) && agent_on && agent == target) return 1;
        if (err) { free(err); err = NULL; }
    }
    gError = [NSString stringWithFormat:@"macOS has not taken the %d%% limit yet (it reports %d%%)", target, agent_on ? agent : 100];
    return -1;
}

static int apple_default(void) {
    char *err = NULL; int limit = 0, on = 0;
    if (batt_powerui_enable(&err) || batt_powerui_set_limit(80, &err)) { gError = take(err); return -1; }
    usleep(300000);
    if (batt_powerui_get_limit(&limit, &on, &err)) { gError = take(err); return -1; }
    if (!on || limit != 80) { gError = [NSString stringWithFormat:@"macOS reports %d%%, enabled=%d", limit, on]; return -1; }
    return 0;
}

// ---- macOS energy mode ---------------------------------------------------------------

// The same setting as Energy Mode in System Settings and Apple's battery menu, for one power source.
// pmset reports success for a mode the Mac doesn't have, so the app reads the mode back itself.
static void set_power_mode(int mode, bool adapter) {
    pmset([NSString stringWithFormat:@"-%c powermode %d", adapter ? 'c' : 'b', mode]);
    note(@"energy mode %@ asked for %@", @[@"automatic", @"low power", @"high power"][(NSUInteger)mode], adapter ? @"the charger" : @"battery");
}

// ---- One pass ------------------------------------------------------------------------

static void step(NSString *why) {
    @autoreleasepool {
        load_config(&gConfig);   // on failure keep the last good settings
        if (power_due(&gConfig, NSDate.date.timeIntervalSince1970, &gState)) set_power_mode(gConfig.power_mode, gConfig.power_adapter);
        Reading r = {0};
        if (!read_battery(&r)) { gError = @"no battery reading"; return; }
        r.temperature = read_battery_temperature();
        r.now = (long)time(NULL);
        r.sleeping = gSleeping;
        // Steps come at least every 25 s while awake, so a longer gap means the Mac slept.
        if (gLastStep && r.now - gLastStep > 60)
            note(@"looked again after %ld min asleep: battery %d%% (exact %.1f), %.1f C, adapter %d, charging %d, macOS limit %d", (r.now - gLastStep + 30) / 60,
                 r.percent, r.exact, r.temperature, r.adapter, r.charging, registered_limit());
        gLastStep = r.now;
        tzset();   // the time zone may have changed since the last look
        Decision d = decide(&gConfig, &r, &gState);
        static bool scheduled;
        if (d.scheduled != scheduled) note(d.scheduled ? @"scheduled charge to full: starts, or waits for the charger" : @"scheduled charge to full: over");
        scheduled = d.scheduled;
        gError = nil;

        if (gConfig.mode == MODE_APPLE) {
            if (!gAppleApplied) {
                if (apple_default() == 0) { gAppleApplied = true; note(@"back to Apple's 80%% limit"); }
                else note(@"ERROR: could not go back to Apple's 80%% limit: %@", gError);
            }
            gLastTarget = -1; gNotice = nil;
        } else if (!gBackoffUntil || gBackoffUntil.timeIntervalSinceNow < 0) {
            gBackoffUntil = nil; gAppleApplied = false;
            int changed = apply_target(d.target);
            if (changed < 0) note(@"ERROR: target %d%%: %@", d.target, gError);
            else if (changed) {
                note(@"target %d%% (%s, battery %d%%, exact %.1f, %.1f C, adapter %d, charging %d, %@)", d.target, phase_name(d.phase),
                     r.percent, r.exact, r.temperature, r.adapter, r.charging, why);
                if (gLastTarget == d.target) {   // someone else changed it
                    gNotice = @"Another app or System Settings changed the limit. It was set back.";
                    [gRepairs addObject:NSDate.date];
                    while (gRepairs.count && gRepairs.firstObject.timeIntervalSinceNow < -600) [gRepairs removeObjectAtIndex:0];
                    if (gRepairs.count > 4) {
                        gBackoffUntil = [NSDate dateWithTimeIntervalSinceNow:600]; [gRepairs removeAllObjects];
                        gNotice = @"Another app keeps changing the limit. Trying again in 10 minutes.";
                        note(@"WARNING: the limit keeps being changed from outside; waiting 10 minutes");
                    }
                } else if (!gRepairs.count) gNotice = nil;
            }
            if (changed >= 0) gLastTarget = d.target;
        }
        save_state();

        int full_override = 0; char *err = NULL;
        if (batt_powerui_full_charge_override(&full_override, &err)) free(err);
        NSMutableDictionary *s = [@{
            @"version": @8, @"time": @(r.now), @"percent": @(r.percent), @"adapter": @(r.adapter), @"charging": @(r.charging),
            @"phase": @(phase_name(d.phase)), @"target": @(gConfig.mode == MODE_APPLE ? 80 : d.target), @"registered": @(registered_limit()),
            @"fullActive": @(d.full_active), @"scheduled": @(d.scheduled), @"macosFullCharge": @(full_override != 0),
        } mutableCopy];
        if (!isnan(r.temperature)) s[@"temperature"] = @(round(r.temperature * 10) / 10);
        if (gError) s[@"error"] = gError;
        if (gNotice) s[@"notice"] = gNotice;
        write_json(s, STATUS_PATH);

        static long last_sample; static int last_percent = -1;
        if (r.now - last_sample >= 300 || r.percent != last_percent) {
            append(HISTORY_PATH, [NSString stringWithFormat:@"%ld,%d,%.1f,%d,%d,%d", r.now, r.percent, isnan(r.temperature) ? 0 : r.temperature,
                                  r.adapter, r.charging, d.target], 1 << 20);
            last_sample = r.now; last_percent = r.percent;
        }
    }
}

static void power_changed(void *ref) { (void)ref; step(@"power change"); }
static void on_sleep(void *ref, io_service_t svc, natural_t msg, void *arg) {
    (void)ref; (void)svc;
    if (msg == kIOMessageSystemWillSleep) {
        gSleeping = true; step(@"going to sleep"); gSleeping = false;
        note(@"going to sleep: battery limit handed to macOS is %d%%", gConfig.mode == MODE_APPLE ? 80 : gLastTarget);
    }
    if (msg == kIOMessageSystemWillSleep || msg == kIOMessageCanSystemSleep) IOAllowPowerChange(gPower, (long)arg);
    if (msg == kIOMessageSystemHasPoweredOn) step(@"awake");
}

static int run(void) {
    if (!batt_powerui_custom_limits() || !batt_powerui_supported()) {
        note(@"ERROR: this macOS version's charge limit is not one this helper knows; nothing was changed");
        return 0;   // a clean exit, so launchd does not keep restarting it
    }
    gRepairs = [NSMutableArray array];
    if (!load_config(&gConfig)) { gConfig = (Config){ MODE_APP, 80, 0, true, 35, 32, 0, 0, false, 0, false, 0, 0, 0 }; note(@"no readable settings, using 80%%"); }
    load_state();
    note(@"started (limit %d%%)", gConfig.limit);
    CFRunLoopRef loop = CFRunLoopGetMain();
    CFRunLoopSourceRef src = IOPSNotificationCreateRunLoopSource(power_changed, NULL);
    if (src) CFRunLoopAddSource(loop, src, kCFRunLoopDefaultMode);
    IONotificationPortRef port = NULL; io_object_t notifier = 0;
    gPower = IORegisterForSystemPower(NULL, &port, on_sleep, &notifier);
    if (gPower) CFRunLoopAddSource(loop, IONotificationPortGetRunLoopSource(port), kCFRunLoopDefaultMode);
    int token = 0;
    notify_register_dispatch(CHANGED, &token, dispatch_get_main_queue(), ^(int t) { (void)t; step(@"settings"); });
    // Wall-clock time, so it is due as soon as the Mac wakes, also in the short background wakes
    // macOS makes every few minutes. An ordinary timer stands still during sleep and misses those.
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_walltime(NULL, 20 * NSEC_PER_SEC), 20 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{ step(@"timer"); });
    dispatch_resume(timer);
    step(@"start");
    CFRunLoopRun();
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *cmd = argc > 1 ? @(argv[1]) : @"status";
        if ([cmd isEqual:@"run"] || [cmd isEqual:@"apple-default"]) {
            if (geteuid() != 0) { fprintf(stderr, "needs root\n"); return 1; }
            if ([cmd isEqual:@"run"]) return run();
            int r = apple_default();
            printf("%s\n", r ? gError.UTF8String : "Apple's 80% limit is back on");
            return r ? 1 : 0;
        }
        if (![cmd isEqual:@"status"]) { fprintf(stderr, "usage: run | status | apple-default\n"); return 64; }
        int limit = 0, on = 0; char *err = NULL;
        if (batt_powerui_get_limit(&limit, &on, &err)) printf("macOS limit: %s\n", take(err).UTF8String);
        else printf("macOS limit: %s %d%%\n", on ? "on" : "off", limit);
        printf("enforced now: %d (0 = none)\n", registered_limit());
        NSString *s = [NSString stringWithContentsOfFile:STATUS_PATH encoding:NSUTF8StringEncoding error:nil];
        printf("helper: %s\n", s ? s.UTF8String : "not installed or not running");
        return 0;
    }
}
