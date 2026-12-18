// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Dispatch
import Foundation

// A position write runs on each application's own AX thread. Start slower
// clients first so their windows reach the compositor closer to the same time.
struct ScrollWriteTiming {
    private(set) var estimate: UInt64 = 0

    mutating func observe(_ elapsed: UInt64) {
        let sample = min(elapsed, 10_000_000)
        estimate = estimate == 0 ? sample : (estimate * 3 + sample) / 4
    }

    func delay(relativeTo slowest: UInt64) -> Int {
        guard estimate > 0, slowest > estimate + 1_000_000 else { return 0 }
        return Int(min(6_000_000, slowest - estimate - 500_000))
    }
}

extension AppAXContext {
    func unsuppressFrameWrites(for windowIds: [Int]) {
        guard !windowIds.isEmpty else { return }
        for windowId in windowIds {
            frameDelivery.unsuppressFrameWrite(for: windowId)
        }
    }

    func setClosingFramesBatch(_ frames: [AXClosingFrameTarget]) {
        guard let thread = axThread, !frames.isEmpty else { return }
        if let drain = frameDelivery.enqueueClosingFrames(frames) {
            scheduleClosingFrameDrain(drain, on: thread)
        }
    }

    func setFramesBatch(
        _ frames: [AXFrameApplicationRequest],
        scrollDelay: Int = 0,
        completion: @escaping @MainActor ([AXFrameApplyResult]) -> Void
    ) {
        guard let thread = axThread else {
            completion(unavailableFrameApplyResults(for: frames))
            return
        }
        let outcome = frameDelivery.enqueueFrames(
            frames,
            callbackGeneration: callbackGeneration,
            completion: completion
        )
        for delivery in outcome.deliveries {
            delivery.deliver()
        }
        guard let drain = outcome.drain else { return }
        guard scrollDelay > 0, drain.items.count == 1, let item = drain.items.first,
              !item.request.verify, item.request.components == .position else {
            scheduleFrameDrain(drain, on: thread)
            return
        }
        // Reserve the mailbox first. Newer writes and cancellation still use
        // its normal generation checks. Never block either run loop.
        DispatchQueue.main.asyncAfter(deadline: .now() + .nanoseconds(scrollDelay)) { [weak self] in
            guard let self, let thread = axThread,
                  frameDelivery.inFlightFrameWrite(for: item.request.windowId)?.requestId == item.request.requestId
            else { return }
            scheduleFrameDrain(drain, on: thread)
        }
    }

    func setParkFramesBatch(
        _ frames: [AXFrameApplicationRequest],
        completion: @escaping @MainActor ([AXFrameApplyResult]) -> Void
    ) {
        guard let thread = axThread else {
            completion(unavailableFrameApplyResults(for: frames))
            return
        }
        let outcome = frameDelivery.enqueueParkFrames(
            frames,
            callbackGeneration: callbackGeneration,
            completion: completion
        )
        for delivery in outcome.deliveries {
            delivery.deliver()
        }
        if let drain = outcome.drain {
            scheduleParkFrameDrain(drain, on: thread)
        }
    }

    private func unavailableFrameApplyResults(
        for frames: [AXFrameApplicationRequest]
    ) -> [AXFrameApplyResult] {
        frames.map {
            AXFrameApplyResult(
                requestId: $0.requestId,
                pid: $0.pid,
                windowId: $0.windowId,
                expectedWindow: $0.expectedWindow,
                targetFrame: $0.frame,
                currentFrameHint: $0.currentFrameHint,
                writeResult: .skipped(
                    targetFrame: $0.frame,
                    currentFrameHint: $0.currentFrameHint,
                    failureReason: .contextUnavailable,
                    components: $0.components
                ),
                traceRequestId: $0.traceRequestId
            )
        }
    }

    private func scheduleFrameDrain(
        _ drain: AppAXFrameMailbox.Drain,
        on thread: Thread
    ) {
        nonisolated(unsafe) let appThread = thread
        let batchId = UUID()
        let execution = makeFrameDrainExecution(drainId: drain.id, lane: .ordinary)

        let batchJob = appThread.runInLoopAsync(autoCheckCancelled: false) { [self, execution] job in
            AppAXContextRuntimeMetrics.shared.noteOrdinaryStarted(drain.items)
            let start = DispatchTime.now().uptimeNanoseconds
            let results = execution.execute(drain, job: job)
            let elapsed = DispatchTime.now().uptimeNanoseconds &- start
            scheduleOnMainRunLoop { [weak self] in
                guard let self else { return }
                if drain.items.count == 1, let item = drain.items.first,
                   !item.request.verify, item.request.components == .position,
                   let result = results.first, result.didAttemptWrite, result.writeResult.failureReason == nil {
                    scrollWriteTiming.observe(elapsed)
                }
                let outcome = frameDelivery.finishFrames(batchId: batchId, drainId: drain.id, results: results)
                for delivery in outcome.deliveries {
                    delivery.deliver()
                }
                if let nextDrain = outcome.drain, let nextThread = self.axThread {
                    scheduleFrameDrain(nextDrain, on: nextThread)
                }
            }
        }
        frameDelivery.trackFrameJob(batchJob, batchId: batchId)
    }

    private func scheduleParkFrameDrain(
        _ drain: AppAXFrameMailbox.Drain,
        on thread: Thread
    ) {
        nonisolated(unsafe) let appThread = thread
        let execution = makeFrameDrainExecution(drainId: drain.id, lane: .park)

        let batchJob = appThread.runInLoopAsync(autoCheckCancelled: false) { [self, execution] job in
            AppAXContextRuntimeMetrics.shared.noteParkStarted(drain.items)
            let results = execution.execute(drain, job: job)
            scheduleOnMainRunLoop { [weak self] in
                guard let self else { return }
                let outcome = frameDelivery.finishParkFrames(drainId: drain.id, results: results)
                for delivery in outcome.deliveries {
                    delivery.deliver()
                }
                if let nextDrain = outcome.drain, let nextThread = self.axThread {
                    scheduleParkFrameDrain(nextDrain, on: nextThread)
                }
            }
        }
        frameDelivery.trackParkFrameJob(batchJob)
    }

    private func scheduleClosingFrameDrain(
        _ drain: AppAXClosingFrameMailbox.Drain,
        on thread: Thread
    ) {
        nonisolated(unsafe) let appThread = thread
        let batchId = UUID()
        let execution = frameDelivery.closingExecution(metricsToken: writeMetricsToken)
        let batchJob = appThread.runInLoopAsync(autoCheckCancelled: false) { [self] job in
            let cancelledCount = execution.execute(drain, job: job)
            scheduleOnMainRunLoop { [weak self] in
                guard let self else { return }
                if let nextDrain = frameDelivery.finishClosingFrames(
                       batchId: batchId, drainId: drain.id,
                       cancelledCount: cancelledCount
                   ),
                   let nextThread = self.axThread
                {
                    scheduleClosingFrameDrain(nextDrain, on: nextThread)
                }
            }
        }
        frameDelivery.trackClosingFrameJob(batchJob, batchId: batchId)
    }
}
