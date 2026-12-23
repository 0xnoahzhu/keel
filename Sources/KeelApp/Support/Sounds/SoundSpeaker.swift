import AudioToolbox
import Foundation

/// What the sounds come out of. The tests have a silent one.
protocol SoundSpeaker: AnyObject {
    /// Gets ready without taking hold of the audio device.
    func prepare() -> OSStatus
    /// Lets the mixer be heard. `cue` is only a name, for whoever stands in for the speaker.
    func begin(_ cue: String) -> OSStatus
    /// Lets go of the device. An error when something in the mixer was never asked for.
    func end() -> OSStatus
}

/// The output that the person hears everything else on, at the volume of the Mac; it follows when they choose another one.
///
/// An output unit of macOS and not `AVAudioEngine`: a device that goes away gives an error here and an exception there. It
/// runs only while something sounds. A queue (`AudioQueue`) starts 20 ms later and keeps the device for two seconds more.
///
/// The hidden hand (`docs/dev/hand/hand.m`) puts its own `begin:` and `end` in the place of these two, by the names
/// they have for Objective-C: no copy of the hand is ever heard.
@objc(KeelSpeaker)
final class OutputUnitSpeaker: NSObject, SoundSpeaker {
    /// Frames the device asks for at a time. The usual 512 make every sound begin 10 ms later.
    private static let framesAtATime: UInt32 = 256

    private let mixer: SoundMixer
    private var unit: AudioUnit?
    private var isRunning = false

    init(_ mixer: SoundMixer) {
        self.mixer = mixer
    }

    deinit {
        if let unit { Self.dispose(unit) }
    }

    @objc dynamic func prepare() -> OSStatus {
        guard unit == nil else { return noErr }
        var wanted = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_DefaultOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &wanted) else { return kAudioUnitErr_NoConnection }
        var made: AudioUnit?
        var status = AudioComponentInstanceNew(component, &made)
        guard status == noErr, let made else { return status }

        var format = AudioStreamBasicDescription(
            mSampleRate: Double(SoundSamples.rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        status = AudioUnitSetProperty(
            made, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, UInt32(MemoryLayout.size(ofValue: format))
        )
        if status == noErr {
            var source = AURenderCallbackStruct(inputProc: renderSounds, inputProcRefCon: Unmanaged.passUnretained(mixer).toOpaque())
            status = AudioUnitSetProperty(
                made, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &source, UInt32(MemoryLayout.size(ofValue: source))
            )
        }
        if status == noErr { status = AudioUnitInitialize(made) }
        guard status == noErr else {
            Self.dispose(made)
            return status
        }
        unit = made
        return noErr
    }

    @objc dynamic func begin(_ cue: String) -> OSStatus {
        guard !isRunning else { return noErr }
        let wasReady = unit != nil
        var status = start()
        // The unit of an hour ago may belong to a device that is gone since: a new one takes the output of now.
        if status != noErr, wasReady { status = start() }
        return status
    }

    private func start() -> OSStatus {
        let ready = prepare()
        guard ready == noErr, let unit else { return ready }
        // A device that refuses the size keeps its own: the sound comes a few milliseconds later.
        var frames = Self.framesAtATime
        AudioUnitSetProperty(
            unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, UInt32(MemoryLayout.size(ofValue: frames))
        )
        let status = AudioOutputUnitStart(unit)
        isRunning = status == noErr
        if !isRunning { forgetUnit() }
        return status
    }

    @objc dynamic func end() -> OSStatus {
        if let unit, isRunning { AudioOutputUnitStop(unit) }
        isRunning = false
        guard mixer.clear() else { return noErr }
        forgetUnit()
        return kAudioHardwareNotRunningError
    }

    /// After a fault the next sound begins with a new unit.
    private func forgetUnit() {
        if let unit { Self.dispose(unit) }
        unit = nil
    }

    private static func dispose(_ unit: AudioUnit) {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
}

/// Called on the thread of the audio device.
private nonisolated func renderSounds(
    mixer: UnsafeMutableRawPointer, flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, time: UnsafePointer<AudioTimeStamp>,
    bus: UInt32, frames: UInt32, output: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    guard let buffer = output.map({ UnsafeMutableAudioBufferListPointer($0) })?.first, let data = buffer.mData else { return noErr }
    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
    let samples = UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
    Unmanaged<SoundMixer>.fromOpaque(mixer).takeUnretainedValue().render(into: samples)
    return noErr
}
