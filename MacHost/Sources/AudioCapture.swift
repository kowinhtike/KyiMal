import CoreAudioTypes
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

/// Captures SYSTEM audio only, on its own ScreenCaptureKit stream.
///
/// This deliberately does not touch the video capture: turning audio off
/// tears the whole SCStream down, so no audio buffers are produced or
/// converted at all. That is the whole point of the separate stream — the
/// CGDisplayStream video fallback and codec restarts cannot silently leave an
/// audio tap running.
final class AudioCapture {
    /// Interleaved 16-bit little-endian PCM, 48 kHz, stereo.
    /// timestamp is nanoseconds on the same CMTime clock as video frames.
    var onPCM: ((Data, UInt64) -> Void)?

    private var stream: SCStream?
    private var output: AudioStreamOutput?
    private let outputMuter = SystemOutputMuter.shared

    var isRunning: Bool { stream != nil }

    func start(displayID: CGDirectDisplayID?) async throws {
        guard stream == nil else { return }

        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )
        // System audio is global; any shareable display is a valid filter.
        // Prefer the one the video stream is using when it is available.
        guard let display = content.displays.first(where: { $0.displayID == displayID })
                ?? content.displays.first else {
            throw NSError(
                domain: "KyiMal.AudioCapture",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No shareable display is available for audio capture."]
            )
        }

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        // A minimal video config keeps SCStream happy even though only the
        // audio output is consumed. The 2x2 screen buffers are discarded.
        config.width = 2
        config.height = 2
        config.queueDepth = 1

        let sink = AudioStreamOutput()
        sink.onAudio = { [weak self] pcm, timestamp in
            self?.onPCM?(pcm, timestamp)
        }

        let newStream = SCStream(
            filter: SCContentFilter(display: display, excludingWindows: []),
            configuration: config,
            delegate: nil
        )
        let queue = DispatchQueue(label: "kyimal.audio", qos: .userInteractive)
        try newStream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: queue)
        try newStream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: queue)

        do {
            try await newStream.startCapture()
            stream = newStream
            output = sink
            debugLog("Audio capture started (48kHz stereo PCM, display \(display.displayID))")
        } catch {
            sink.onAudio = nil
            throw error
        }
    }

    /// Mute the Mac speakers only while an audio-capable tablet is actually
    /// listening. The toggle alone starts capture; it must not silence the Mac
    /// when no tablet is connected.
    func setOutputMuted(_ muted: Bool) {
        if muted {
            outputMuter.mute()
        } else {
            outputMuter.restore()
        }
    }

    func stop() {
        outputMuter.restore()
        let oldStream = stream
        stream = nil
        output?.onAudio = nil
        output = nil
        guard let oldStream else { return }
        Task { try? await oldStream.stopCapture() }
        debugLog("Audio capture stopped")
    }

    deinit {
        stop()
    }
}

// MARK: - SCStream output

private final class AudioStreamOutput: NSObject, SCStreamOutput {
    var onAudio: ((Data, UInt64) -> Void)?
    private var didLogFirstAudioBuffer = false
    private var lastAmplitudeLog = Date.distantPast

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .audio else { return }
        if !didLogFirstAudioBuffer {
            didLogFirstAudioBuffer = true
            debugLog("First ScreenCaptureKit audio buffer received")
        }
        guard let onAudio else { return }
        guard let pcm = FloatingPCMConverter.interleavedInt16(sampleBuffer) else {
            if Date().timeIntervalSince(lastAmplitudeLog) > 5 {
                lastAmplitudeLog = Date()
                debugLog("Audio PCM conversion returned no samples")
            }
            return
        }

        // Low-frequency diagnostic: distinguishes "captured silence" from a
        // playback/routing problem without flooding the log.
        if Date().timeIntervalSince(lastAmplitudeLog) > 5 {
            lastAmplitudeLog = Date()
            let peak = pcm.withUnsafeBytes { raw -> Int32 in
                raw.bindMemory(to: Int16.self).reduce(0) { max($0, Int32(abs(Int32($1)))) }
            }
            debugLog("Audio PCM block \(pcm.count) bytes, peak amplitude \(peak)")
        }

        let pts = CMTimeConvertScale(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            timescale: 1_000_000_000,
            method: .default
        )
        let timestamp = UInt64(max(0, pts.value))
        onAudio(pcm, timestamp)
    }
}

// MARK: - PCM conversion

private enum FloatingPCMConverter {
    /// ScreenCaptureKit hands out an AudioBufferList whose format is normally
    /// 32-bit float, non-interleaved. Convert to interleaved Int16, which
    /// Android's AudioTrack can play without a decoder.
    static func interleavedInt16(_ sampleBuffer: CMSampleBuffer) -> Data? {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format) else {
            return nil
        }

        let channels = Int(asbd.pointee.mChannelsPerFrame)
        guard channels > 0 else { return nil }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return nil }

        let isFloat = asbd.pointee.mFormatFlags & UInt32(kAudioFormatFlagIsFloat) != 0
        let bytesPerSample = Int(asbd.pointee.mBitsPerChannel / 8)

        var needed = 0
        var status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &needed,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard status == noErr, needed > 0 else { return nil }

        let storage = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
        defer { storage.deallocate() }
        let abl = storage.assumingMemoryBound(to: AudioBufferList.self)

        var blockBuffer: CMBlockBuffer?
        status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: abl,
            bufferListSize: needed,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        return withExtendedLifetime(blockBuffer) {
            var pcm = Data(capacity: frames * channels * 2)

            withUnsafePointer(to: &abl.pointee.mBuffers) { firstBuffer in
                let buffers = UnsafeBufferPointer(start: firstBuffer, count: channels)

                for frame in 0..<frames {
                    for channel in 0..<channels {
                        let buffer = buffers[channel]
                        guard let data = buffer.mData else { continue }

                        if isFloat, bytesPerSample == 4 {
                            let sample = data.assumingMemoryBound(to: Float32.self)[frame]
                            let clamped = max(-1, min(1, sample))
                            var value = Int16(clamped * 32_767)
                            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
                        } else if bytesPerSample == 2 {
                            var value = data.assumingMemoryBound(to: Int16.self)[frame]
                            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
                        } else if bytesPerSample == 4 {
                            let sample = data.assumingMemoryBound(to: Int32.self)[frame]
                            var value = Int16(max(-32_768, min(32_767, sample >> 16)))
                            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
                        }
                    }
                }
            }
            return pcm.isEmpty ? nil : pcm
        }
    }
}
