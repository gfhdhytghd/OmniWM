// SPDX-License-Identifier: GPL-2.0-only
#pragma once
#include <stdbool.h>
#include <stdint.h>
// Called synchronously on the main run loop. 0 = inspect, 1 = move, 2 = resize.
typedef int (*HyprVDrag)(uint32_t window, int phase, double dx, double dy, double width, double height);
void HyprVStart(HyprVDrag handler);
bool HyprVEnabled(void);
void HyprVRestack(const char *request);
