import Foundation

/// Makes the short beeps the app plays when it starts and stops listening.
/// Built in code so the app needs no sound files.
enum Tone {
    /// A mono 16-bit WAV file holding one sine tone with soft edges.
    static func wav(frequency: Double, seconds: Double, volume: Double = 0.35, sampleRate: Int = 22050) -> Data {
        let count = max(1, Int(Double(sampleRate) * seconds))
        let fade = max(1, Int(Double(sampleRate) * 0.012))
        var samples = Data(capacity: count * 2)
        for i in 0..<count {
            var gain = volume
            if i < fade { gain *= Double(i) / Double(fade) }
            if i >= count - fade { gain *= Double(count - 1 - i) / Double(fade) }
            let value = sin(2.0 * Double.pi * frequency * Double(i) / Double(sampleRate)) * gain
            let sample = Int16(max(-1, min(1, value)) * 32767)
            samples.append(UInt8(truncatingIfNeeded: sample))
            samples.append(UInt8(truncatingIfNeeded: sample >> 8))
        }

        func le32(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
        func le16(_ v: Int) -> [UInt8] { (0..<2).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }

        var data = Data()
        data.append(contentsOf: Array("RIFF".utf8))
        data.append(contentsOf: le32(36 + samples.count))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        data.append(contentsOf: le32(16))               // format chunk size
        data.append(contentsOf: le16(1))                // PCM
        data.append(contentsOf: le16(1))                // mono
        data.append(contentsOf: le32(sampleRate))
        data.append(contentsOf: le32(sampleRate * 2))   // bytes per second
        data.append(contentsOf: le16(2))                // bytes per frame
        data.append(contentsOf: le16(16))               // bits per sample
        data.append(contentsOf: Array("data".utf8))
        data.append(contentsOf: le32(samples.count))
        data.append(samples)
        return data
    }
}
