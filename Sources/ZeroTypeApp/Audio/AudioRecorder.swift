import AVFoundation
import CoreAudio
import Foundation
import os
import ZeroTypeCore

struct RecordedAudio {
    let wavData: Data
    let duration: TimeInterval
    let peakPowerDB: Float
    let rmsDB: Float
    let sampleCount: Int
    let deviceName: String
}

private final class PCMBufferAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var lastMeterDispatchTime: CFAbsoluteTime = 0

    func reserve(sampleRate: Int, seconds: Int) {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        samples.reserveCapacity(sampleRate * seconds)
        lastMeterDispatchTime = 0
        lock.unlock()
    }

    func append(pointer: UnsafePointer<Int16>, count: Int) {
        guard count > 0 else { return }
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: pointer, count: count))
        lock.unlock()
    }

    func shouldDispatchMeter(minInterval: CFTimeInterval = 0.05) -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if now - lastMeterDispatchTime >= minInterval {
            lastMeterDispatchTime = now
            return true
        }
        return false
    }

    func takeAll() -> [Int16] {
        lock.lock()
        defer { lock.unlock() }
        let captured = samples
        samples.removeAll(keepingCapacity: false)
        return captured
    }

    func clear() {
        lock.lock()
        samples.removeAll(keepingCapacity: false)
        lastMeterDispatchTime = 0
        lock.unlock()
    }
}

private final class SingleBufferProvider: @unchecked Sendable {
    private var provided = false
    private let buffer: AVAudioPCMBuffer

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func nextBuffer(outStatus: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if provided {
            outStatus.pointee = .noDataNow
            return nil
        }
        provided = true
        outStatus.pointee = .haveData
        return buffer
    }
}

private final class TapConverterContext: @unchecked Sendable {
    let converter: AVAudioConverter
    let targetFormat: AVAudioFormat
    let sampleRateRatio: Double

    init(converter: AVAudioConverter, targetFormat: AVAudioFormat, sampleRateRatio: Double) {
        self.converter = converter
        self.targetFormat = targetFormat
        self.sampleRateRatio = sampleRateRatio
    }
}

@MainActor
final class AudioRecorder {
    private static let targetSampleRate = 16_000.0
    private static let logger = Logger(subsystem: "com.zerotype.app", category: "AudioRecorder")

    private var engine: AVAudioEngine?
    private let accumulator = PCMBufferAccumulator()
    private var startedAt: Date?
    private var activeDeviceName: String = "시스템 기본값"
    private var isMonitoringOnly = false

    var onLevelUpdate: ((Float, TimeInterval) -> Void)?
    private var onMonitorLevel: ((Float) -> Void)?

    var isRecording: Bool {
        engine != nil && !isMonitoringOnly
    }

    var isMonitoring: Bool {
        engine != nil && isMonitoringOnly
    }

    func startRecording(targetDevice: AudioInputDevice?) throws {
        stopEngine()
        isMonitoringOnly = false
        onMonitorLevel = nil
        accumulator.reserve(sampleRate: Int(Self.targetSampleRate), seconds: 30)

        let startedDeviceName = try startEngine(
            targetDevice: targetDevice,
            captureSamples: true,
            levelHandler: { [weak self] level, elapsed in
                self?.onLevelUpdate?(level, elapsed)
            }
        )
        activeDeviceName = startedDeviceName
    }

    func stopRecording() -> RecordedAudio? {
        guard isRecording else { return nil }

        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let deviceName = activeDeviceName
        stopEngine()

        let samples = accumulator.takeAll()
        let stats = WAVEncoder.computePeakAndRMSDB(samples: samples)
        let wavData = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: Int(Self.targetSampleRate))

        Self.logger.info(
            "Captured audio device=\(deviceName, privacy: .public) duration=\(duration, format: .fixed(precision: 2))s samples=\(samples.count) peakDB=\(stats.peakDB, format: .fixed(precision: 1)) rmsDB=\(stats.rmsDB, format: .fixed(precision: 1)) wavBytes=\(wavData.count)"
        )

        return RecordedAudio(
            wavData: wavData,
            duration: duration,
            peakPowerDB: stats.peakDB,
            rmsDB: stats.rmsDB,
            sampleCount: samples.count,
            deviceName: deviceName
        )
    }

    func cancelRecording() {
        guard isRecording else { return }
        stopEngine()
        accumulator.clear()
    }

    func startMicMonitor(
        targetDevice: AudioInputDevice?,
        onLevel: @escaping (Float) -> Void
    ) throws {
        stopEngine()
        isMonitoringOnly = true
        onMonitorLevel = onLevel
        accumulator.clear()

        let startedDeviceName = try startEngine(
            targetDevice: targetDevice,
            captureSamples: false,
            levelHandler: { [weak self] level, _ in
                self?.onMonitorLevel?(level)
            }
        )
        activeDeviceName = startedDeviceName
    }

    func stopMicMonitor() {
        guard isMonitoring else { return }
        stopEngine()
        onMonitorLevel = nil
        isMonitoringOnly = false
    }

    private func startEngine(
        targetDevice: AudioInputDevice?,
        captureSamples: Bool,
        levelHandler: @escaping @MainActor @Sendable (Float, TimeInterval) -> Void
    ) throws -> String {
        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode

        var resolvedName = targetDevice?.name ?? "시스템 기본값"

        // Configure requested CoreAudio device BEFORE reading inputNode format or starting engine
        if let targetDevice,
           let audioUnit = inputNode.audioUnit {
            var deviceID = targetDevice.deviceID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                Self.logger.error("Failed to set input device \(targetDevice.name, privacy: .public) status=\(status). Falling back to system default.")
                resolvedName = "시스템 기본값"
            }
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "com.zerotype.audio",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "선택한 마이크(\(resolvedName))의 오디오 포맷을 초기화할 수 없습니다."]
            )
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw NSError(
                domain: "com.zerotype.audio",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "오디오 변환기를 초기화할 수 없습니다."]
            )
        }

        let startDate = Date()
        startedAt = startDate
        let accumulatorRef = accumulator

        let converterContext = TapConverterContext(
            converter: converter,
            targetFormat: targetFormat,
            sampleRateRatio: Self.targetSampleRate / inputFormat.sampleRate
        )
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            guard buffer.frameLength > 0 else { return }

            let rawLevel = Self.computeNormalizedLevel(from: buffer)

            if captureSamples {
                let estimatedFrames = AVAudioFrameCount(max(1, Int(ceil(Double(buffer.frameLength) * converterContext.sampleRateRatio)) + 16))
                if let converted = AVAudioPCMBuffer(pcmFormat: converterContext.targetFormat, frameCapacity: estimatedFrames) {
                    let provider = SingleBufferProvider(buffer: buffer)
                    var convertError: NSError?
                    let status = converterContext.converter.convert(to: converted, error: &convertError) { _, outStatus in
                        provider.nextBuffer(outStatus: outStatus)
                    }
                    if status != .error, convertError == nil,
                       let int16Data = converted.int16ChannelData?[0],
                       converted.frameLength > 0 {
                        accumulatorRef.append(pointer: int16Data, count: Int(converted.frameLength))
                    }
                }
            }

            if accumulatorRef.shouldDispatchMeter() {
                let elapsed = Date().timeIntervalSince(startDate)
                Task { @MainActor in
                    levelHandler(rawLevel, elapsed)
                }
            }
        }

        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw NSError(
                domain: "com.zerotype.audio",
                code: -4,
                userInfo: [NSLocalizedDescriptionKey: "마이크(\(resolvedName)) 녹음을 시작할 수 없습니다: \(error.localizedDescription)"]
            )
        }

        Self.logger.info(
            "Started AVAudioEngine device=\(resolvedName, privacy: .public) sampleRate=\(inputFormat.sampleRate) channels=\(inputFormat.channelCount) monitorOnly=\(!captureSamples)"
        )

        engine = newEngine
        return resolvedName
    }

    private func stopEngine() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        startedAt = nil
    }

    private static func computeNormalizedLevel(from buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }

        var sumSquares: Float = 0
        if let floatData = buffer.floatChannelData?[0] {
            for index in 0..<frameCount {
                let sample = floatData[index]
                sumSquares += sample * sample
            }
        } else if let int16Data = buffer.int16ChannelData?[0] {
            for index in 0..<frameCount {
                let sample = Float(int16Data[index]) / 32768.0
                sumSquares += sample * sample
            }
        } else {
            return 0
        }

        let rms = sqrt(sumSquares / Float(frameCount))
        let db: Float = rms > 0 ? 20.0 * log10(rms) : -160
        let minDB: Float = -55.0
        let maxDB: Float = -4.0
        if db <= minDB { return 0 }
        if db >= maxDB { return 1 }
        return (db - minDB) / (maxDB - minDB)
    }
}
