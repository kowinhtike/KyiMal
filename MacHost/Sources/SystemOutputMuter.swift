import AudioToolbox
import CoreAudio
import Foundation

/// Mutes the Mac's default output while system audio is being shared with the
/// tablet, and restores the previous volume afterwards.
///
/// ScreenCaptureKit taps the system mix *before* the output fader, so muting
/// the speakers does not silence what is streamed (verified with a loud test
/// tone: captured peak stayed at 23999 while the Mac output was at 0). That
/// matters because tablet playback is slightly behind the picture — hearing
/// both at once is unusable.
///
/// All state lives on a lock because start/stop can arrive from a settings
/// callback, a server teardown, or process exit. A CoreAudio listener keeps
/// the mute on the *new* default device if the user plugs in headphones
/// mid-stream, and the saved volume always belongs to the device we muted.
final class SystemOutputMuter {
    static let shared = SystemOutputMuter()

    private static let listenerProc: AudioObjectPropertyListenerProc = { _, _, _, context in
        guard let context else { return noErr }
        let muter = Unmanaged<SystemOutputMuter>.fromOpaque(context).takeUnretainedValue()
        muter.listenerQueue.async { muter.handleDefaultOutputChanged() }
        return noErr
    }

    private let lock = NSLock()
    private let listenerQueue = DispatchQueue(label: "kyimal.audio.output", qos: .utility)

    /// Volume/device pair captured immediately before muting. Never overwritten
    /// by the device-change handler without first restoring the old device.
    private var savedVolume: Float32?
    private var savedDevice: AudioObjectID?
    private var isMuted = false
    private var isListening = false

    /// Read-only view for the Mac health snapshot.
    var isCurrentlyMuted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isMuted
    }

    private init() {
        atexit {
            SystemOutputMuter.shared.restore()
        }
    }

    /// Safe to call repeatedly. A failed read or write leaves the Mac output
    /// untouched, and a restore is only possible after a successful mute.
    func mute() {
        lock.lock()
        defer { lock.unlock() }

        guard !isMuted else { return }
        installDeviceListenerLocked()

        guard let device = currentDefaultOutputDeviceLocked() else {
            debugLog("Could not find the Mac default output — leaving its volume unchanged")
            return
        }
        guard let volume = volumeLocked(for: device) else {
            debugLog("Could not read Mac output volume — leaving it unchanged")
            return
        }
        guard setVolumeLocked(0, on: device) else {
            debugLog("Could not mute Mac output — leaving its volume unchanged")
            return
        }

        savedDevice = device
        savedVolume = volume
        isMuted = true
        debugLog("Mac output muted while tablet audio is streaming (was \(volume))")
    }

    /// Idempotent; restores the exact device that was muted, even if it is no
    /// longer the default output. Clears all state so a later capture starts
    /// from a fresh volume snapshot.
    func restore() {
        lock.lock()
        defer { lock.unlock() }

        guard isMuted else { return }
        removeDeviceListenerLocked()

        if let device = savedDevice, let volume = savedVolume {
            if setVolumeLocked(volume, on: device) {
                debugLog("Mac output restored to \(volume)")
            } else {
                debugLog("Could not restore Mac output volume — set it manually if needed")
            }
        }

        isMuted = false
        savedDevice = nil
        savedVolume = nil
    }

    /// CoreAudio fires this when the default output changes (for example,
    /// plugging in headphones). Hand off to a queue: a listener called while
    /// `mute()` holds the lock must not try to take the same lock inline.
    private func handleDefaultOutputChanged() {
        lock.lock()
        defer { lock.unlock() }

        guard isMuted, let oldDevice = savedDevice else { return }
        guard let newDevice = currentDefaultOutputDeviceLocked(), newDevice != oldDevice else { return }

        if let oldVolume = savedVolume {
            _ = setVolumeLocked(oldVolume, on: oldDevice)
        }
        guard let newVolume = volumeLocked(for: newDevice) else {
            debugLog("Mac output device changed — could not read the new device volume")
            return
        }
        guard setVolumeLocked(0, on: newDevice) else {
            debugLog("Mac output device changed — could not mute the new device")
            return
        }

        savedDevice = newDevice
        savedVolume = newVolume
        debugLog("Mac output device changed — muted new output (was \(newVolume))")
    }

    // MARK: - CoreAudio helpers (caller holds `lock`)

    private func currentDefaultOutputDeviceLocked() -> AudioObjectID? {
        var address = defaultOutputDeviceAddress()
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &device
        )
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private func volumeLocked(for device: AudioObjectID) -> Float32? {
        var address = mainVolumeAddress()
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func setVolumeLocked(_ volume: Float32, on device: AudioObjectID) -> Bool {
        var address = mainVolumeAddress()
        var value = volume
        let status = AudioObjectSetPropertyData(
            device, &address, 0, nil,
            UInt32(MemoryLayout<Float32>.size), &value
        )
        return status == noErr
    }

    private func defaultOutputDeviceAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func mainVolumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    // MARK: - Default-device listener

    private func installDeviceListenerLocked() {
        guard !isListening else { return }
        var address = defaultOutputDeviceAddress()
        let status = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            Self.listenerProc,
            Unmanaged.passUnretained(self).toOpaque()
        )
        if status == noErr {
            isListening = true
        } else {
            debugLog("Could not watch Mac output device changes (\(status))")
        }
    }

    private func removeDeviceListenerLocked() {
        guard isListening else { return }
        var address = defaultOutputDeviceAddress()
        let status = AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            Self.listenerProc,
            Unmanaged.passUnretained(self).toOpaque()
        )
        if status == noErr {
            isListening = false
        } else {
            debugLog("Could not stop watching Mac output device changes (\(status))")
        }
    }
}
