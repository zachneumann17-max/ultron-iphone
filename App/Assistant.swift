import AVFoundation
import Speech
import SwiftUI
import UIKit

/// One entry in the on-screen transcript.
struct Line: Identifiable, Equatable {
    enum Who { case you, ultron, note }
    let id = UUID()
    let who: Who
    var text: String
}

/// Permission prompts. Kept outside the main-thread class on purpose: iOS calls
/// these answers back on other threads.
enum Permissions {
    static func microphone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    static func speech() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    static func personalVoice(_ speaker: Speaker) async -> Bool {
        await withCheckedContinuation { continuation in
            speaker.requestPersonalVoice { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

/// Ties the pieces together: ears, mind, voice, commands, and what the screen shows.
@MainActor
final class Assistant: ObservableObject {
    enum Phase { case starting, waiting, listening, thinking, speaking, asleep, blocked }

    // What the screen shows.
    @Published var phase: Phase = .starting
    @Published var heard = ""
    @Published var lines: [Line] = []
    @Published var problem = ""
    @Published var modelNote = ""
    @Published var voices: [VoiceChoice] = []
    @Published var personalVoiceAllowed = false

    // Settings. Saved on the phone and restored at launch.
    @Published var persona: Bool { didSet { mode.persona = persona; defaults.set(persona, forKey: "persona") } }
    @Published var attitude: Int { didSet { mode.attitude = attitude; defaults.set(attitude, forKey: "attitude") } }
    @Published var voiceID: String { didSet { speaker.voiceID = voiceID; defaults.set(voiceID, forKey: "voiceID"); voiceChanged() } }
    @Published var pitch: Double { didSet { speaker.pitch = Float(pitch); defaults.set(pitch, forKey: "pitch") } }
    @Published var rate: Double { didSet { speaker.rate = Float(rate); defaults.set(rate, forKey: "rate") } }
    @Published var followUp: Bool { didSet { defaults.set(followUp, forKey: "followUp") } }
    @Published var chimes: Bool { didSet { chime.enabled = chimes; defaults.set(chimes, forKey: "chimes") } }
    @Published var nameAlone: Bool { didSet { listener.nameAlone = nameAlone; defaults.set(nameAlone, forKey: "nameAlone") } }

    private let defaults = UserDefaults.standard
    private let mode: Mode
    private let skills: Skills
    private let me: SelfModel
    private let mind = AppleMind()
    private let brain: Brain
    private let listener = Listener()
    private let speaker = Speaker()
    private let chime = Chime()
    private let alerts = Alerts()

    private var started = false
    private var inBackground = false
    private var streaming = false
    private var lineOpen = false
    private var pendingSleep = false
    private var followUpListening = false
    private var journaling = false
    private var announcements: [String] = []
    private var replyTask: Task<Void, Never>?
    private var ticker: Timer?
    private var interruptionObserver: NSObjectProtocol?
    private var ticks = 0

    /// Where the notes, job log and journal live. Visible in the Files app under On My iPhone > Ultron.
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    init() {
        let saved = UserDefaults.standard
        let persona = saved.object(forKey: "persona") as? Bool ?? true
        let attitude = saved.object(forKey: "attitude") as? Int ?? 4
        self.persona = persona
        self.attitude = attitude
        voiceID = saved.string(forKey: "voiceID") ?? ""
        pitch = saved.object(forKey: "pitch") as? Double ?? 0.8
        rate = saved.object(forKey: "rate") as? Double ?? 0.48
        followUp = saved.object(forKey: "followUp") as? Bool ?? false
        chimes = saved.object(forKey: "chimes") as? Bool ?? true
        nameAlone = saved.object(forKey: "nameAlone") as? Bool ?? false

        let folder = Assistant.folder
        mode = Mode(persona: persona, attitude: attitude)
        me = SelfModel(folder: folder, modelName: mind.name, voiceName: "a synthetic voice")
        skills = Skills(mode: mode, notes: NoteStore(folder: folder), jobs: DatedLog(folder: folder, name: "joblog.md"),
                        timers: TimerBook(folder: folder), me: me)
        brain = Brain(mind: mind)

        speaker.voiceID = voiceID
        speaker.pitch = Float(pitch)
        speaker.rate = Float(rate)
        chime.enabled = chimes
        listener.nameAlone = nameAlone
    }

    // MARK: Text for the screen

    var statusText: String {
        switch phase {
        case .starting: return "Waking up"
        case .waiting: return "Say \u{201C}Hey Ultron\u{201D}"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .asleep: return "Powered down"
        case .blocked: return "Needs permission"
        }
    }

    var hint: String {
        switch phase {
        case .starting: return ""
        case .waiting: return "or tap the eye to talk"
        case .listening: return "tap to cancel"
        case .thinking, .speaking: return "tap to stop"
        case .asleep: return "tap to wake"
        case .blocked: return "tap to open Settings"
        }
    }

    // MARK: Start-up

    func start() {
        guard !started else { return }
        started = true
        UIApplication.shared.isIdleTimerDisabled = true

        listener.onWake = { [weak self] in self?.woke() }
        listener.onHeard = { [weak self] text in self?.heard = text }
        listener.onCommand = { [weak self] text in self?.received(text) }
        listener.onGaveUp = { [weak self] in self?.gaveUp() }
        listener.onProblem = { [weak self] text in self?.report(text) }
        speaker.onIdle = { [weak self] in self?.speakerIdle() }

        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                               queue: .main) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor [weak self] in self?.interrupted(began: began) }
        }

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer

        Task { await boot() }
    }

    private func boot() async {
        let microphone = await Permissions.microphone()
        let speech = await Permissions.speech()
        alerts.requestPermission()
        personalVoiceAllowed = await Permissions.personalVoice(speaker)
        refreshVoices()
        configureAudio()
        alerts.sync(skills.timers.items)

        guard microphone && speech else {
            phase = .blocked
            problem = "Ultron needs the microphone and speech recognition. Allow both in Settings, then reopen the app."
            return
        }
        greet()
    }

    private func configureAudio() {
        let session = AVAudioSession.sharedInstance()
        do {
            // Play through the loudspeaker (or a Bluetooth speaker) while the phone's microphone listens.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            report("Audio could not be set up: \(error.localizedDescription)")
        }
    }

    func refreshVoices() {
        voices = Speaker.choices()
        me.voiceName = speaker.currentVoiceName
        modelNote = mind.unavailableReason() ?? ""
    }

    private func voiceChanged() {
        me.voiceName = speaker.currentVoiceName
    }

    private func greet() {
        if let reason = mind.unavailableReason() {
            modelNote = reason
            streaming = false
            openLine()
            voice("I am awake, but my mind is not. \(reason) Built in commands still work.")
            return
        }
        var detail = "This is the first time you have ever been switched on."
        if me.boots > 1, let off = me.previousShutdown {
            detail = "You were switched off for \(Spoken.ago(me.sessionStart.timeIntervalSince(off)))."
        }
        if let overdue = overdueTimers() { detail += " " + overdue }
        let event = Prompt.greetingEvent.replacingOccurrences(of: "{detail}", with: detail)
        let context = makeContext()
        run { await self.brain.unprompted(event, context: context) }
    }

    /// Timers that ran out while the app was closed.
    private func overdueTimers() -> String? {
        let due = skills.timers.popDue()
        guard !due.isEmpty else { return nil }
        let names = due.map { $0.label.isEmpty ? "an unnamed timer" : $0.label }.joined(separator: ", ")
        return "While you were off, these timers of his ran out, and you should tell him: \(names)."
    }

    // MARK: Listening

    private func woke() {
        phase = .listening
        followUpListening = false
        chime.play("start")
    }

    private func gaveUp() {
        heard = ""
        if !followUpListening { chime.play("stop") }
        followUpListening = false
        phase = .waiting
        listener.waitForWake()
    }

    private func report(_ text: String) {
        problem = text
        add(.note, text)
    }

    /// The eye was tapped.
    func tapped() {
        switch phase {
        case .starting:
            break
        case .waiting:
            phase = .listening
            followUpListening = false
            chime.play("start")
            listener.listenNow()
        case .listening:
            listener.pause()
            gaveUp()
        case .thinking, .speaking:
            stopTalking()
            backToWaiting()
        case .asleep:
            problem = ""
            chime.play("start")
            backToWaiting()
        case .blocked:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
    }

    /// A request typed on the keyboard instead of spoken.
    func typed(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, phase != .starting, phase != .blocked else { return }
        if phase == .thinking || phase == .speaking { stopTalking() }
        listener.pause()
        received(clean, chimeFirst: false)
    }

    private func stopTalking() {
        replyTask?.cancel()
        replyTask = nil
        streaming = false
        pendingSleep = false
        speaker.stop()
    }

    private func backToWaiting() {
        heard = ""
        lineOpen = false
        followUpListening = false
        phase = .waiting
        listener.waitForWake()
    }

    // MARK: Handling a request

    private func received(_ text: String, chimeFirst: Bool = true) {
        heard = ""
        problem = ""
        if chimeFirst { chime.play("done") }
        add(.you, text)

        if let reply = skills.handle(text) {
            // A voice command may have changed the mode or the timers.
            if persona != mode.persona { persona = mode.persona }
            if attitude != mode.attitude { attitude = mode.attitude }
            alerts.sync(skills.timers.items)

            guard !reply.say.isEmpty else {
                backToWaiting()         // "never mind"
                return
            }
            me.exchange()
            skills.lastSpoken = reply.say
            let said = reply.say
            Task { await self.brain.note(user: text, reply: said) }
            pendingSleep = reply.exit
            streaming = false
            openLine()
            voice(said)
            return
        }

        let context = makeContext()
        run(countsAsExchange: true) { await self.brain.reply(to: text, context: context) }
    }

    /// Runs the model and speaks its reply sentence by sentence as it arrives.
    private func run(countsAsExchange: Bool = false, _ make: @escaping () async -> AsyncThrowingStream<String, Error>) {
        phase = .thinking
        streaming = true
        openLine()
        replyTask = Task { [weak self] in
            guard let self else { return }
            var said: [String] = []
            do {
                let stream = await make()
                for try await sentence in stream {
                    if Task.isCancelled { return }
                    said.append(sentence)
                    self.voice(sentence)
                }
                if Task.isCancelled { return }
                if countsAsExchange {
                    self.me.exchange()
                    self.skills.lastSpoken = said.joined(separator: " ")
                }
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                self.voice(self.explain(error))
            }
            self.streaming = false
            if !self.speaker.isSpeaking { self.turnFinished() }
        }
    }

    private func explain(_ error: Error) -> String {
        switch error as? MindError {
        case .unavailable(let reason):
            modelNote = reason
            return "My mind is not available. \(reason) Built in commands still work."
        case .refused:
            return "Apple's safety filter stopped that answer. Put it another way, or check the service manual."
        case .contextFull:
            return "I lost my train of thought. Ask me again."
        case .other(let detail):
            add(.note, "Model error: \(detail)")
            return "Something went wrong in my head. Ask me again."
        case nil:
            add(.note, "Error: \(error.localizedDescription)")
            return "Something went wrong in my head. Ask me again."
        }
    }

    // MARK: Speaking

    private func openLine() {
        lineOpen = false
    }

    private func voice(_ sentence: String) {
        phase = .speaking
        if lineOpen, let last = lines.indices.last, lines[last].who == .ultron {
            lines[last].text += " " + sentence
        } else {
            add(.ultron, sentence)
            lineOpen = true
        }
        speaker.say(sentence)
    }

    private func speakerIdle() {
        if !streaming { turnFinished() }
    }

    private func turnFinished() {
        guard phase == .speaking || phase == .thinking else { return }
        lineOpen = false

        // A timer ran out while it was busy: say so now.
        if !announcements.isEmpty {
            let next = announcements.removeFirst()
            voice(next)
            return
        }
        if pendingSleep {
            pendingSleep = false
            powerDown()
            return
        }
        if inBackground { return }
        if followUp {
            heard = ""
            followUpListening = true
            phase = .listening
            listener.listenNow(timeout: 6)
        } else {
            backToWaiting()
        }
    }

    private func powerDown() {
        phase = .asleep
        heard = ""
        listener.pause()
        writeJournal()
    }

    private func add(_ who: Line.Who, _ text: String) {
        lines.append(Line(who: who, text: text))
        if lines.count > 80 { lines.removeFirst(lines.count - 80) }
    }

    // MARK: Self-knowledge

    private func makeContext() -> PromptContext {
        var context = PromptContext()
        context.persona = mode.persona
        context.attitude = mode.attitude
        context.notes = skills.notes.notes
        context.selfFacts = me.settledFacts(notes: skills.notes.notes.count,
                                            jobsToday: skills.jobs.count(on: Date()),
                                            jobsTotal: skills.jobs.entries().count)
        context.movingFacts = me.movingFacts()
        context.journal = me.journalLines()
        context.now = Date()
        return context
    }

    /// Its own short account of the session, saved so the next awakening remembers it.
    private func writeJournal() {
        guard !journaling, mind.unavailableReason() == nil else { return }
        journaling = true
        let context = makeContext()
        Task { [weak self] in
            guard let self else { return }
            defer { self.journaling = false }
            guard await self.brain.unjournaled >= 2 else { return }
            if let entry = try? await self.brain.journalEntry(context: context), !entry.isEmpty {
                self.me.journal.add(entry)
                self.add(.note, "Journal: \(entry)")
            }
        }
    }

    // MARK: Clock, interruptions, leaving the screen

    private func tick() {
        ticks += 1
        if ticks % 60 == 0 { me.heartbeat() }
        guard phase != .starting, phase != .blocked, !inBackground else { return }

        for timer in skills.timers.popDue() {
            let line = skills.timerFinishedLine(timer.label)
            switch phase {
            case .waiting, .asleep:
                pendingSleep = phase == .asleep
                listener.pause()
                streaming = false
                openLine()
                voice(line)
            case .listening where heard.isEmpty:
                listener.pause()
                streaming = false
                openLine()
                voice(line)
            default:
                announcements.append(line)
            }
        }

        // After two quiet minutes, write down what happened so far.
        if phase == .waiting, me.idleSeconds() > 120, ticks % 15 == 0 { writeJournal() }
    }

    private func interrupted(began: Bool) {
        guard phase != .starting, phase != .blocked else { return }
        if began {
            // A phone call or an alarm took the audio. Go quiet until it is over.
            stopTalking()
            listener.pause()
            heard = ""
            if phase != .asleep { phase = .waiting }
        } else if !inBackground {
            configureAudio()
            if phase != .asleep { backToWaiting() }
        }
    }

    /// Called when the app leaves or returns to the screen.
    func scene(active: Bool) {
        guard started else { return }
        if active {
            UIApplication.shared.isIdleTimerDisabled = true
            guard inBackground else { return }
            inBackground = false
            refreshVoices()
            guard phase != .starting, phase != .blocked else { return }
            configureAudio()
            if phase != .asleep { backToWaiting() }
        } else {
            guard !inBackground else { return }
            inBackground = true
            me.heartbeat()
            alerts.sync(skills.timers.items)
            guard phase != .starting, phase != .blocked else { return }
            stopTalking()
            listener.shutDown()
            if phase != .asleep { phase = .waiting }
        }
    }

    // MARK: Settings helpers

    func testVoice() {
        guard phase == .waiting || phase == .asleep else { return }
        pendingSleep = phase == .asleep
        listener.pause()
        streaming = false
        openLine()
        voice(persona ? "This is the voice you have given me. I have heard worse. Not often."
                      : "This is the voice I will use.")
    }

    var noteCount: Int { skills.notes.notes.count }
    var jobCount: Int { skills.jobs.entries().count }
    var awakenings: Int { me.boots }
}
