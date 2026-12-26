import AVFoundation

/// Decodes raw Opus packets to float PCM using the system AudioToolbox codec.
final class OpusDecoder {
    let outputFormat: AVAudioFormat
    private let inputFormat: AVAudioFormat
    private let converter: AVAudioConverter
    /// The packet being decoded and its audio. A song is some 50 packets a second, so these are
    /// made once and used for every packet.
    private var compressed: AVAudioCompressedBuffer
    /// An Opus packet holds at most 120 ms of audio.
    private let output: AVAudioPCMBuffer

    init?(channels: Int) {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 960,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(max(1, min(channels, 2))),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard
            let input = AVAudioFormat(streamDescription: &description),
            let output = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
            let converter = AVAudioConverter(from: input, to: output),
            let decoded = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 5_760)
        else { return nil }
        inputFormat = input
        outputFormat = output
        self.converter = converter
        self.output = decoded
        compressed = AVAudioCompressedBuffer(format: input, packetCapacity: 1, maximumPacketSize: 2_048)
    }

    func reset() {
        converter.reset()
    }

    /// Drains the frames the codec is still holding once the last packet has been decoded.
    func finish() -> AVAudioPCMBuffer? {
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 5_760) else { return nil }
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }

    /// Decodes one packet. The buffer returned is the decoder's own and holds this packet's audio
    /// only until the next call: copy what is to be kept.
    func decode(_ packet: Data) -> AVAudioPCMBuffer? {
        guard !packet.isEmpty else { return nil }
        if packet.count > compressed.maximumPacketSize {
            compressed = AVAudioCompressedBuffer(format: inputFormat, packetCapacity: 1, maximumPacketSize: packet.count * 2)
        }
        let compressed = self.compressed
        packet.withUnsafeBytes { raw in
            compressed.data.copyMemory(from: raw.baseAddress!, byteCount: packet.count)
        }
        compressed.byteLength = UInt32(packet.count)
        compressed.packetCount = 1
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(packet.count)
        )

        output.frameLength = 0
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return compressed
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }
}
