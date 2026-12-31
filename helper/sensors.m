// SPDX-License-Identifier: GPL-2.0-only
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#include <math.h>
#include "sensors.h"

static id battery_property(NSString *key) {
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
    if (!s) return nil;
    id v = CFBridgingRelease(IORegistryEntryCreateCFProperty(s, (__bridge CFStringRef)key, kCFAllocatorDefault, 0));
    IOObjectRelease(s);
    return v;
}

bool read_battery(Reading *r) {
    NSNumber *pct = battery_property(@"CurrentCapacity");
    if (![pct isKindOfClass:NSNumber.class]) return false;
    r->percent = pct.intValue;
    r->adapter = [battery_property(@"ExternalConnected") boolValue];
    r->charging = [battery_property(@"IsCharging") boolValue];
    r->full = [battery_property(@"FullyCharged") boolValue];
    NSDictionary *data = battery_property(@"BatteryData");
    if (![data isKindOfClass:NSDictionary.class]) data = nil;
    double now = [data[@"AppleRawCurrentCapacity"] doubleValue], full = [data[@"AppleRawMaxCapacity"] doubleValue];
    r->exact = now > 0 && full > 0 ? now / full * 100 : NAN;
    r->level = limit_level(r->percent, r->exact);
    return r->percent >= 0 && r->percent <= 100;
}

// The System Management Controller's read-only key interface.
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } vers;
    struct { uint16_t version, length; uint32_t cpu, gpu, mem; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t data32;
    uint8_t bytes[32];
} SMCMessage;
_Static_assert(sizeof(SMCMessage) == 80, "SMC message layout");

static bool smc_float(io_connect_t port, const char *name, float *out) {
    SMCMessage in = {0}, reply = {0};
    size_t n = sizeof reply;
    in.key = (uint32_t)name[0] << 24 | (uint32_t)name[1] << 16 | (uint32_t)name[2] << 8 | (uint32_t)name[3];
    in.command = 9;   // key info
    if (IOConnectCallStructMethod(port, 2, &in, sizeof in, &reply, &n) || reply.result) return false;
    if (reply.info.size != 4 || reply.info.type != 'flt ') return false;
    in.info.size = 4;
    in.command = 5;   // read
    n = sizeof reply;
    if (IOConnectCallStructMethod(port, 2, &in, sizeof in, &reply, &n) || reply.result) return false;
    memcpy(out, reply.bytes, 4);
    return true;
}

double read_battery_temperature(void) {
    double hottest = NAN;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (s) {
        io_connect_t port = 0;
        if (IOServiceOpen(s, mach_task_self(), 0, &port) == KERN_SUCCESS) {
            for (const char **k = (const char *[]){ "TB0T", "TB1T", "TB2T", NULL }; *k; k++) {
                float f;
                if (smc_float(port, *k, &f) && f > 1 && f < 90 && !(f <= hottest)) hottest = f;
            }
            IOServiceClose(port);
        }
        IOObjectRelease(s);
    }
    if (isnan(hottest)) {   // older layout: hundredths of a degree
        double v = [battery_property(@"Temperature") doubleValue] / 100.0;
        if (v > 1 && v < 90) hottest = v;
    }
    return hottest;
}
