// SPDX-License-Identifier: GPL-2.0-only
#pragma once
#include <stdbool.h>
#include <stdint.h>
// Called synchronously on the main run loop. 0 = inspect, 1 = start, 2 = drag, 3 = finish, 4 = cancel, 5 = begin shared-height resize. Inspect returns 2 for axis lock.
// Option-three-finger move: 6 begin, 7 absolute normalized displacement, 8 commit, 9 cancel.
void HyprVSlideFloat(void *element, double x, double y);
typedef int (*HyprVDrag)(uint32_t window, int phase, double x, double y, bool resize);
// Returns true if an existing panel was brought from a different workspace.
typedef bool (*HyprVBringPanel)(int32_t pid);
void HyprVSetPanelHandler(HyprVBringPanel handler);
void HyprVStart(HyprVDrag handler);
bool HyprVEnabled(void);
void HyprVSetDragElement(void *element);
void HyprVFocusBorder(uint32_t wid);

void HyprVVerifyOrder(const char *request);
