import AVFoundation
import Foundation
import Speech

// The C interface the Rust side calls. Everything that comes back later —
// words heard, suggestions found, an answer as it's written — goes through
// one callback as a line of JSON, which Rust hands to the window as an event.

public typealias CCEventCallback = @convention(c) (UnsafePointer<CChar>) -> Void

private let callbackLock = NSLock()
nonisolated(unsafe) private var eventCallback: CCEventCallback?

/// Send an event to the window.
func emit(_ event: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: event),
          let json = String(data: data, encoding: .utf8) else { return }
    let callback = callbackLock.withLock { eventCallback }
    json.withCString { callback?($0) }
}

/// A string for Rust to own, handed back through `cc_free`.
private func owned(_ string: String) -> UnsafeMutablePointer<CChar> {
    strdup(string)
}

private func json(_ value: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value),
          let string = String(data: data, encoding: .utf8) else { return "{}" }
    return string
}

@_cdecl("cc_init")
public func cc_init(_ callback: CCEventCallback) {
    callbackLock.withLock { eventCallback = callback }
}

@_cdecl("cc_free")
public func cc_free(_ pointer: UnsafeMutablePointer<CChar>?) {
    free(pointer)
}

// MARK: Voice Control

@_cdecl("cc_voice_start")
public func cc_voice_start(_ text: UnsafePointer<CChar>) {
    let script = String(cString: text)
    Task { @MainActor in await SpeechListener.shared.start(text: script) }
}

@_cdecl("cc_voice_stop")
public func cc_voice_stop() {
    Task { @MainActor in SpeechListener.shared.stop() }
}

// MARK: Apple Intelligence

/// What the on-device model can do here, as JSON: `status` is available,
/// unavailable (with a `reason` the reader can act on) or unsupported.
@_cdecl("cc_ai_availability")
public func cc_ai_availability() -> UnsafeMutablePointer<CChar> {
    owned(json(Intelligence.availability()))
}

// MARK: Sharing

@_cdecl("cc_share")
public func cc_share(_ path: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>,
                     _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
    let path = String(cString: path)
    let text = String(cString: text)
    let rect = CGRect(x: x, y: y, width: width, height: height)
    Task { @MainActor in
        Sharing.share(path: path.isEmpty ? nil : path, text: text.isEmpty ? nil : text, beside: rect)
    }
}

@_cdecl("cc_request_review")
public func cc_request_review() {
    Task { @MainActor in Sharing.requestReview() }
}

// MARK: Support

/// The Mac, and what CueCard is allowed to use on it, as JSON for a support
/// email. Always in English.
@_cdecl("cc_support_details")
public func cc_support_details() -> UnsafeMutablePointer<CChar> {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    #if arch(arm64)
    let chip = "Apple silicon"
    #else
    let chip = "Intel"
    #endif
    func state(_ media: AVMediaType) -> String {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked"
        @unknown default: "unknown"
        }
    }
    let speech = switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized: "allowed"
    case .denied: "denied"
    case .restricted: "restricted"
    case .notDetermined: "not asked"
    @unknown default: "unknown"
    }
    return owned(json([
        "system": "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) · \(chip)",
        "permissions": "Microphone \(state(.audio)) · Speech \(speech) · Camera \(state(.video))"
    ]))
}

@_cdecl("cc_suggestions_start")
public func cc_suggestions_start(_ id: UnsafePointer<CChar>, _ script: UnsafePointer<CChar>, _ cardLimit: Int32) {
    let id = String(cString: id)
    let script = String(cString: script)
    let limit = cardLimit > 0 ? Int(cardLimit) : nil
    Task { @MainActor in Intelligence.suggest(id: id, script: script, cardLimit: limit) }
}

@_cdecl("cc_help_answer")
public func cc_help_answer(_ id: UnsafePointer<CChar>, _ instructions: UnsafePointer<CChar>, _ question: UnsafePointer<CChar>) {
    let id = String(cString: id)
    let instructions = String(cString: instructions)
    let question = String(cString: question)
    Task { @MainActor in Intelligence.answer(id: id, instructions: instructions, question: question) }
}

@_cdecl("cc_ai_cancel")
public func cc_ai_cancel(_ id: UnsafePointer<CChar>) {
    let id = String(cString: id)
    Task { @MainActor in Intelligence.cancel(id: id) }
}
