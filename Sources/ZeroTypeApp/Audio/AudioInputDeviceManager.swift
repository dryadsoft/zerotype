import CoreAudio
import Foundation

struct AudioInputDevice: Identifiable, Equatable, Sendable {
    let id: String // CoreAudio device UID
    let deviceID: AudioDeviceID
    let name: String
    let transportType: UInt32
    let isBuiltIn: Bool
    let isBluetooth: Bool
    let isSystemDefault: Bool

    var displayLabel: String {
        if isBuiltIn {
            return "\(name) (내장)"
        }
        if isBluetooth {
            return "\(name) (블루투스)"
        }
        return name
    }
}

@MainActor
final class AudioInputDeviceManager: ObservableObject {
    @Published private(set) var devices: [AudioInputDevice] = []

    init() {
        _ = refreshDevices()
    }

    @discardableResult
    func refreshDevices() -> [AudioInputDevice] {
        let defaultID = Self.systemDefaultInputDeviceID()
        let allIDs = Self.allAudioDeviceIDs()

        var discovered: [AudioInputDevice] = []
        for id in allIDs {
            guard Self.hasInputStreams(deviceID: id),
                  let uid = Self.deviceStringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID),
                  !uid.isEmpty else {
                continue
            }

            let name = Self.deviceStringProperty(deviceID: id, selector: kAudioObjectPropertyName) ?? "Unknown Mic"
            let transport = Self.deviceUInt32Property(deviceID: id, selector: kAudioDevicePropertyTransportType) ?? 0
            let isBuiltIn = transport == kAudioDeviceTransportTypeBuiltIn
            let isBluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE

            discovered.append(
                AudioInputDevice(
                    id: uid,
                    deviceID: id,
                    name: name,
                    transportType: transport,
                    isBuiltIn: isBuiltIn,
                    isBluetooth: isBluetooth,
                    isSystemDefault: id == defaultID
                )
            )
        }

        // Sort: Built-in first, then system default, then alphabetical
        discovered.sort { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
            if lhs.isSystemDefault != rhs.isSystemDefault { return lhs.isSystemDefault }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        if devices != discovered {
            devices = discovered
        }
        return discovered
    }

    var systemDefaultDevice: AudioInputDevice? {
        devices.first(where: \.isSystemDefault)
    }

    /// Pure read from cached devices — safe to call from SwiftUI `body`.
    func currentInputDevice(preferredUID: String?) -> AudioInputDevice? {
        if let preferredUID, !preferredUID.isEmpty,
           let matched = devices.first(where: { $0.id == preferredUID }) {
            return matched
        }
        return devices.first(where: \.isSystemDefault) ?? devices.first
    }

    /// Refreshes CoreAudio devices before resolving — call only from imperative actions, never from SwiftUI `body`.
    func resolveInputDevice(preferredUID: String?) -> AudioInputDevice? {
        let list = refreshDevices()
        if let preferredUID, !preferredUID.isEmpty,
           let matched = list.first(where: { $0.id == preferredUID }) {
            return matched
        }
        return list.first(where: \.isSystemDefault) ?? list.first
    }

    func activeInputDeviceName(preferredUID: String?) -> String {
        currentInputDevice(preferredUID: preferredUID)?.name ?? "시스템 기본값"
    }

    private static func systemDefaultInputDeviceID() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    private static func allAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ) == noErr, size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceIDs
        ) == noErr else {
            return []
        }
        return deviceIDs
    }

    private static func hasInputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        return status == noErr && size > 0
    }

    private static func deviceStringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func deviceUInt32Property(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }
}
