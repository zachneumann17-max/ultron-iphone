import Foundation
import FoundationModels

/// Ultron's mind on the phone: the language model that Apple builds into iOS.
/// It runs entirely on the device. Nothing he says leaves the phone.
final class AppleMind: Mind {
    let name = "Apple's on-device model"

    func unavailableReason() -> String? {
        let availability = SystemLanguageModel.default.availability
        if case .available = availability { return nil }
        let detail = String(describing: availability)
        if detail.contains("appleIntelligenceNotEnabled") {
            return "Apple Intelligence is switched off. Turn it on in Settings, under Apple Intelligence and Siri."
        }
        if detail.contains("modelNotReady") {
            return "The model is still downloading. Leave the phone on Wi-Fi and power, and try again later."
        }
        if detail.contains("deviceNotEligible") {
            return "This device does not support Apple Intelligence."
        }
        return "Apple's model is unavailable. Reason: \(detail)"
    }

    func makeSession(instructions: String) throws -> MindSession {
        AppleSession(instructions: instructions)
    }

    /// Turns Apple's errors into the few kinds the rest of the app cares about.
    /// Matching on the description keeps this working if Apple renames an error case.
    static func translate(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let known = error as? MindError { return known }
        let text = (String(describing: error) + " " + String(reflecting: error)).lowercased()
        if text.contains("contextsize") || text.contains("contextwindow") || text.contains("context window")
            || text.contains("context size") {
            return MindError.contextFull
        }
        if text.contains("guardrail") || text.contains("refus") {
            return MindError.refused
        }
        if text.contains("assetsunavailable") || text.contains("modelnotready") {
            return MindError.unavailable("The model is not ready yet. Try again in a few minutes.")
        }
        return MindError.other(error.localizedDescription)
    }
}

final class AppleSession: MindSession {
    private let session: LanguageModelSession

    init(instructions: String) {
        session = LanguageModelSession(instructions: instructions)
        // Load the model now, so the first answer does not wait for it.
        session.prewarm()
    }

    func stream(_ prompt: String, maxTokens: Int?) -> AsyncThrowingStream<String, Error> {
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var options = GenerationOptions()
                    options.temperature = 0.8
                    if let maxTokens { options.maximumResponseTokens = maxTokens }
                    let response = session.streamResponse(to: prompt, options: options)
                    for try await snapshot in response {
                        // Each snapshot holds the whole reply so far.
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: AppleMind.translate(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
