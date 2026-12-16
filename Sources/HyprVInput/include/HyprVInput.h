// SPDX-License-Identifier: GPL-2.0-only
#pragma once
#include <stdbool.h>
#include <stdint.h>
// Called synchronously on the main run loop. 0 = inspect, 1 = start, 2 = drag, 3 = finish, 4 = cancel, 5 = begin shared-height resize. Inspect returns 2 for axis lock.
// Option-three-finger move: 6 begin, 7 absolute normalized displacement, 8 commit, 9 cancel.
void HyprVSlideFloat(void *element, double x, double y);
typedef int (*HyprVDrag)(uint32_t window, int phase, double x, double y, bool resize);
void HyprVStart(HyprVDrag handler);
bool HyprVEnabled(void);
void HyprVRestack(const char *request);
void HyprVSetDragElement(void *element);
void HyprVFocusBorder(uint32_t wid);
