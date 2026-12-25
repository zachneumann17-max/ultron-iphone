import AVFoundation

/// One voice he can pick in Settings.
struct VoiceChoice: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let isPersonal: Bool
}

/// Ultron's voice. Uses the speech built into iOS, so it works with no download.
///
/// If he has made a Personal Voice (Settings > Accessibility > Personal Voice) and
/// allowed apps to use it, Ultron speaks with that: his own voice, made on the phone.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var live = Set<ObjectIdentifier>()

    /// Called on the main thread when everything queued has been spoken.
    var onIdle: (() -> Void)?

    /// Identifier of the chosen voice. Empty means choose the best one available.
    var voiceID = ""
    /// 0.5 (deep) to 2.0 (high). 1.0 leaves the voice untouched.
    var pitch: Float = 0.8
    /// 0.0 (slow) to 1.0 (fast). 0.5 is the normal speaking rate.
    var rate: Float = 0.5

    var isSpeaking: Bool { !live.isEmpty }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Adds a sentence to the queue. Sentences are spoken in order.
    func say(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = currentVoice()
        utterance.pitchMultiplier = max(0.5, min(2.0, pitch))
        utterance.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))
        utterance.postUtteranceDelay = 0.05
        live.insert(ObjectIdentifier(utterance))
        synthesizer.speak(utterance)
    }

    /// Stops at once and drops anything still queued.
    func stop() {
        live.removeAll()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    // MARK: Voices

    /// Asks iOS for permission to use his Personal Voice. Safe to call when he has not made one.
    func requestPersonalVoice(_ done: @escaping (Bool) -> Void) {
        AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
            DispatchQueue.main.async { done(status == .authorized) }
        }
    }

    func currentVoice() -> AVSpeechSynthesisVoice? {
        if !voiceID.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: voiceID) { return chosen }
        return Speaker.bestVoice()
    }

    var currentVoiceName: String {
        guard let voice = currentVoice() else { return "the system voice" }
        return voice.voiceTraits.contains(.isPersonalVoice) ? "his own Personal Voice" : voice.name
    }

    private static func englishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { voice in
            if voice.voiceTraits.contains(.isPersonalVoice) { return true }
            if voice.voiceTraits.contains(.isNoveltyVoice) { return false }
            return voice.language.hasPrefix("en")
        }
    }

    private static func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
        var score = 0
        if voice.voiceTraits.contains(.isPersonalVoice) { score += 1000 }
        switch voice.quality {
        case .premium: score += 300
        case .enhanced: score += 200
        default: score += 0
        }
        if voice.gender == .male { score += 50 }
        if voice.language == "en-US" { score += 10 }
        if voice.language == "en-GB" { score += 5 }
        return score
    }

    /// Personal Voice first, then the best downloaded male English voice, then whatever iOS offers.
    static func bestVoice() -> AVSpeechSynthesisVoice? {
        englishVoices().max { rank($0) < rank($1) } ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    static func choices() -> [VoiceChoice] {
        englishVoices()
            .sorted { rank($0) > rank($1) }
            .map { voice in
                let personal = voice.voiceTraits.contains(.isPersonalVoice)
                var parts: [String] = []
                if personal {
                    parts.append("Personal Voice")
                } else {
                    parts.append(voice.language)
                    switch voice.quality {
                    case .premium: parts.append("premium")
                    case .enhanced: parts.append("enhanced")
                    default: parts.append("standard")
                    }
                    if voice.gender == .male { parts.append("male") }
                    if voice.gender == .female { parts.append("female") }
                }
                return VoiceChoice(id: voice.identifier, name: voice.name,
                                   detail: parts.joined(separator: ", "), isPersonal: personal)
            }
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            guard self.live.remove(id) != nil else { return }
            if self.live.isEmpty { self.onIdle?() }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { self.live.remove(id) }
    }
}

/// The short beeps that mark the start and end of listening.
final class Chime {
    private var players: [String: AVAudioPlayer] = [:]
    var enabled = true

    init() {
        let tones: [(String, Double, Double)] = [("start", 880, 0.11), ("stop", 440, 0.14), ("done", 660, 0.09)]
        for (name, frequency, seconds) in tones {
            if let player = try? AVAudioPlayer(data: Tone.wav(frequency: frequency, seconds: seconds)) {
                player.prepareToPlay()
                players[name] = player
            }
        }
    }

    func play(_ name: String) {
        guard enabled, let player = players[name] else { return }
        player.currentTime = 0
        player.play()
    }
}
