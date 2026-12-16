// SPDX-License-Identifier: GPL-2.0-only
#pragma once
#include <stdbool.h>
#include <stdint.h>
// Called synchronously on the main run loop. 0 = inspect, 1 = start, 2 = drag, 3 = finish, 4 = cancel.
typedef int (*HyprVDrag)(uint32_t window, int phase, double x, double y, bool resize);
void HyprVStart(HyprVDrag handler);
bool HyprVEnabled(void);
void HyprVRestack(const char *request);
void HyprVSetDragElement(void *element);
