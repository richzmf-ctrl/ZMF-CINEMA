import Foundation

// MARK: - Captured Audio Chunk

/// A timestamped chunk produced by a live audio capture source.
///
/// `hostTime` is the host-clock time of the first input frame before
/// resampling. Capture APIs leave it nil only when the underlying audio API
/// did not provide a valid host timestamp. Consumers can use the shared host
/// clock to order independently captured streams without mixing their PCM.
public struct CapturedAudioChunk: Sendable, Equatable {
    /// Mono Float32 PCM at `sampleRate`.
    public let samples: [Float]
    /// Delivered sample rate after capture-side resampling.
    public let sampleRate: Int
    /// Mach host-clock time for the first captured input frame, when valid.
    public let hostTime: UInt64?

    /// Zero-based index of the first sample in the source stream.
    /// Live sources may leave this at zero when they do not track an offset.
    public let frameIndex: Int64

    /// True when this is the last chunk from a finite source.
    public let isFinal: Bool

    public init(
        samples: [Float],
        sampleRate: Int,
        hostTime: UInt64?,
        frameIndex: Int64 = 0,
        isFinal: Bool = false
    ) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.hostTime = hostTime
        self.frameIndex = frameIndex
        self.isFinal = isFinal
    }
}

