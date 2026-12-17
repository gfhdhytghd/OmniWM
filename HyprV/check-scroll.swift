// SPDX-License-Identifier: GPL-2.0-only
// Run with swift HyprV/check-scroll.swift WINDOW_ID [seconds], then scroll
// in one direction. Read only WindowServer geometry, never window contents.
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard (2...3).contains(args.count), let id = CGWindowID(args[1]), id != 0,
      let seconds = Double(args.count == 3 ? args[2] : "3"), seconds >= 1, seconds <= 60 else {
    print("Usage: swift HyprV/check-scroll.swift WINDOW_ID [seconds, 1-60]")
    exit(2)
}

let start = ProcessInfo.processInfo.systemUptime
var samples: [CGFloat] = []
while ProcessInfo.processInfo.systemUptime - start < seconds {
    autoreleasepool {
        guard let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let window = windows.first(where: { ($0[kCGWindowNumber as String] as? CGWindowID) == id }),
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              rect.minX != samples.last else { return }
        samples.append(rect.minX)
    }
    Thread.sleep(forTimeInterval: 0.004)
}

guard let first = samples.first, let last = samples.last, abs(last - first) >= 64 else {
    print("Inconclusive. Keep the window open and scroll at least 64 points in one direction.")
    exit(2)
}
let largest = zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
let travel = abs(last - first)
print("Travel \(travel) pt, \(Set(samples).count) distinct positions, largest step \(largest) pt")
// Smoke test for jumps straight to the destination, not a frame rate benchmark.
exit(Set(samples).count >= 4 && largest < travel * 0.9 ? 0 : 1)
