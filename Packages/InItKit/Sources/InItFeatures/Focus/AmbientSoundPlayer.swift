import Foundation
import InItCore
#if canImport(AVFoundation) && os(iOS)
    import AVFoundation
#endif

/// Plays generated ambient noise while someone focuses. Nothing starts until the person chooses a sound, it respects the
/// silent switch and other apps' audio, and it stops for phone calls and alarms. No recordings are bundled: the sounds
/// are made on the device, so there is nothing to license.
@MainActor
public final class AmbientSoundPlayer {
    public private(set) var sound: AmbientSound = .silence
    public var volume: Float = 0.5 {
        didSet { applyVolume() }
    }

    #if canImport(AVFoundation) && os(iOS)
        private let engine = AVAudioEngine()
        private var node: AVAudioSourceNode?
        private var interruptionObserver: (any NSObjectProtocol)?
    #endif

    public init() {}

    public var isPlaying: Bool {
        sound != .silence
    }

    public func play(_ newSound: AmbientSound) {
        stop()
        guard newSound != .silence else { return }
        #if canImport(AVFoundation) && os(iOS)
            do {
                // `.ambient` follows the silent switch and mixes with whatever else is playing.
                try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                return
            }
            let format = engine.outputNode.inputFormat(forBus: 0)
            let generator = NoiseGenerator(kind: newSound)
            let source = AVAudioSourceNode(format: format) { _, _, frames, buffers in
                let list = UnsafeMutableAudioBufferListPointer(buffers)
                for buffer in list {
                    let pointer = buffer.mData?.assumingMemoryBound(to: Float.self)
                    for frame in 0 ..< Int(frames) {
                        pointer?[frame] = generator.next()
                    }
                }
                return noErr
            }
            node = source
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            applyVolume()
            interruptionObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                Task { @MainActor in self?.stop() }
            }
            do {
                try engine.start()
                sound = newSound
            } catch {
                stop()
            }
        #else
            sound = newSound
        #endif
    }

    public func stop() {
        #if canImport(AVFoundation) && os(iOS)
            engine.stop()
            if let node {
                engine.detach(node)
                self.node = nil
            }
            if let interruptionObserver {
                NotificationCenter.default.removeObserver(interruptionObserver)
                self.interruptionObserver = nil
            }
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
        sound = .silence
    }

    private func applyVolume() {
        #if canImport(AVFoundation) && os(iOS)
            engine.mainMixerNode.outputVolume = min(max(volume, 0), 1)
        #endif
    }
}

/// Samples of noise: white, brown (deeper, softer) or a rain-like hiss. Runs on the audio thread, so it only touches its own state.
private final class NoiseGenerator: @unchecked Sendable {
    private let kind: AmbientSound
    private var brown: Float = 0
    private var low: Float = 0
    private var phase: Float = 0
    private var seed: UInt32 = 0x12345678

    init(kind: AmbientSound) {
        self.kind = kind
    }

    private func random() -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return Float(seed >> 8) / Float(1 << 24) * 2 - 1
    }

    func next() -> Float {
        let white = random()
        switch kind {
        case .whiteNoise:
            return white * 0.25
        case .brownNoise:
            brown = (brown + white * 0.02) / 1.02
            return brown * 3.2
        case .rain:
            // Hiss shaped by a slow swell, with the lowest rumble taken out.
            low += (white - low) * 0.08
            phase += 0.00004
            let swell = 0.75 + 0.25 * sin(phase * 6.2831)
            return (white - low) * 0.22 * swell
        case .silence:
            return 0
        }
    }
}
