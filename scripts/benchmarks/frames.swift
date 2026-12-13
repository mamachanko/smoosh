import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

private final class FrameObserver: NSObject, SCStreamOutput, SCStreamDelegate {
    private var lastHash: UInt64?

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        writeLine("unavailable \(error)")
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
            let status = attachments.first?[.status] as? Int else { return }

        let received = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        if status == SCFrameStatus.idle.rawValue, lastHash != nil {
            writeLine("sample \(received)")
            return
        }
        guard status == SCFrameStatus.complete.rawValue, let pixels = sample.imageBuffer,
            CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(pixels) else { return }
        let bytes = address.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(pixels)
        let height = CVPixelBufferGetHeight(pixels)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
        // Sample only the terminal interior. Exclude the titlebar, edges,
        // scrollbar and cursor. Keep unchanged samples for coverage checks.
        var hash: UInt64 = 0
        for row in stride(from: height / 3, to: height * 2 / 3, by: 3) {
            for column in stride(from: width / 8, to: width * 3 / 4, by: 3) {
                hash = (hash &* 31) &+ UInt64(bytes[row * bytesPerRow + column * 4])
            }
        }
        let kind = hash == lastHash ? "sample" : "frame"
        lastHash = hash
        writeLine("\(kind) \(received)")
    }
}

private func writeLine(_ value: String) {
    FileHandle.standardOutput.write(Data((value + "\n").utf8))
}

@main
@MainActor
private enum Capture {
    static func main() async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        do {
            try await capture()
        } catch {
            writeLine("unavailable \(error)")
        }
    }

    static func capture() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let pid = Int32(args[1]), let identifier = UInt32(args[2]) else { exit(2) }
        guard CGPreflightScreenCaptureAccess() else {
            writeLine("unavailable screen capture permission")
            return
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == identifier && $0.owningApplication?.processID == pid }) else {
            writeLine("unavailable benchmark window")
            return
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = 480
        configuration.height = 300
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 240)
        let output = FrameObserver()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "smoosh-benchmark-frames"))
        try await stream.startCapture()
        writeLine("ready")
        try await Task.sleep(for: .seconds(6))
        try await stream.stopCapture()
    }
}
