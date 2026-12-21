import XCTest
@testable import ZeroTypeCore

final class WAVEncoderTests: XCTestCase {
    func testEncodePCM16MonoProducesValid44ByteRIFFHeader() {
        let samples: [Int16] = [0, 1000, -1000, 32767, -32768]
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16_000)

        XCTAssertEqual(wav.count, 44 + samples.count * 2)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: wav[12..<16], as: UTF8.self), "fmt ")
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")

        func readUInt16LE(_ offset: Int) -> UInt16 {
            UInt16(wav[offset]) | (UInt16(wav[offset + 1]) << 8)
        }
        func readUInt32LE(_ offset: Int) -> UInt32 {
            UInt32(wav[offset])
                | (UInt32(wav[offset + 1]) << 8)
                | (UInt32(wav[offset + 2]) << 16)
                | (UInt32(wav[offset + 3]) << 24)
        }

        XCTAssertEqual(readUInt32LE(4), UInt32(36 + samples.count * 2))
        XCTAssertEqual(readUInt32LE(16), 16) // PCM fmt chunk size
        XCTAssertEqual(readUInt16LE(20), 1)  // AudioFormat PCM
        XCTAssertEqual(readUInt16LE(22), 1)  // Mono
        XCTAssertEqual(readUInt32LE(24), 16_000) // Sample rate
        XCTAssertEqual(readUInt32LE(28), 32_000) // Byte rate
        XCTAssertEqual(readUInt16LE(32), 2)  // Block align
        XCTAssertEqual(readUInt16LE(34), 16) // Bits per sample
        XCTAssertEqual(readUInt32LE(40), UInt32(samples.count * 2)) // Data size

        // Verify sample 3 (32767 = 0x7FFF) and sample 4 (-32768 = 0x8000)
        XCTAssertEqual(readUInt16LE(44 + 6), 0x7FFF)
        XCTAssertEqual(readUInt16LE(44 + 8), 0x8000)
    }

    func testComputePeakAndRMSDB() {
        let emptyStats = WAVEncoder.computePeakAndRMSDB(samples: [])
        XCTAssertEqual(emptyStats.peakDB, -160)
        XCTAssertEqual(emptyStats.rmsDB, -160)

        let silenceStats = WAVEncoder.computePeakAndRMSDB(samples: Array(repeating: 0, count: 160))
        XCTAssertEqual(silenceStats.peakDB, -160)
        XCTAssertEqual(silenceStats.rmsDB, -160)

        let sampleCount = 1600
        let sine: [Int16] = (0..<sampleCount).map { i in
            let angle = 2.0 * Double.pi * 440.0 * Double(i) / 16_000.0
            return Int16(max(-32768, min(32767, Int((sin(angle) * 32767.0).rounded()))))
        }
        let sineStats = WAVEncoder.computePeakAndRMSDB(samples: sine)
        XCTAssertGreaterThan(sineStats.peakDB, -0.5)
        XCTAssertLessThanOrEqual(sineStats.peakDB, 0.0)
        XCTAssertEqual(sineStats.rmsDB, -3.01, accuracy: 0.25)
    }

    func testSelectedInputDeviceUIDBackwardCompatibleDecoding() throws {
        let legacyJSON = #"{"provider":"openai"}"#
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.selectedInputDeviceUID)

        let withMicJSON = #"{"provider":"openai","selectedInputDeviceUID":"BuiltInMicrophoneDevice"}"#
        let withMic = try JSONDecoder().decode(AppSettings.self, from: Data(withMicJSON.utf8))
        XCTAssertEqual(withMic.selectedInputDeviceUID, "BuiltInMicrophoneDevice")
    }
}
