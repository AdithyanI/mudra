import AppKit

/// Mudra's own sounds, made in code: soft plucked notes, quieter and shorter
/// than the system alerts. Two rising notes for a gesture, two falling for a failure.
enum Chime {
    static let fired = sound([659.25, 987.77])
    static let failed = sound([392.0, 293.66])

    static func play(_ sound: NSSound?) {
        sound?.stop()
        sound?.play()
    }

    private static func sound(_ notes: [Double]) -> NSSound? {
        let sound = NSSound(data: wav(notes))
        sound?.volume = 0.6
        return sound
    }

    /// A mono 16-bit WAV with each note starting a little after the one before.
    static func wav(_ notes: [Double]) -> Data {
        let rate = 44_100.0
        let gap = 0.085, ring = 0.4
        var samples = [Double](repeating: 0, count: Int((gap * Double(notes.count - 1) + ring) * rate))
        for (index, pitch) in notes.enumerated() {
            let start = Int(gap * Double(index) * rate)
            for n in 0..<Int(ring * rate) {
                let t = Double(n) / rate
                // A quick soft attack, then a decay like a struck bar; a little octave on top for warmth.
                let envelope = min(1, t / 0.006) * exp(-t / 0.09)
                let tone = sin(2 * .pi * pitch * t) + 0.18 * sin(4 * .pi * pitch * t)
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
