import Foundation

public enum WAVEncoder {
    public static func encodePCM16Mono(samples: [Int16], sampleRate: Int = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let riffChunkSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ string: String) {
            data.append(contentsOf: string.utf8)
        }

        func appendUInt32LE(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        func appendUInt16LE(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        // RIFF header (12 bytes)
        appendASCII("RIFF")
        appendUInt32LE(riffChunkSize)
        appendASCII("WAVE")

        // fmt subchunk (24 bytes)
        appendASCII("fmt ")
        appendUInt32LE(16) // PCM subchunk size
        appendUInt16LE(1)  // AudioFormat = PCM
        appendUInt16LE(numChannels)
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(byteRate)
        appendUInt16LE(blockAlign)
        appendUInt16LE(bitsPerSample)

        // data subchunk header (8 bytes) + samples
        appendASCII("data")
        appendUInt32LE(dataSize)

        samples.withUnsafeBufferPointer { buffer in
            for sample in buffer {
                var le = sample.littleEndian
                withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
            }
        }

        return data
    }

    public static func computePeakAndRMSDB(samples: [Int16]) -> (peakDB: Float, rmsDB: Float) {
        guard !samples.isEmpty else {
            return (-160, -160)
        }

        var peak: Float = 0
        var sumSquares: Double = 0

        for sample in samples {
            let normalized = Float(sample) / 32768.0
            let absValue = abs(normalized)
            if absValue > peak {
                peak = absValue
            }
            let d = Double(normalized)
            sumSquares += d * d
        }

        let rms = Float(sqrt(sumSquares / Double(samples.count)))
        let peakDB: Float = peak > 0 ? 20.0 * log10(peak) : -160
        let rmsDB: Float = rms > 0 ? 20.0 * log10(rms) : -160
        return (peakDB, rmsDB)
    }
}
