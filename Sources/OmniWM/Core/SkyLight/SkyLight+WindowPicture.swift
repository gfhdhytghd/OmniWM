// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension SkyLight {
    func scrollBackingImage(_ id: Int, size: CGSize, scale: CGFloat) -> CGImage? {
        guard var wid = UInt32(exactly: id), wid != 0, let capture = surfaces.captureWindowList else { return nil }
        // A display crop omits off-screen pixels. Never stretch it over a complete tile.
        let options: UInt32 = (1 << 11) | (1 << 15)
        guard let images = capture(getMainConnectionID(), &wid, 1, options)?.takeRetainedValue(),
              let image = Self.firstCapturedImage(in: images),
              abs(CGFloat(image.width) - size.width * scale) <= 2,
              abs(CGFloat(image.height) - size.height * scale) <= 2 else { return nil }
        return image
    }

    func windowPictureDeferred(for token: WindowToken) async throws -> CGImage? {
        try Task.checkCancellation()
        guard let wid = UInt32(exactly: token.windowId), wid != 0,
              let connection = windowInfoConnection(),
              let captureWindowList = surfaces.captureWindowList
        else { return nil }
        return try await connection.perform { [
            windowQueryWindows = queries.windowQueryWindows,
            windowQueryResultCopyWindows = queries.windowQueryResultCopyWindows,
            windowIteratorAdvance = queries.windowIteratorAdvance,
            windowIteratorGetWindowID = queries.windowIteratorGetWindowID,
            windowIteratorGetPID = queries.windowIteratorGetPID
        ] cid in
            guard let query = windowQueryWindows(cid, [NSNumber(value: wid)] as CFArray, 0)?.takeRetainedValue(),
                  let iterator = windowQueryResultCopyWindows(query)?.takeRetainedValue(),
                  windowIteratorAdvance(iterator),
                  windowIteratorGetWindowID(iterator) == wid,
                  windowIteratorGetPID(iterator) == token.pid
            else { return nil }
            var windowId = wid
            let fullBackingCaptureOptions: UInt32 = (1 << 11) | (1 << 15)
            guard let images = captureWindowList(cid, &windowId, 1, fullBackingCaptureOptions)?.takeRetainedValue()
            else { return nil }
            return Self.firstCapturedImage(in: images)
        }
    }
}
