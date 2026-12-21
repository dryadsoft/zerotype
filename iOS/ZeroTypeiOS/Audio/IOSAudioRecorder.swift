import AVFoundation
import Foundation

struct IOSRecordedAudio {
    let wavData: Data
    let duration: TimeInterval
    let peakPowerDB: Float
}

@MainActor
final class IOSAudioRecorder {
    private var recorder: AVAudioRecorder?
    private var tempFileURL: URL?
    private var meterTimer: Timer?
    private var startedAt: Date?
    private var peakPowerDB: Float = -160

    var onLevelUpdate: ((Float, TimeInterval) -> Void)?

    var isRecording: Bool {
        recorder?.isRecording ?? false
    }

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func startRecording() throws {
        cancelRecording()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
        } catch {
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker]
            )
        }
        try session.setActive(true, options: [])

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerotype-ios-\(UUID().uuidString).wav")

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
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            throw NSError(
                domain: "com.zerotype.ios.audio",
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

    func stopRecording() -> IOSRecordedAudio? {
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

        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])

        defer {
            try? FileManager.default.removeItem(at: fileURL)
        }

        guard let wavData = try? Data(contentsOf: fileURL), !wavData.isEmpty else {
            return nil
        }

        return IOSRecordedAudio(wavData: wavData, duration: duration, peakPowerDB: capturedPeak)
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

        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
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
