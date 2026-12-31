// SPDX-License-Identifier: GPL-2.0-only
#pragma once
#include "policy.h"
// Percent, adapter, charging, full. Returns false if there is no battery reading.
bool read_battery(Reading *r);
// Hottest battery temperature in Celsius (read only), NAN if no sensor answers.
double read_battery_temperature(void);
