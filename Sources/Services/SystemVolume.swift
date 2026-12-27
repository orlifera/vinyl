import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// The Mac's output volume (default output device), for the deck's volume fader. Updated by
/// CoreAudio change notifications, including when the output device changes; no polling.
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()

    /// 0…1, 0 when muted; nil when the device has no volume control (e.g. some HDMI outputs).
    @Published private(set) var level: Double?

    private var device = AudioObjectID(kAudioObjectUnknown)
    private let queue = DispatchQueue.main
    private var started = false

    private static var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    private lazy var deviceChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.attach() }
    private lazy var volumeChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.read() }

    func start() {
        guard !started else { return }
        started = true
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress,
                                            queue, deviceChanged)
        attach()
    }

    /// Follow the current default output device.
    private func attach() {
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &Self.volumeAddress, queue, volumeChanged)
            AudioObjectRemovePropertyListenerBlock(device, &Self.muteAddress, queue, volumeChanged)
        }
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, 0, nil, &size, &id)
        device = id
        if id != kAudioObjectUnknown {
            AudioObjectAddPropertyListenerBlock(id, &Self.volumeAddress, queue, volumeChanged)
            AudioObjectAddPropertyListenerBlock(id, &Self.muteAddress, queue, volumeChanged)
        }
        read()
    }

    private func read() {
        guard device != kAudioObjectUnknown, AudioObjectHasProperty(device, &Self.volumeAddress) else {
            if level != nil { level = nil }
            return
        }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &Self.volumeAddress, 0, nil, &size, &v) == noErr else {
            if level != nil { level = nil }
            return
        }
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(device, &Self.muteAddress) {
            AudioObjectGetPropertyData(device, &Self.muteAddress, 0, nil, &size, &muted)
        }
        let new = muted != 0 ? 0 : Double(min(1, max(0, v)))
        if level != new { level = new }
    }
}
