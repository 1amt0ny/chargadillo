#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-only
"""Sleep test: does the limit hold when the Mac is plugged in while asleep?

Waits for the charger to be unplugged, sets the limit 5 points above the battery with Recharge on
"Right away", then watches until the lid has been closed, the charger is back and the lid is open
again. Prints what it saw next to the helper's log and macOS's own sleep log, and puts the settings
back. It changes nothing if the charger is not unplugged within the waiting time.

Usage: sleep-test.py [hours to wait for the unplug, default 2]   |   sleep-test.py --check
"""
import json, re, signal, subprocess, sys, time

DIR = "/Library/Application Support/ChargeControl/"
CONFIG, STATUS, LOG = DIR + "config.json", DIR + "status.json", "/Library/Logs/ChargeControl.log"
MARGIN, MAX_HOURS = 5, 4
KEYS = ("limit", "range")


def out(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True).stdout


def say(text):
    print(time.strftime("%Y-%m-%d %H:%M:%S ") + text, flush=True)


def battery():
    s = out("/usr/bin/pmset", "-g", "batt")
    return int(re.search(r"(\d+)%", s).group(1)), "AC Power" in s, "; charging" in s


def lid_closed():
    return '"AppleClamshellState" = Yes' in out("/usr/sbin/ioreg", "-r", "-k", "AppleClamshellState", "-d", "1")


def load():
    with open(CONFIG) as f:
        return json.load(f)


def save(change):
    c = load()
    c.update(change)
    with open(CONFIG, "r+") as f:   # in place: the folder belongs to root
        f.truncate(0)
        f.write(json.dumps(c))
    subprocess.run(["/usr/bin/notifyutil", "-p", "local.chargecontrol.config"], check=True)


def report(start, target, peak):
    since = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(start))
    print("\n== Helper log")
    with open(LOG) as f:
        print("".join(l for l in f if l[:19] >= since), end="")
    print("\n== macOS sleep log")
    for l in out("/usr/bin/pmset", "-g", "log").splitlines():
        if l[:19] >= since and re.match(r"\S+ \S+ \S+ (Sleep|Wake|DarkWake)\s", l):
            print(l[:170])
    p, adapter, charging = battery()
    print(f"\n== Result\nlimit {target}%, highest seen {peak}%, now {p}%, adapter {adapter}, charging {charging}")
    print("PASS" if target - 1 <= p and peak <= target + 1 else "LOOK CLOSER: outside the limit to limit + 1 range")


def main():
    if "--check" in sys.argv:   # exercises every reading and writes the present settings back unchanged
        before = load()
        save({k: before[k] for k in KEYS})
        time.sleep(3)
        print(battery(), "lid closed:", lid_closed(), "settings unchanged:", load() == before, open(STATUS).read())
        return
    signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
    deadline = time.time() + 3600 * float(sys.argv[1] if len(sys.argv) > 1 else 2)
    say("waiting for the charger to be unplugged")
    while battery()[1]:
        if time.time() > deadline:
            sys.exit("not unplugged in time; nothing was changed")
        time.sleep(3)

    start, before = time.time(), load()
    level = battery()[0]
    test = {"limit": max(20, min(95, level + MARGIN)), "range": 0}
    save(test)
    say(f"unplugged at {level}%: limit set to {test['limit']}%, was {before['limit']}% with gap {before['range']}")
    try:
        last, tick, peak, was_closed, plugged_open = None, time.time(), level, False, 0
        while True:
            now = time.time()
            if now - tick > 30:
                say(f"asleep for {(now - tick) / 60:.1f} min")
            tick = now
            p, adapter, charging = battery()
            closed = lid_closed()
            peak = max(peak, p)
            seen = (p, adapter, charging, closed)
            if seen != last:
                say(f"battery {p}%, adapter {adapter}, charging {charging}, lid {'closed' if closed else 'open'}")
                last = seen
            was_closed |= closed
            plugged_open = plugged_open + 1 if adapter and not closed else 0
            if plugged_open >= 6:   # about 20 seconds, so the helper has had its turn
                if was_closed:
                    report(start, test["limit"], peak)
                else:
                    say("plugged in without the lid having been closed; no test")
                return
            if now - start > MAX_HOURS * 3600:
                say("gave up waiting for the end of the test")
                report(start, test["limit"], peak)
                return
            time.sleep(3)
    finally:
        c = load()
        if all(c[k] == test[k] for k in KEYS):
            save({k: before[k] for k in KEYS})
            say(f"settings put back: limit {before['limit']}%, gap {before['range']}")
        else:
            say("the settings were changed during the test, so they were left alone")


main()
