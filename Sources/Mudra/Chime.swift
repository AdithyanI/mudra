import AppKit

/// Mudra's own sounds, made in code, quieter and shorter than the system alerts. A gesture is one short
/// low tap: it fires many times an hour, and a tune that often grates (chosen by ear on 2026-12-17, from
/// ten played side by side). A failure is rare and should be noticed: two falling plucked notes.
enum Chime {
    static let fired = sound(wav([220], ring: 0.09, decay: 0.018, attack: 0.002, overtone: 0, click: 0.25))
    static let failed = sound(wav([392.0, 293.66]))

    static func play(_ sound: NSSound?) {
        sound?.stop()
        sound?.play()
    }

    private static func sound(_ data: Data) -> NSSound? {
        let sound = NSSound(data: data)
        sound?.volume = 0.6
        return sound
    }

    /// A mono 16-bit WAV with each note starting a little after the one before. `ring` is a note's length and
    /// `decay` how fast it dies away; `overtone` adds its octave for warmth, `click` a breath of noise as it is struck.
    static func wav(_ notes: [Double], gap: Double = 0.085, ring: Double = 0.4, decay: Double = 0.09, attack: Double = 0.006,
                    overtone: Double = 0.18, click: Double = 0) -> Data {
        let rate = 44_100.0
        // The same noise every launch, so the sound is the same sound.
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func noise() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        var samples = [Double](repeating: 0, count: Int((gap * Double(notes.count - 1) + ring) * rate))
        for (index, pitch) in notes.enumerated() {
            let start = Int(gap * Double(index) * rate)
            for n in 0..<Int(ring * rate) {
                let t = Double(n) / rate
                // A quick soft attack, then a decay like a struck bar.
                let envelope = min(1, t / attack) * exp(-t / decay)
                let tone = sin(2 * .pi * pitch * t) + overtone * sin(4 * .pi * pitch * t) + click * exp(-t / 0.004) * noise()
                samples[start + n] += 0.3 * envelope * tone
            }
        }

        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1)); append(UInt32(rate)); append(UInt32(rate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}
