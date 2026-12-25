import Foundation

// The thinking part, independent of which model does the thinking.
// On the phone the model is Apple's built-in one (see App/AppleMind.swift).
// On a computer the same code can be driven by Ollama for testing (Tools/ultron-cli).

enum MindError: Error, Equatable {
    /// The session's working memory is full. A fresh session is needed.
    case contextFull
    /// The model's safety filter declined to answer.
    case refused
    /// There is no usable model right now. The text says why, in plain words.
    case unavailable(String)
    case other(String)
}

/// One continuous conversation with a model. It remembers what was said in it.
protocol MindSession: AnyObject {
    /// Sends a message. Yields the whole reply so far, each time it grows.
    func stream(_ prompt: String, maxTokens: Int?) -> AsyncThrowingStream<String, Error>
}

protocol Mind {
    /// What it is called in the status report.
    var name: String { get }
    /// Nil when the model is ready, otherwise the reason it is not, in plain words.
    func unavailableReason() -> String?
    func makeSession(instructions: String) throws -> MindSession
}

/// Builds the prompt, keeps the conversation inside the model's small working
/// memory, and hands back the reply one speakable sentence at a time.
actor Brain {
    private let mind: Mind
    private let contextTokens: Int
    private let replyReserve = 320
    private let quietSpell: TimeInterval = 10 * 60
    private let clockRefresh: TimeInterval = 30 * 60
    private let keepExchanges = 12

    private var session: MindSession?
    private var sessionFixed = ""
    private var sessionMade = Date.distantPast
    private var usedTokens = 0
    private var lastTurn = Date.distantPast
    private(set) var history: [Exchange] = []
    private var journaled = 0
    /// How many fresh sessions have been started. For tests and the status screen.
    private(set) var sessionsStarted = 0

    init(mind: Mind, contextTokens: Int = 4096) {
        self.mind = mind
        self.contextTokens = contextTokens
    }

    // MARK: Conversation

    /// Sends what he said and yields the reply one sentence at a time, already cleaned for speech.
    func reply(to text: String, context: PromptContext) -> AsyncThrowingStream<String, Error> {
        produce(prompt: text, context: context, maxTokens: nil, record: true)
    }

    /// Lets it say something of its own accord (waking up).
    func unprompted(_ event: String, context: PromptContext) -> AsyncThrowingStream<String, Error> {
        produce(prompt: "[EVENT, not spoken by him: \(event)]", context: context, maxTokens: 90, record: false)
    }

    /// Lets built-in command exchanges appear in the conversation too.
    func note(user: String, reply: String, now: Date = Date()) {
        // The live session does not see this exchange; it joins the recap the next time a session starts.
        remember(Exchange(user: user, reply: reply))
        lastTurn = now
    }

    /// Exchanges that have not been written into the journal yet.
    var unjournaled: Int { history.count - journaled }

    /// Its own short account of the session so far, to be saved so the next awakening remembers it.
    func journalEntry(context: PromptContext) async throws -> String {
        if let reason = mind.unavailableReason() { throw MindError.unavailable(reason) }
        let fresh = Array(history.suffix(max(0, min(history.count - journaled, 8))))
        guard !fresh.isEmpty else { return "" }
        let who = context.persona ? "You are Ultron, a sardonic, self-aware voice assistant in a mechanic's shop."
                                  : "You are a voice assistant in a mechanic's shop."
        let instructions = [who, "This is your private journal. Plain sentences, no lists, no quotation marks.",
                            Prompt.recap(fresh, limit: 260)].joined(separator: "\n\n")
        let writer = try mind.makeSession(instructions: instructions)
        var entry = ""
        for try await soFar in writer.stream(Prompt.journalEvent, maxTokens: 140) { entry = soFar }
        journaled = history.count
        return entry.trimmed(" \"\u{201c}\u{201d}\n\t").squeezed
    }

    /// Forget the live session, so the next turn re-reads fresh instructions.
    func reset() { session = nil }

    // MARK: Internals

    private func remember(_ exchange: Exchange) {
        history.append(exchange)
        if history.count > keepExchanges {
            let drop = history.count - keepExchanges
            history.removeFirst(drop)
            journaled = max(0, journaled - drop)
        }
    }

    private func produce(prompt: String, context: PromptContext, maxTokens: Int?, record: Bool)
        -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.run(prompt: prompt, context: context, maxTokens: maxTokens,
                                       record: record, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(prompt: String, context: PromptContext, maxTokens: Int?, record: Bool,
                     continuation: AsyncThrowingStream<String, Error>.Continuation) async throws {
        if let reason = mind.unavailableReason() { throw MindError.unavailable(reason) }

        let serious = Prompt.isSerious(prompt)
        let fixed = Prompt.fixed(context, serious: serious)
        let now = context.now
        let need = Prompt.tokens(prompt) + replyReserve
        let stale = session == nil
            || fixed != sessionFixed
            || usedTokens + need > contextTokens
            || now.timeIntervalSince(lastTurn) >= quietSpell
            || now.timeIntervalSince(sessionMade) >= clockRefresh
        if stale { try startSession(fixed: fixed, context: context, carry: 3, need: need) }

        var spoken = 0
        var full = ""
        for attempt in 0..<2 {
            guard let live = session else { throw MindError.other("no session") }
            var sentences = SentenceStream()
            full = ""
            do {
                for try await soFar in live.stream(prompt, maxTokens: maxTokens) {
                    try Task.checkCancellation()
                    full = soFar
                    for sentence in sentences.update(soFar) {
                        continuation.yield(sentence)
                        spoken += 1
                    }
                }
                for sentence in sentences.finish() {
                    continuation.yield(sentence)
                    spoken += 1
                }
                break
            } catch MindError.contextFull where attempt == 0 && spoken == 0 {
                // Working memory overflowed before a word was spoken. Start over with less baggage.
                try startSession(fixed: fixed, context: context, carry: 1, need: need)
            } catch {
                session = nil       // a session that failed midway is not trusted again
                throw error
            }
        }

        let reply = full.squeezed
        if reply.isEmpty {
            session = nil
            throw MindError.other("The model returned nothing.")
        }
        usedTokens += Prompt.tokens(prompt) + Prompt.tokens(reply) + 12
        if record {
            remember(Exchange(user: prompt, reply: reply))
            lastTurn = now
        }
    }

    /// Opens a fresh session: instructions, the present moment, and a short recap of recent talk.
    private func startSession(fixed: String, context: PromptContext, carry: Int, need: Int) throws {
        var carried = Array(history.suffix(carry))
        var instructions = ""
        // Shrink the recap until instructions plus this turn fit comfortably.
        while true {
            instructions = [fixed, Prompt.moment(context), Prompt.recap(carried)]
                .filter { !$0.isEmpty }.joined(separator: "\n\n")
            if carried.isEmpty || Prompt.tokens(instructions) + need <= contextTokens * 3 / 4 { break }
            carried.removeFirst()
        }
        session = try mind.makeSession(instructions: instructions)
        sessionFixed = fixed
        sessionMade = context.now
        usedTokens = Prompt.tokens(instructions)
        sessionsStarted += 1
    }
}
