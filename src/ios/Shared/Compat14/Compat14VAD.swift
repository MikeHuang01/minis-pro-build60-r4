//
//  Compat14VAD.swift
//  iOS 14 back-compat layer — voice activity detection
//
//  WHY THIS FILE EXISTS
//  `RealTimeCutVADLibrary` declares `platforms: [.iOS(.v15)]` in its
//  Package.swift, and — worse — its C++ half is a *prebuilt* binary target whose
//  `RealTimeCutVADCXXLibrary.xcframework` has MinimumOSVersion 15.6. SwiftPM
//  refuses to resolve the package for a 14.0 deployment target, and even if the
//  platform declaration were patched, dyld on iOS 14 would refuse the embedded
//  framework (minos 15.6).
//
//  So the 14 build compiles VAD out: `-D IOS14_NO_VAD` (set in
//  SWIFT_ACTIVE_COMPILATION_CONDITIONS for the app target in
//  Minis.xcodeproj/project.pbxproj) swaps the library for the stub below.
//
//  Behaviour when compiled out
//  ---------------------------
//  [T-ios14-energy-vad] The stub used to fail `init?()`, so voice input on
//  iOS 14 always stopped at "Failed to initialize VAD" (iPad iOS 14.7 report).
//  It is now a small energy detector with the library's interface: frames of
//  32 ms (the Silero v5 frame), a per-frame speech probability from the level
//  above a tracked noise floor, and the library's start/end rules (a ratio of
//  speech frames over the last N frames). It reads the samples after
//  `VoiceActivityDetector`'s noise-gated AGC, which leaves noise alone and lifts
//  speech toward 0.12 RMS, so the two are far apart. Less robust than Silero in
//  loud rooms, but the whole voice path (segments, recognition) works.
//
//  Restoring Silero on 14 requires rebuilding the xcframework with
//  IPHONEOS_DEPLOYMENT_TARGET=14.0 and re-pointing the binaryTarget's checksum
//  (see tools/ios14_vendor_spm.sh and docs/IOS14_COMPAT.md §SPM).
//

#if IOS14_NO_VAD
import Foundation

/// Stand-in for the library's sample-rate enum (`SL`).
enum SL {
    case SAMPLERATE_48
    case SAMPLERATE_24
    case SAMPLERATE_16
    case SAMPLERATE_8
}

/// Stand-in for the library's Silero model enum. Only `.v5` is ever named.
enum Compat14SileroModel {
    case v5
}

/// Stand-in for the library's delegate protocol, same requirements.
/// `VoiceActivityDetector` implements them in VoiceActivityDetector.swift.
protocol VADDelegate: AnyObject {
    func voiceStarted()
    func voiceEnded(withWavData wavData: Data!)
    func voiceDidContinue(withPCMFloat pcmFloatData: Data!)
}

/// Stand-in for `VADWrapper`: an energy detector. Called on one serial queue
/// (`VoiceActivityDetector.vadQueue`), like the real library.
final class VADWrapper {
    weak var delegate: VADDelegate?

    private var sampleRate: Double = 48000
    private var startProbability: Float = 0.5
    private var endProbability: Float = 0.5
    private var startTrueRatio: Float = 0.5
    private var endFalseRatio: Float = 0.95
    private var startFrameCount = 10
    private var endFrameCount = 156

    private var pending: [Float] = []
    private var history: [Float] = []
    private var speaking = false
    private var noiseFloor: Float = 0.003

    init?() {}

    func setSileroModel(_ model: Compat14SileroModel) {}

    func setSamplerate(_ rate: SL) {
        switch rate {
        case .SAMPLERATE_48: sampleRate = 48000
        case .SAMPLERATE_24: sampleRate = 24000
        case .SAMPLERATE_16: sampleRate = 16000
        case .SAMPLERATE_8: sampleRate = 8000
        }
    }

    func setThresholdWithVadStartDetectionProbability(
        _ startProbability: Float,
        vadEndDetectionProbability: Float,
        voiceStartVadTrueRatio: Float,
        voiceEndVadFalseRatio: Float,
        voiceStartFrameCount: Int32,
        voiceEndFrameCount: Int32
    ) {
        self.startProbability = startProbability
        endProbability = vadEndDetectionProbability
        startTrueRatio = voiceStartVadTrueRatio
        endFalseRatio = voiceEndVadFalseRatio
        startFrameCount = max(1, Int(voiceStartFrameCount))
        endFrameCount = max(1, Int(voiceEndFrameCount))
    }

    func processAudioData(withBuffer buffer: UnsafePointer<Float>?, count: UInt) {
        guard let buffer, count > 0 else { return }
        pending.append(contentsOf: UnsafeBufferPointer(start: buffer, count: Int(count)))
        let frameSize = max(1, Int(sampleRate * 0.032))
        while pending.count >= frameSize {
            let frame = Array(pending.prefix(frameSize))
            pending.removeFirst(frameSize)
            process(frame: frame)
        }
    }

    private func process(frame: [Float]) {
        var sumSq: Float = 0
        for s in frame { sumSq += s * s }
        let rms = sqrt(sumSq / Float(frame.count))

        // Level above the noise floor: +6 dB reads as 0, +18 dB as 1. A hard
        // minimum keeps a dead-quiet room's floor from turning breaths into speech.
        let ratioDB = 20 * log10f(max(rms, 1e-6) / max(noiseFloor, 1e-6))
        var probability = min(1, max(0, (ratioDB - 6) / 12))
        if rms < 0.008 { probability = 0 }

        // Floor follows quiet frames outside speech: down fast, up slowly.
        if !speaking, probability < 0.2 {
            let rate: Float = rms < noiseFloor ? 0.1 : 0.01
            noiseFloor += (rms - noiseFloor) * rate
            noiseFloor = max(0.0005, min(0.02, noiseFloor))
        }

        history.append(probability)
        let keep = max(startFrameCount, endFrameCount)
        if history.count > keep { history.removeFirst(history.count - keep) }

        if !speaking {
            guard history.count >= startFrameCount else { return }
            let recent = history.suffix(startFrameCount)
            let hits = recent.filter { $0 >= startProbability }.count
            if Float(hits) / Float(startFrameCount) >= startTrueRatio {
                speaking = true
                delegate?.voiceStarted()
            }
        } else {
            delegate?.voiceDidContinue(withPCMFloat: frame.withUnsafeBytes { Data($0) })
            guard history.count >= endFrameCount else { return }
            let recent = history.suffix(endFrameCount)
            let quiet = recent.filter { $0 < endProbability }.count
            if Float(quiet) / Float(endFrameCount) >= endFalseRatio {
                speaking = false
                history.removeAll(keepingCapacity: true)
                delegate?.voiceEnded(withWavData: Data())
            }
        }
    }
}
#endif
