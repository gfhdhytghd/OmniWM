// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import CoreVideo
import IOSurface

final class OverviewPreviewFrame: @unchecked Sendable {
    private let pixelBuffer: CVPixelBuffer
    let surface: IOSurface
    let pixelSize: CGSize
    let contentsRect: CGRect

    init?(pixelBuffer: CVPixelBuffer, contentRect: CGRect? = nil, scaleFactor: CGFloat = 1) {
        guard let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else { return nil }
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        guard width > 0, height > 0, scaleFactor.isFinite, scaleFactor > 0 else { return nil }
        pixelSize = CGSize(width: width, height: height)
        if let contentRect {
            let normalized = CGRect(
                x: contentRect.minX * scaleFactor / width,
                y: contentRect.minY * scaleFactor / height,
                width: contentRect.width * scaleFactor / width,
                height: contentRect.height * scaleFactor / height
            ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !normalized.isNull, !normalized.isEmpty else { return nil }
            contentsRect = normalized
        } else {
            contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        self.surface = surface
        self.pixelBuffer = pixelBuffer
        self.surface.incrementUseCount()
    }

    deinit {
        surface.decrementUseCount()
    }
}

extension OverviewPreviewFrame {
    var layerContentsRect: CGRect {
        CGRect(
            x: contentsRect.minX, y: 1 - contentsRect.maxY,
            width: contentsRect.width, height: contentsRect.height
        )
    }

    func covers(_ request: OverviewPreviewRequest) -> Bool {
        CGFloat(surface.width) * contentsRect.width + 1 >= CGFloat(request.pixelWidth)
            && CGFloat(surface.height) * contentsRect.height + 1 >= CGFloat(request.pixelHeight)
    }
}

// Offscreen apps may publish a complete frame containing only their light backing color.
// Check the interior so transparent corners and a soft shadow cannot mask that frame.
enum SwipeFrameQuality {
    static func isFragment(width: Int, height: Int, target: CGSize) -> Bool {
        // Permit scale changes and modest layout differences, never stretch
        // a parked strip into a full window.
        guard width > 1, height > 1, target.width > 0, target.height > 0 else { return true }
        let xScale = CGFloat(width) / target.width
        let yScale = CGFloat(height) / target.height
        return min(xScale, yScale) < 0.25 || max(xScale, yScale) > 2 * min(xScale, yScale)
    }

    static func isBlank(width: Int, height: Int, stride: Int, bytes: UnsafeRawPointer) -> Bool {
        guard width >= 32, height >= 32, stride >= width * 4 else { return false }
        let pixels = bytes.assumingMemoryBound(to: UInt8.self)
        var darkest = 255
        var brightest = 0
        var opaque = false
        for row in 1 ... 30 {
            let y = row * (height - 1) / 31
            for column in 1 ... 46 {
                let x = column * (width - 1) / 47
                let p = pixels.advanced(by: y * stride + x * 4)
                // Premultiplied shadow pixels can look dark even on a blank
                // backing. Ignore the translucent fringe, not opaque text.
                let fringe = row <= 2 || row >= 29 || column <= 3 || column >= 44
                if p[3] <= 4 || (fringe && p[3] < 250) { continue }
                opaque = true
                darkest = min(darkest, Int(p[0]), Int(p[1]), Int(p[2]))
                brightest = max(brightest, Int(p[0]), Int(p[1]), Int(p[2]))
                if darkest < 225 || brightest - darkest > 10 { return false }
            }
        }
        return !opaque || darkest >= 225
    }

    static func isBlank(_ image: CGImage) -> Bool {
        guard image.width >= 160, image.height >= 120,
              let context = CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8,
                  bytesPerRow: 384, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return false }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 64))
        return isBlank(width: 96, height: 64, stride: 384, bytes: data)
    }
}

extension OverviewPreviewFrame {
    var isBlankSwipeFrame: Bool {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return false }
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let rect = contentsRect.applying(CGAffineTransform(scaleX: pixelSize.width, y: pixelSize.height))
        let width = Int(rect.width), height = Int(rect.height)
        guard width >= 160, height >= 120 else { return false }
        return SwipeFrameQuality.isBlank(width: width, height: height, stride: stride,
            bytes: base.advanced(by: Int(rect.minY) * stride + Int(rect.minX) * 4))
    }
}
