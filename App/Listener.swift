import AVFoundation
import Speech

/// Ultron's ears.
///
/// While the app is open, the phone's own speech recognizer (on the device, no
/// internet) writes down what it hears. In wake mode this looks for "Hey Ultron"
/// in that text. Once heard, it keeps listening until he stops talking, then hands
/// the request over. iOS only allows this while the app is on screen.
///
/// Everything here runs on the main thread except the audio tap.
final class Listener: NSObject {
    enum Mode { case off, wake, command }

    // Callbacks, all delivered on the main thread.
    var onWake: (() -> Void)?
    var onHeard: ((String) -> Void)?
    var onCommand: ((String) -> Void)?
    var onGaveUp: (() -> Void)?
    var onProblem: ((String) -> Void)?

    /// Also wake on "Ultron" with no "hey" in front.
    var nameAlone = false
    /// Seconds of quiet that end his sentence.
    var endSilence: TimeInterval = 1.5
    /// Seconds to wait for him to start talking after the wake phrase.
    var startTimeout: TimeInterval = 7
    /// Longest single request.
    var maxSeconds: TimeInterval = 30

    private(set) var mode: Mode = .off

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var tapInstalled = false

    // The audio tap runs on another thread, so the request it feeds is guarded.
    private let lock = NSLock()
    private var liveRequest: SFSpeechAudioBufferRecognitionRequest?

    private var transcript = ""
    private var lastChange = Date()
    private var modeSince = Date()
    private var taskSince = Date()
    private var fromWake = false
    private var wakeWord = 0
    private var commandTimeout: TimeInterval = 7
    private var quickFailures = 0
    private var ticker: Timer?
    private var routeObserver: NSObjectProtocol?

    override init() {
        super.init()
        routeObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in
            self?.engineChanged()
        }
    }

    // MARK: Control

    /// Wait for "Hey Ultron".
    func waitForWake() {
        guard ready() else { return }
        mode = .wake
        fromWake = false
        modeSince = Date()
        beginTask()
    }

    /// Listen for a request right now, with no wake phrase (the button, or a follow-up).
    func listenNow(timeout: TimeInterval? = nil) {
        guard ready() else { return }
        mode = .command
        fromWake = false
        modeSince = Date()
        commandTimeout = timeout ?? startTimeout
        beginTask()
    }

    /// Stop recognizing (while Ultron speaks, or while asleep). The microphone stays ready.
    func pause() {
        mode = .off
        endTask()
    }

    /// Stop everything, including the microphone (app left the screen).
    func shutDown() {
        pause()
        ticker?.invalidate()
        ticker = nil
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    // MARK: Setup

    private func ready() -> Bool {
        guard let recognizer, recognizer.isAvailable else {
            onProblem?("Speech recognition is not available right now.")
            return false
        }
        guard startEngine() else { return false }
        if ticker == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        }
        return true
    }

    private func startEngine() -> Bool {
        if engine.isRunning { return true }
        let input = engine.inputNode
        if tapInstalled {
            input.removeTap(onBus: 0)
            tapInstalled = false
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onProblem?("The microphone is not available. Check that Ultron is allowed to use it in Settings.")
            return false
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            let request = self.liveRequest
            self.lock.unlock()
            request?.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
            return true
        } catch {
            onProblem?("The microphone would not start: \(error.localizedDescription)")
            return false
        }
    }

    private func engineChanged() {
        // Headphones plugged in, Bluetooth connected, a call ended: the audio route changed
        // and the engine stopped itself. Start it again and carry on in the same mode.
        let wanted = mode
        guard wanted != .off else { return }
        endTask()
        if engine.isRunning { engine.stop() }
        switch wanted {
        case .wake: waitForWake()
        case .command: listenNow(timeout: commandTimeout)
        case .off: break
        }
    }

    // MARK: Recognition

    private func setRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        liveRequest = request
        lock.unlock()
    }

    private func beginTask() {
        endTask()
        guard let recognizer else { return }
        generation += 1
        let mine = generation

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.contextualStrings = Wake.vocabulary
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            // Keep his voice on the phone. Also lifts the one-minute limit of server recognition.
            request.requiresOnDeviceRecognition = true
        }

        transcript = ""
        taskSince = Date()
        lastChange = Date()
        setRequest(request)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failure = error?.localizedDescription
            DispatchQueue.main.async {
                self?.received(text: text, final: final, failure: failure, generation: mine)
            }
        }
    }

    private func endTask() {
        generation += 1
        setRequest(nil)
        task?.cancel()
        task = nil
    }

    private func received(text: String?, final: Bool, failure: String?, generation: Int) {
        guard generation == self.generation, mode != .off else { return }

        if let text, text != transcript {
            transcript = text
            lastChange = Date()
            quickFailures = 0
            evaluate()
            if mode == .off { return }
        }

        guard final || failure != nil else { return }

        // The recognizer closed this stretch (it does so after a pause, or after about a minute).
        if mode == .command {
            let request = currentRequest()
            if !request.isEmpty {
                deliver(request)
                return
            }
        }
        if failure != nil && Date().timeIntervalSince(taskSince) < 1.0 {
            quickFailures += 1
            if quickFailures >= 6 {
                let why = failure ?? "unknown reason"
                pause()
                onProblem?("Speech recognition keeps failing: \(why)")
                return
            }
            // Back off briefly instead of spinning.
            let wanted = self.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard wanted == self.generation, self.mode != .off else { return }
                self.restartKeepingMode()
            }
            return
        }
        restartKeepingMode()
    }

    private func restartKeepingMode() {
        // A fresh stretch has no wake phrase in it: whatever comes next is the request itself.
        if mode == .command { fromWake = false }
        beginTask()
    }

    private func evaluate() {
        switch mode {
        case .wake:
            guard let hit = Wake.find(in: transcript, nameAlone: nameAlone) else { return }
            mode = .command
            fromWake = true
            wakeWord = hit.nextWord
            modeSince = Date()
            commandTimeout = startTimeout
            onWake?()
            onHeard?(hit.remainder)
        case .command:
            onHeard?(currentRequest())
        case .off:
            break
        }
    }

    /// What he has asked so far, without the wake phrase.
    private func currentRequest() -> String {
        guard fromWake else { return transcript.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let hit = Wake.find(in: transcript, nameAlone: nameAlone) { return hit.remainder }
        // The recognizer rewrote the wake phrase into something else. Fall back to its position.
        return Wake.remainder(of: transcript, from: wakeWord)
    }

    private func deliver(_ request: String) {
        pause()
        onCommand?(request)
    }

    private func tick() {
        let now = Date()
        switch mode {
        case .off:
            break
        case .wake:
            // Start a fresh stretch now and then, during a quiet moment, so the running
            // text stays short and old shop talk is dropped.
            let quiet = now.timeIntervalSince(lastChange)
            let age = now.timeIntervalSince(taskSince)
            let long = Wake.words(transcript).count > 40
            if quiet > 2.5 && (age > 45 || long) { beginTask() }
        case .command:
            let request = currentRequest()
            let waited = now.timeIntervalSince(modeSince)
            if !request.isEmpty {
                if now.timeIntervalSince(lastChange) >= endSilence || waited >= maxSeconds { deliver(request) }
            } else if waited >= commandTimeout {
                pause()
                onGaveUp?()
            }
        }
    }
}
