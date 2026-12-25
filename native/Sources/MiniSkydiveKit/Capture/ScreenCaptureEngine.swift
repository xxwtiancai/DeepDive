// MiniSkydive 5af5911, Apache-2.0. See third_party/MiniSkydive/LICENSE.
// Modified for DeepDive: scoped native integration.
import AppKit
import CoreGraphics
import CoreImage
import CoreMedia
import FreefallKit
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

public struct CapturedFrameMeta: Equatable, Sendable {
    public let sequence: UInt32
    public let displayId: Int
    public let width: Int
    public let height: Int
    public let changedRect: [Int] // [x, y, w, h] in frame pixels
    public let changeRatio: Double // true fraction (0.0...1.0) of changed screen tiles
}

/// Fast grid-based visual change estimator on downsampled grayscale tiles.
public final class FrameDiffEstimator {
    private let gridW = 64
    private let gridH = 36
    private var previousLuma: [UInt8]?

    public init() {}

    public func reset() {
        previousLuma = nil
    }

    /// Estimate changed bounding box `[x, y, w, h]` AND true changed tile fraction `0.0...1.0`.
    public func changedMetrics(for cgImage: CGImage, frameWidth: Int, frameHeight: Int) -> (rect: [Int], ratio: Double) {
        guard frameWidth > 0, frameHeight > 0 else { return ([0, 0, 0, 0], 0.0) }
        let sample = Self.downsampleGrayscale(cgImage, width: gridW, height: gridH)
        defer { previousLuma = sample }
        guard let prev = previousLuma, prev.count == sample.count else {
            return ([0, 0, frameWidth, frameHeight], 1.0)
        }
        return Self.computeChangedMetrics(
            previous: prev,
            current: sample,
            gridWidth: gridW,
            gridHeight: gridH,
            frameWidth: frameWidth,
            frameHeight: frameHeight
        )
    }

    public static func computeChangedRect(
        previous: [UInt8],
        current: [UInt8],
        gridWidth: Int,
        gridHeight: Int,
        frameWidth: Int,
        frameHeight: Int,
        pixelThreshold: Int = 14
    ) -> [Int] {
        computeChangedMetrics(
            previous: previous,
            current: current,
            gridWidth: gridWidth,
            gridHeight: gridHeight,
            frameWidth: frameWidth,
            frameHeight: frameHeight,
            pixelThreshold: pixelThreshold,
            skipMenuBarRow: false
        ).rect
    }

    public static func computeChangedMetrics(
        previous: [UInt8],
        current: [UInt8],
        gridWidth: Int,
        gridHeight: Int,
        frameWidth: Int,
        frameHeight: Int,
        pixelThreshold: Int = 15,
        skipMenuBarRow: Bool = false
    ) -> (rect: [Int], ratio: Double) {
        guard previous.count == current.count, previous.count == gridWidth * gridHeight else {
            return ([0, 0, frameWidth, frameHeight], 1.0)
        }
        var minX = gridWidth
        var minY = gridHeight
        var maxX = -1
        var maxY = -1
        var changedCount = 0
        // Skip row 0 (macOS menu-bar clock / ClashX speed meter) and bottom-center Floating Bar zone
        // when skipMenuBarRow is enabled so status/HUD updates never trigger false screen-watch diffs.
        let startY = (skipMenuBarRow && gridHeight > 4) ? 1 : 0
        let barYCut = Int(Double(gridHeight) * 0.76)
        let barXLo = Int(Double(gridWidth) * 0.22)
        let barXHi = Int(Double(gridWidth) * 0.78)

        for y in startY..<gridHeight {
            let row = y * gridWidth
            for x in 0..<gridWidth {
                if skipMenuBarRow && y >= barYCut && x >= barXLo && x < barXHi {
                    continue
                }
                let diff = abs(Int(current[row + x]) - Int(previous[row + x]))
                if diff >= pixelThreshold {
                    changedCount += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        if changedCount == 0 || maxX < minX || maxY < minY {
            return ([0, 0, 0, 0], 0.0)
        }

        let totalCells = max(1, (gridHeight - startY) * gridWidth)
        let ratio = min(1.0, Double(changedCount) / Double(totalCells))

        let scaleX = Double(frameWidth) / Double(gridWidth)
        let scaleY = Double(frameHeight) / Double(gridHeight)
        let rx = max(0, Int(floor(Double(minX) * scaleX)))
        let ry = max(0, Int(floor(Double(minY) * scaleY)))
        let rw = min(frameWidth - rx, max(1, Int(ceil(Double(maxX - minX + 1) * scaleX))))
        let rh = min(frameHeight - ry, max(1, Int(ceil(Double(maxY - minY + 1) * scaleY))))
        return ([rx, ry, rw, rh], ratio)
    }

    private static func downsampleGrayscale(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        bytes.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(
                data: buf.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.interpolationQuality = .low
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return bytes
    }
}

/// Clean-room ScreenCaptureKit live screen stream producing JPEG frames and change metadata.
public final class ScreenCaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate {
    public var onFrame: ((Data, CapturedFrameMeta) -> Void)?
    public var onError: ((String) -> Void)?

    public private(set) var latestFrameSize: CGSize = .zero
    public private(set) var activeDisplayId: CGDirectDisplayID = CGMainDisplayID()
    public private(set) var isCapturing: Bool = false
    public private(set) var permissionDenied: Bool = false

    private let sampleQueue = DispatchQueue(label: "ai.miniskydive.capture", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var denseGate = FrameGate()
    private let diffEstimator = FrameDiffEstimator()

    private var stream: SCStream?
    private var currentFilter: SCContentFilter?
    private var currentConfiguration: SCStreamConfiguration?
    private var sequenceLock = NSLock()
    private var sequence: UInt32 = 0
    private var hasEmittedFirstFrame: Bool = false
    private var jpegQuality: CGFloat = 0.74
    private var lastEmitTime: CFAbsoluteTime = 0
    private let minIntervalSeconds: CFAbsoluteTime = 0.22 // up to ~4.5 FPS during motion

    public override init() {
        super.init()
    }

    /// DeepDive: bind the stream to the user's approved PID and CGWindowID only.
    public func start(windowID: CGWindowID, pid: pid_t) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly:true)
        guard let window = content.windows.first(where: {
            $0.windowID == windowID && $0.owningApplication?.processID == pid && $0.isOnScreen
        }) else { throw NSError(domain:"DeepDive.Window",code:1) }
        let filter = SCContentFilter(desktopIndependentWindow:window)
        let cfg = SCStreamConfiguration()
        cfg.scalesToFit = true
        let scale = min(max(1,CGFloat(filter.pointPixelScale)),1440/max(window.frame.width,window.frame.height))
        cfg.width = Int(window.frame.width*scale)
        cfg.height = Int(window.frame.height*scale)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        cfg.queueDepth = 3
        cfg.minimumFrameInterval = CMTime(value:1,timescale:8)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        let source = SCStream(filter:filter,configuration:cfg,delegate:self)
        try source.addStreamOutput(self,type:.screen,sampleHandlerQueue:sampleQueue)
        try await source.startCapture()
        stream = source
        isCapturing = true
    }

    public func stop() async {
        isCapturing = false
        guard let existing = stream else { return }
        stream = nil
        currentFilter = nil
        currentConfiguration = nil
        try? await existing.stopCapture()
    }

    private func nextSequence() -> UInt32 {
        sequenceLock.lock()
        defer { sequenceLock.unlock() }
        sequence &+= 1
        return sequence
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        if (now - lastEmitTime) < minIntervalSeconds { return }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Freefall's dense grid catches small controls missed by the tile ratio.
        // Skip rendering and JPEG encoding for an identical BGRA buffer.
        var region: [Int]?
        if CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
           CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess {
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
            if let bytes = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
                let grid = FrameGate.grid(bytes: bytes, width: width, height: height, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer))
                region = denseGate.feed(grid, width: width, height: height)
                if region == nil && hasEmittedFirstFrame && now - lastEmitTime < 2.0 { return }
            }
        }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let rect = ciImage.extent
        guard rect.width > 0, rect.height > 0,
              let cgImage = ciContext.createCGImage(ciImage, from: rect) else {
            return
        }

        let w = cgImage.width
        let h = cgImage.height
        let metrics = diffEstimator.changedMetrics(for: cgImage, frameWidth: w, frameHeight: h)

        // Always emit the first frame; afterwards emit on genuine visual change (>=0.4% tiles) or 2.0s heartbeat
        let isFirst = !hasEmittedFirstFrame
        let hasChange = region != nil || metrics.ratio >= 0.004
        if !isFirst && !hasChange && (now - lastEmitTime) < 2.0 {
            return
        }

        guard let jpegData = Self.encodeJPEG(cgImage, quality: jpegQuality) else { return }
        lastEmitTime = now
        hasEmittedFirstFrame = true
        let seq = nextSequence()
        latestFrameSize = CGSize(width: w, height: h)

        let meta = CapturedFrameMeta(
            sequence: seq,
            displayId: Int(activeDisplayId),
            width: w,
            height: h,
            changedRect: hasChange ? (region ?? metrics.rect) : [0, 0, 0, 0],
            changeRatio: hasChange ? metrics.ratio : 0.0
        )
        onFrame?(jpegData, meta)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?("Screen capture stopped: \(error.localizedDescription)")
    }

    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let opts = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(dest, image, opts)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
