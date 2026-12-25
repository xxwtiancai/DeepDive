// Extracted from MiniSkydive 5af5911 MicCaptureEngine.swift (Apache-2.0).
// DeepDive uses its own PCM pipeline for Qwen and macOS dictation.
import CoreAudio

public enum MicCaptureEngine {
    /// Query CoreAudio for a valid system default audio input device with at least one input channel.
    /// Prevents uncatchable ObjC NSExceptions in `AVAudioIONode.setVoiceProcessingEnabled(true)`
    /// (`AUInterfaceBaseV3: _auv3 != nil`) on Macs without a default microphone (e.g. Mac mini, Issue #27).
    public static func systemHasDefaultAudioInputDevice() -> Bool {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            return false
        }

        // Also confirm the default input device exposes at least one input channel.
        var streamAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var streamSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &streamAddr, 0, nil, &streamSize) == noErr,
              streamSize > 0 else {
            return false
        }
        let rawBuf = UnsafeMutableRawPointer.allocate(
            byteCount: Int(streamSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuf.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &streamAddr, 0, nil, &streamSize, rawBuf) == noErr else {
            return false
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(rawBuf.assumingMemoryBound(to: AudioBufferList.self))
        let totalInputChannels = bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
        return totalInputChannels > 0
    }
}
