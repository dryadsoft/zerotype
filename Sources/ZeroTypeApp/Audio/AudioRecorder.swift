import AVFoundation
import Foundation

struct RecordedAudio {
    let wavData: Data
    let duration: TimeInterval
    let peakPowerDB: Float
}

@MainActor
final class AudioRecorder {
    private var recorder: AVAudioRecorder?
    private var tempFileURL: URL?
    private var meterTimer: Timer?
    private var startedAt: Date?
    private var peakPowerDB: Float = -160

    var onLevelUpdate: ((Float, TimeInterval) -> Void)?

    var isRecording: Bool {
        recorder?.isRecording ?? false
    }

    func startRecording() throws {
        cancelRecording()

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-\(UUID().uuidString).wav")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        let newRecorder = try AVAudioRecorder(url: fileURL, settings: settings)
        newRecorder.isMeteringEnabled = true
        guard newRecorder.prepareToRecord(), newRecorder.record() else {
            try? FileManager.default.removeItem(at: fileURL)
            throw NSError(
                domain: "com.zerotype.audio",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "마이크 녹음을 시작할 수 없습니다."]
            )
        }

        recorder = newRecorder
        tempFileURL = fileURL
        startedAt = Date()
        peakPowerDB = -160

        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleMeter()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    func stopRecording() -> RecordedAudio? {
        meterTimer?.invalidate()
        meterTimer = nil

        guard let activeRecorder = recorder, let fileURL = tempFileURL else {
            return nil
        }

        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? activeRecorder.currentTime
        activeRecorder.stop()

        let capturedPeak = peakPowerDB
        recorder = nil
        tempFileURL = nil
        startedAt = nil
        peakPowerDB = -160

        defer {
            try? FileManager.default.removeItem(at: fileURL)
        }

        guard let wavData = try? Data(contentsOf: fileURL), !wavData.isEmpty else {
            return nil
        }

        return RecordedAudio(wavData: wavData, duration: duration, peakPowerDB: capturedPeak)
    }

    func cancelRecording() {
        meterTimer?.invalidate()
        meterTimer = nil

        if let activeRecorder = recorder {
            activeRecorder.stop()
        }
        if let fileURL = tempFileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        recorder = nil
        tempFileURL = nil
        startedAt = nil
        peakPowerDB = -160
    }

    private func sampleMeter() {
        guard let activeRecorder = recorder, activeRecorder.isRecording else { return }
        activeRecorder.updateMeters()
        let power = activeRecorder.averagePower(forChannel: 0)
        if power > peakPowerDB {
            peakPowerDB = power
        }
        let normalized = Self.normalizePower(power)
        let elapsed = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        onLevelUpdate?(normalized, elapsed)
    }

    private static func normalizePower(_ decibels: Float) -> Float {
        let minDB: Float = -55.0
        let maxDB: Float = -4.0
        if decibels <= minDB { return 0.0 }
        if decibels >= maxDB { return 1.0 }
        return (decibels - minDB) / (maxDB - minDB)
    }
}
