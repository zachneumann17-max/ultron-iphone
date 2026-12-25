// A typed version of Ultron for a computer. It is not part of the iPhone app.
//
// It runs the same commands, prompt and conversation code as the phone, but thinks
// with a model served by Ollama (https://ollama.com) instead of Apple's built-in one.
// Use it to try wording changes in Core/Sources/UltronCore/Prompt.swift without a phone:
//
//     swift run ultron-cli                       (type to it; blank line or "power down" to quit)
//     swift run ultron-cli --model llama3.2:3b --data ./cli-data
//     swift run ultron-cli --show-prompt         (print the instructions and their size, then quit)

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import UltronCore   // the shared code keeps its types internal; debug builds may still reach them

final class OllamaSession: NSObject, MindSession, URLSessionDataDelegate {
    private let model: String
    private let host: String
    private let limit: Int
    private var messages: [[String: String]]
    private var lastTotal = 0
    private var continuation: AsyncThrowingStream<String, Error>.Continuation?
    private var buffer = Data()
    private var reply = ""
    var lastPromptTokens = 0

    init(model: String, host: String, instructions: String, limit: Int) {
        self.model = model
        self.host = host
        self.limit = limit
        messages = [["role": "system", "content": instructions]]
    }

    func stream(_ prompt: String, maxTokens: Int?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            // Behave like the phone: refuse once the working memory would overflow.
            if self.lastTotal + prompt.count / 3 + 300 > self.limit {
                continuation.finish(throwing: MindError.contextFull)
                return
            }
            self.messages.append(["role": "user", "content": prompt])
            self.continuation = continuation
            self.buffer = Data()
            self.reply = ""
            var request = URLRequest(url: URL(string: self.host + "/api/chat")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 600
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": self.model, "messages": self.messages, "stream": true, "keep_alive": "30m",
                "options": ["temperature": 0.8, "num_predict": maxTokens ?? 260, "num_ctx": self.limit],
            ]
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if let error = object["error"] as? String {
                continuation?.finish(throwing: MindError.other(error))
                continuation = nil
                return
            }
            if let message = object["message"] as? [String: Any], let piece = message["content"] as? String, !piece.isEmpty {
                reply += piece
                continuation?.yield(reply)
            }
            if object["done"] as? Bool == true {
                lastPromptTokens = object["prompt_eval_count"] as? Int ?? 0
                lastTotal = lastPromptTokens + (object["eval_count"] as? Int ?? 0)
                messages.append(["role": "assistant", "content": reply])
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.finish(throwing: MindError.other(error.localizedDescription))
        } else {
            continuation?.finish()
        }
        continuation = nil
        session.finishTasksAndInvalidate()
    }
}

final class OllamaMind: Mind {
    let model: String
    let host: String
    let limit: Int
    var sessions: [OllamaSession] = []
    var name: String { model }

    init(model: String, host: String, limit: Int) {
        self.model = model
        self.host = host
        self.limit = limit
    }

    func unavailableReason() -> String? { nil }

    func makeSession(instructions: String) throws -> MindSession {
        let session = OllamaSession(model: model, host: host, instructions: instructions, limit: limit)
        sessions.append(session)
        return session
    }
}

func argument(_ name: String, default fallback: String) -> String {
    let all = CommandLine.arguments
    if let index = all.firstIndex(of: name), index + 1 < all.count { return all[index + 1] }
    return fallback
}

let modelName = argument("--model", default: "llama3.2:3b")
let host = argument("--host", default: "http://localhost:11434")
let folder = URL(fileURLWithPath: argument("--data", default: "cli-data"))
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

let mode = Mode()
let mind = OllamaMind(model: modelName, host: host, limit: 4096)
let me = SelfModel(folder: folder, modelName: "a small test model called \(modelName)", voiceName: "no voice, only text")
let skills = Skills(mode: mode, notes: NoteStore(folder: folder), jobs: DatedLog(folder: folder, name: "joblog.md"),
                    timers: TimerBook(folder: folder), me: me)
let brain = Brain(mind: mind, contextTokens: 4096)

func context() -> PromptContext {
    var c = PromptContext()
    c.persona = mode.persona
    c.attitude = mode.attitude
    c.notes = skills.notes.notes
    c.selfFacts = me.settledFacts(notes: skills.notes.notes.count, jobsToday: skills.jobs.count(on: Date()),
                                  jobsTotal: skills.jobs.entries().count)
    c.movingFacts = me.movingFacts()
    c.journal = me.journalLines()
    return c
}

if CommandLine.arguments.contains("--show-prompt") {
    let text = [Prompt.fixed(context(), serious: false), Prompt.moment(context())].joined(separator: "\n\n")
    print(text)
    print("\n[\(text.count) characters, about \(text.count / 4) tokens]")
    exit(0)
}

print("Ultron (typed test version, thinking with \(modelName)). Blank line to quit.")
while true {
    print("\nYou: ", terminator: "")
    guard let line = readLine(), !line.trimmingCharacters(in: .whitespaces).isEmpty else { break }
    for due in skills.timers.popDue() { print("Ultron: \(skills.timerFinishedLine(due.label))") }

    if let reply = skills.handle(line) {
        if !reply.say.isEmpty {
            print("Ultron: \(reply.say)")
            skills.lastSpoken = reply.say
            await brain.note(user: line, reply: reply.say)
            me.exchange()
        }
        if reply.exit { break }
        continue
    }

    let began = Date()
    var first: TimeInterval?
    var spoken: [String] = []
    do {
        print("Ultron: ", terminator: "")
        for try await sentence in await brain.reply(to: line, context: context()) {
            if first == nil { first = Date().timeIntervalSince(began) }
            print(sentence, terminator: " ")
            fflush(stdout)
            spoken.append(sentence)
        }
        print("")
        skills.lastSpoken = spoken.joined(separator: " ")
        me.exchange()
        let tokens = mind.sessions.last?.lastPromptTokens ?? 0
        let started = await brain.sessionsStarted
        print(String(format: "  [first sentence %.1f s, total %.1f s, prompt %d tokens, session %d%@]",
                     first ?? 0, Date().timeIntervalSince(began), tokens, started,
                     Prompt.isSerious(line) ? ", answered plainly: safety topic" : ""))
    } catch {
        print("\n  [error: \(error)]")
    }
}

if await brain.unjournaled >= 2 {
    do {
        let entry = try await brain.journalEntry(context: context())
        if !entry.isEmpty {
            me.journal.add(entry)
            print("\n[journal] \(entry)")
        }
    } catch {
        print("\n[journal skipped: \(error)]")
    }
}
