//! Voice Control on Windows: Windows speech recognition, listening in the
//! language set for speech in Windows Settings, passing on the words it
//! hears as `voice-words` events the same way the Mac does.
//!
//! Dictation in Windows needs Online speech recognition turned on in Windows
//! Settings › Privacy & security › Speech. Without it, the reader is told so.

use crate::native::emit_event;
use once_cell::sync::Lazy;
use parking_lot::Mutex;
use serde_json::json;
use windows::core::{HRESULT, HSTRING};
use windows::Foundation::{TimeSpan, TypedEventHandler};
use windows::Media::SpeechRecognition::{
    SpeechContinuousRecognitionCompletedEventArgs, SpeechContinuousRecognitionResultGeneratedEventArgs,
    SpeechContinuousRecognitionSession, SpeechRecognitionHypothesisGeneratedEventArgs,
    SpeechRecognitionResultStatus, SpeechRecognitionScenario, SpeechRecognitionTopicConstraint, SpeechRecognizer,
};
use windows::Win32::System::WinRT::{RoInitialize, RO_INIT_MULTITHREADED};

/// The recognizer while listening, and a count bumped on every start and
/// stop, so a start that finishes after a stop gives itself up.
static STATE: Lazy<Mutex<(Option<SpeechRecognizer>, u64)>> = Lazy::new(|| Mutex::new((None, 0)));

/// Windows won't dictate until Online speech recognition is allowed.
const PRIVACY_POLICY_NOT_ACCEPTED: HRESULT = HRESULT(0x80045509_u32 as i32);
const ACCESS_DENIED: HRESULT = HRESULT(0x80070005_u32 as i32);

/// Long enough never to stop on its own during a talk.
const SILENCE_TIMEOUT: TimeSpan = TimeSpan { Duration: 4 * 60 * 60 * 10_000_000 };

pub fn start(_text: String) {
    let generation = {
        let mut state = STATE.lock();
        if state.0.is_some() {
            return;
        }
        state.1 += 1;
        state.1
    };
    // Starting waits on Windows; the window's thread doesn't.
    std::thread::spawn(move || {
        unsafe {
            let _ = RoInitialize(RO_INIT_MULTITHREADED);
        }
        match listen() {
            Ok(recognizer) => {
                let mut state = STATE.lock();
                if state.1 != generation {
                    // Stopped while starting.
                    drop(state);
                    finish(recognizer);
                    return;
                }
                state.0 = Some(recognizer);
                drop(state);
                emit_event(json!({ "type": "voice", "status": "listening" }));
            }
            Err(error) => emit_event(json!({
                "type": "voice",
                "status": "unavailable",
                "reason": reason(error.code()),
                "denied": denied(error.code()),
                "detail": format!("{:#010x}", error.code().0),
            })),
        }
    });
}

pub fn stop() {
    let recognizer = {
        let mut state = STATE.lock();
        state.1 += 1;
        state.0.take()
    };
    if let Some(recognizer) = recognizer {
        std::thread::spawn(move || {
            unsafe {
                let _ = RoInitialize(RO_INIT_MULTITHREADED);
            }
            finish(recognizer);
            emit_event(json!({ "type": "voice", "status": "idle" }));
        });
    }
}

fn finish(recognizer: SpeechRecognizer) {
    if let Ok(session) = recognizer.ContinuousRecognitionSession() {
        if let Ok(stopping) = session.StopAsync() {
            let _ = stopping.get();
        }
    }
    let _ = recognizer.Close();
}

fn unavailable(reason: &str) {
    emit_event(json!({ "type": "voice", "status": "unavailable", "reason": reason }));
}

/// It had been listening until now, so the teleprompter says how to carry on.
fn stopped(reason: &str) {
    emit_event(json!({ "type": "voice", "status": "unavailable", "reason": reason, "stopped": true }));
}

fn reason(code: HRESULT) -> &'static str {
    match code {
        PRIVACY_POLICY_NOT_ACCEPTED => {
            "Turn on Online speech recognition in Windows Settings › Privacy & security › Speech"
        }
        ACCESS_DENIED => "Allow microphone access in Windows Settings › Privacy & security › Microphone",
        _ => "Speech recognition couldn't start",
    }
}

/// What Windows Settings doesn't allow, if that's why, as the Mac names it.
fn denied(code: HRESULT) -> Option<&'static str> {
    match code {
        PRIVACY_POLICY_NOT_ACCEPTED => Some("speech"),
        ACCESS_DENIED => Some("microphone"),
        _ => None,
    }
}

/// The words in what's been recognized, as the Mac sends them.
fn emit_words(text: &HSTRING) {
    let words: Vec<String> = text.to_string_lossy().split_whitespace().map(str::to_string).collect();
    if !words.is_empty() {
        emit_event(json!({ "type": "voice-words", "words": words }));
    }
}

fn listen() -> windows::core::Result<SpeechRecognizer> {
    let recognizer = SpeechRecognizer::new()?;
    let dictation =
        SpeechRecognitionTopicConstraint::Create(SpeechRecognitionScenario::Dictation, &HSTRING::from("dictation"))?;
    recognizer.Constraints()?.Append(&dictation)?;
    let compiled = recognizer.CompileConstraintsAsync()?.get()?;
    if compiled.Status()? != SpeechRecognitionResultStatus::Success {
        return Err(windows::core::Error::from(status_error(compiled.Status()?)));
    }

    let session: SpeechContinuousRecognitionSession = recognizer.ContinuousRecognitionSession()?;
    session.SetAutoStopSilenceTimeout(SILENCE_TIMEOUT)?;

    // The utterance so far, as it's heard...
    recognizer.HypothesisGenerated(&TypedEventHandler::new(
        |_, args: &Option<SpeechRecognitionHypothesisGeneratedEventArgs>| {
            if let Some(args) = args {
                emit_words(&args.Hypothesis()?.Text()?);
            }
            Ok(())
        },
    ))?;
    // ...and all of it once it's over. The next starts a new list.
    session.ResultGenerated(&TypedEventHandler::new(
        |_, args: &Option<SpeechContinuousRecognitionResultGeneratedEventArgs>| {
            if let Some(args) = args {
                emit_words(&args.Result()?.Text()?);
            }
            Ok(())
        },
    ))?;
    // Stopped by Windows rather than by the reader: the microphone went, or
    // the network did, for online dictation.
    session.Completed(&TypedEventHandler::new(
        |_, args: &Option<SpeechContinuousRecognitionCompletedEventArgs>| {
            let status = args.as_ref().map(|a| a.Status()).transpose()?;
            let was_listening = STATE.lock().0.take().is_some();
            if was_listening {
                match status {
                    Some(SpeechRecognitionResultStatus::Success) | None => {
                        emit_event(json!({ "type": "voice", "status": "idle" }))
                    }
                    Some(SpeechRecognitionResultStatus::MicrophoneUnavailable) => {
                        stopped("The microphone stopped")
                    }
                    Some(SpeechRecognitionResultStatus::NetworkFailure) => {
                        unavailable("Speech recognition needs the internet on Windows")
                    }
                    Some(_) => stopped("Listening stopped"),
                }
            }
            Ok(())
        },
    ))?;

    session.StartAsync()?.get()?;
    Ok(recognizer)
}

/// A compile failure as an error, for the reason it gives the reader.
fn status_error(status: SpeechRecognitionResultStatus) -> HRESULT {
    match status {
        SpeechRecognitionResultStatus::MicrophoneUnavailable => ACCESS_DENIED,
        _ => PRIVACY_POLICY_NOT_ACCEPTED,
    }
}
