//! What the window asks of the computer itself: speech recognition for
//! Voice Control, and the on-device model for Suggestions AI and Help AI.
//!
//! - macOS: Apple's Speech framework and Apple Intelligence, through the
//!   Swift in `native/macos` (built by `build.rs`). Nothing leaves the Mac.
//! - Windows: Windows speech recognition (see `voice_windows`). Windows has no
//!   on-device model every PC can use, so the AI features that need one stay
//!   out of the Windows app.
//!
//! Results come back to the window as `native-event`s, one JSON object each,
//! the same shape on both: `{"type": "voice", "status": …}`,
//! `{"type": "voice-words", "words": […]}`, and for the model `suggestions`,
//! `suggestions-done`, `answer` and `answer-done`.

use once_cell::sync::OnceCell;
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter};

static APP: OnceCell<AppHandle> = OnceCell::new();

/// Send an event to the window.
pub fn emit_event(event: Value) {
    if let Some(app) = APP.get() {
        let _ = app.emit("native-event", event);
    }
}

pub fn init(app: &AppHandle) {
    let _ = APP.set(app.clone());
    #[cfg(target_os = "macos")]
    unsafe {
        mac::cc_init(mac::on_event)
    };
}

#[cfg(target_os = "macos")]
mod mac {
    use std::ffi::{c_char, CStr, CString};

    extern "C" {
        pub fn cc_init(callback: extern "C" fn(*const c_char));
        pub fn cc_free(pointer: *mut c_char);
        pub fn cc_voice_start(text: *const c_char);
        pub fn cc_voice_stop();
        pub fn cc_ai_availability() -> *mut c_char;
        pub fn cc_support_details() -> *mut c_char;
        pub fn cc_suggestions_start(id: *const c_char, script: *const c_char, card_limit: i32);
        pub fn cc_help_answer(id: *const c_char, instructions: *const c_char, question: *const c_char);
        pub fn cc_ai_cancel(id: *const c_char);
        pub fn cc_share(path: *const c_char, text: *const c_char, x: f64, y: f64, width: f64, height: f64);
        pub fn cc_request_review();
    }

    /// Each event from Swift, a line of JSON, passed on to the window.
    pub extern "C" fn on_event(json: *const c_char) {
        if json.is_null() {
            return;
        }
        let text = unsafe { CStr::from_ptr(json) }.to_string_lossy();
        if let Ok(value) = serde_json::from_str(&text) {
            super::emit_event(value);
        }
    }

    /// A string for C. A NUL in the text would cut it short, so it goes.
    pub fn c(text: &str) -> CString {
        CString::new(text.replace('\0', "")).unwrap_or_default()
    }

    /// A string Swift made, read and handed back to be freed.
    pub fn take(pointer: *mut c_char) -> String {
        if pointer.is_null() {
            return String::new();
        }
        let text = unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned();
        unsafe { cc_free(pointer) };
        text
    }
}

/// What this computer can do: whether it can listen for Voice Control.
#[tauri::command]
pub fn native_capabilities() -> Value {
    json!({ "voice": cfg!(any(target_os = "macos", target_os = "windows")) })
}

/// Start listening, for `text`: the script as it's read, to pick the
/// language from and the words to listen out for.
#[tauri::command]
pub fn voice_start(text: String) {
    #[cfg(target_os = "macos")]
    {
        let text = mac::c(&text);
        unsafe { mac::cc_voice_start(text.as_ptr()) };
    }
    #[cfg(target_os = "windows")]
    crate::voice_windows::start(text);
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        let _ = text;
        emit_event(json!({ "type": "voice", "status": "unavailable", "reason": "Voice Control isn't on this computer" }));
    }
}

#[tauri::command]
pub fn voice_stop() {
    #[cfg(target_os = "macos")]
    unsafe {
        mac::cc_voice_stop()
    };
    #[cfg(target_os = "windows")]
    crate::voice_windows::stop();
}

/// Whether the on-device model can be asked: `{"status": "available"}`,
/// `{"status": "unavailable", "reason": …}`, or `{"status": "unsupported"}`.
#[tauri::command]
pub fn ai_availability() -> Value {
    #[cfg(target_os = "macos")]
    {
        let text = mac::take(unsafe { mac::cc_ai_availability() });
        serde_json::from_str(&text).unwrap_or_else(|_| json!({ "status": "unsupported" }))
    }
    #[cfg(not(target_os = "macos"))]
    json!({ "status": "unsupported" })
}

/// The Mac and what CueCard may use on it, for a support email:
/// `{"system": …, "permissions": …}`. Null elsewhere.
#[tauri::command]
pub fn support_details() -> Value {
    #[cfg(target_os = "macos")]
    {
        let text = mac::take(unsafe { mac::cc_support_details() });
        serde_json::from_str(&text).unwrap_or(Value::Null)
    }
    #[cfg(not(target_os = "macos"))]
    Value::Null
}

/// Where a control is in the window, from its top left.
#[derive(serde::Deserialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// Show the Mac's Share menu for a take, by its id, or for a file made to be
/// shared (see `files::share_file_save`), or some text, beside the control at
/// `rect`. False where there's no such menu: the window then shares by itself.
#[tauri::command]
pub fn share_items(app: AppHandle, take: Option<String>, file: Option<String>, text: Option<String>, rect: Rect) -> Result<bool, String> {
    #[cfg(target_os = "macos")]
    {
        let path = match (take, file) {
            (Some(id), _) => Some(crate::takes::path_of(&app, &id).ok_or("The take isn't there any more.")?),
            (None, Some(name)) => Some(crate::files::share_file_path(&app, &name)?),
            (None, None) => None,
        };
        let path = mac::c(&path.map(|p| p.to_string_lossy().into_owned()).unwrap_or_default());
        let text = mac::c(&text.unwrap_or_default());
        unsafe { mac::cc_share(path.as_ptr(), text.as_ptr(), rect.x, rect.y, rect.width, rect.height) };
        Ok(true)
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (app, take, file, text, rect.x, rect.y, rect.width, rect.height);
        Ok(false)
    }
}

/// Ask for an App Store review, where the app is from there.
#[tauri::command]
pub fn request_review() {
    #[cfg(target_os = "macos")]
    unsafe {
        mac::cc_request_review()
    };
}

/// Read `script` for suggestions, under `id`. `card_limit` is the characters
/// a card holds, for a deck.
#[tauri::command]
pub fn suggestions_start(id: String, script: String, card_limit: Option<i32>) {
    #[cfg(target_os = "macos")]
    {
        let (id, script) = (mac::c(&id), mac::c(&script));
        unsafe { mac::cc_suggestions_start(id.as_ptr(), script.as_ptr(), card_limit.unwrap_or(0)) };
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (script, card_limit);
        emit_event(json!({ "type": "suggestions-done", "id": id, "error": "Suggestions AI isn't on this computer." }));
    }
}

/// Answer `question` from the help in `instructions`, under `id`.
#[tauri::command]
pub fn ai_answer(id: String, instructions: String, question: String) {
    #[cfg(target_os = "macos")]
    {
        let (id, instructions, question) = (mac::c(&id), mac::c(&instructions), mac::c(&question));
        unsafe { mac::cc_help_answer(id.as_ptr(), instructions.as_ptr(), question.as_ptr()) };
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (instructions, question);
        emit_event(json!({ "type": "answer-done", "id": id, "error": "Help AI isn't on this computer." }));
    }
}

/// Stop whatever is running under `id`.
#[tauri::command]
pub fn ai_cancel(id: String) {
    #[cfg(target_os = "macos")]
    {
        let id = mac::c(&id);
        unsafe { mac::cc_ai_cancel(id.as_ptr()) };
    }
    #[cfg(not(target_os = "macos"))]
    let _ = id;
}
