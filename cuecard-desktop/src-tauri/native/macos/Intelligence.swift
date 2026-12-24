import Foundation
import FoundationModels

/// Apple Intelligence on the Mac: Suggestions AI in the editor and Help AI,
/// with the on-device model. Nothing it reads leaves this Mac.
///
/// The suggestions are the iPhone app's own: `ScriptSuggester` and the
/// script rules it checks against are compiled in from the iOS sources.
///
/// Events, through `emit`:
/// - `{"type": "suggestions", "id": …, "items": [{kind, location, length, original, replacement}]}`,
///   each passage's as the model finishes it. Locations and lengths count
///   UTF-16 units, as JavaScript strings do.
/// - `{"type": "suggestions-done", "id": …, "error"?: "…"}`
/// - `{"type": "answer", "id": …, "text": "…"}`: the answer so far, whole each time.
/// - `{"type": "answer-done", "id": …, "error"?: "…", "tooLong"?: true}`
@MainActor
enum Intelligence {
    private static var running: [String: Task<Void, Never>] = [:]

    /// What the on-device model can do here, whatever the switches in Settings say.
    nonisolated static func availability() -> [String: Any] {
        guard #available(macOS 26.0, *) else { return ["status": "unsupported"] }
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return ["status": "available", "contextSize": model.contextSize]
        case .unavailable(.appleIntelligenceNotEnabled):
            return ["status": "unavailable",
                    "reason": "Turn on Apple Intelligence in System Settings to use this."]
        case .unavailable(.modelNotReady):
            return ["status": "unavailable",
                    "reason": "Apple Intelligence is still getting ready on this Mac. Try again in a little while."]
        case .unavailable:
            return ["status": "unsupported"]
        }
    }

    static func cancel(id: String) {
        running.removeValue(forKey: id)?.cancel()
    }

    // MARK: Suggestions AI

    static func suggest(id: String, script: String, cardLimit: Int?) {
        cancel(id: id)
        guard #available(macOS 26.0, *) else {
            emit(["type": "suggestions-done", "id": id, "error": "Suggestions need macOS 26 or later."])
            return
        }
        running[id] = Task { @MainActor in
            do {
                for try await found in ScriptSuggester.suggestions(for: script, cardLimit: cardLimit) {
                    emit(["type": "suggestions", "id": id, "items": found.map(item)])
                }
                if !Task.isCancelled {
                    emit(["type": "suggestions-done", "id": id, "scriptLanguage": SpeechListener.languageCode(of: script)])
                }
            } catch is CancellationError {
                // Stopped on purpose: nobody is waiting to hear.
            } catch {
                emit(["type": "suggestions-done", "id": id, "error": ScriptSuggester.message(for: error), "detail": detail(of: error)])
            }
            running.removeValue(forKey: id)
        }
    }

    private static func item(_ suggestion: ScriptSuggestion) -> [String: Any] {
        [
            "kind": suggestion.kind.analyticsName,
            "location": suggestion.range.location,
            "length": suggestion.range.length,
            "original": suggestion.original,
            "replacement": suggestion.replacement,
        ]
    }

    // MARK: Help AI

    /// Answer `question` from the help in `instructions`, streaming the
    /// answer as it's written. Instructions too long for the model's context
    /// come back as `tooLong`, for the window to send fewer of help's sections.
    static func answer(id: String, instructions: String, question: String) {
        cancel(id: id)
        guard #available(macOS 26.0, *) else {
            emit(["type": "answer-done", "id": id, "error": "Help AI needs macOS 26 or later."])
            return
        }
        running[id] = Task { @MainActor in
            do {
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
                for try await snapshot in session.streamResponse(to: question) {
                    emit(["type": "answer", "id": id, "text": snapshot.content])
                }
                if !Task.isCancelled { emit(["type": "answer-done", "id": id]) }
            } catch is CancellationError {
            } catch let error as LanguageModelSession.GenerationError {
                if case .exceededContextWindowSize = error {
                    emit(["type": "answer-done", "id": id, "tooLong": true])
                } else {
                    emit(["type": "answer-done", "id": id, "error": message(for: error), "detail": detail(of: error)])
                }
            } catch {
                emit(["type": "answer-done", "id": id,
                      "error": "No answer could be found right now. Try again in a little while.", "detail": detail(of: error)])
            }
            running.removeValue(forKey: id)
        }
    }

    /// An error's domain and code, for a report.
    private static func detail(of error: Error) -> String {
        "\((error as NSError).domain) \((error as NSError).code)"
    }

    @available(macOS 26.0, *)
    private static func message(for error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .unsupportedLanguageOrLocale:
            return "Questions in this language can't be answered yet."
        case .guardrailViolation, .refusal:
            return "That question couldn't be answered. Try asking it another way."
        default:
            return "No answer could be found right now. Try again in a little while."
        }
    }
}
