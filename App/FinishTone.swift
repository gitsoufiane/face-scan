import AVFoundation

/// Short bell sounds, calculated once. They also play in silent mode, because the scan uses the playback audio category.
@MainActor
final class FinishTone {
    enum Sound: CaseIterable {
        case scanFinished, modelReady

        /// Start time in seconds and pitch in hertz.
        fileprivate var notes: [(start: Double, pitch: Double)] {
            switch self {
            case .scanFinished: [(0, 659.25), (0.16, 830.61), (0.32, 987.77), (0.48, 1318.51)]
            case .modelReady: [(0, 987.77), (0.14, 1318.51)]
            }
        }

        var duration: TimeInterval { notes[notes.count - 1].start + 0.9 }
    }

    private var players: [Sound: AVAudioPlayer] = [:]

    init() {
        for sound in Sound.allCases {
            // The data is made below in a fixed format, so a failure here is a programming error.
            guard let player = try? AVAudioPlayer(data: Self.wave(sound), fileTypeHint: AVFileType.wav.rawValue) else {
                assertionFailure("The finish tone is not a valid sound")
                continue
            }
            player.prepareToPlay()
            players[sound] = player
        }
    }

    func play(_ sound: Sound) {
        players[sound]?.currentTime = 0
        players[sound]?.play()
    }

    func stop() { players.values.forEach { $0.stop() } }

    /// 16-bit mono WAV data. Each note fades like a bell and has two soft overtones.
    static func wave(_ sound: Sound) -> Data {
        let rate = 44_100.0
        let samples = (0..<Int(sound.duration * rate)).map { i -> Int16 in
            let time = Double(i) / rate
            let value = sound.notes.reduce(0.0) { sum, note in
                let t = time - note.start
                guard t >= 0 else { return sum }
                let volume = min(t / 0.004, 1) * exp(-t * 6)
                let phase = 2 * Double.pi * note.pitch * t
                return sum + volume * (sin(phase) + 0.25 * sin(2 * phase) + 0.1 * sin(3 * phase))
            }
            // The last 50 ms fade to zero, so the end has no click.
            let end = min((sound.duration - time) / 0.05, 1)
            return Int16(max(-1, min(1, value * 0.42 * end)) * 32_000)
        }
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); add(36 + size); data.append(contentsOf: Array("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); add(size)
        samples.forEach { add($0) }
        return data
    }
}
