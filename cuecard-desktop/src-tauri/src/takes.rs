//! Takes: the videos and sound recorded while reading a script, as on the
//! iPhone. The camera and the microphone are the window's own; what they
//! record arrives here a piece at a time and is written straight to disk, so a
//! long take never sits in memory.
//!
//! Each take is a file in the Movies folder's CueCard folder (Videos on
//! Windows), where Finder and Explorer show it like any other video. Which
//! script it belongs to, and the heart, tags and notes it's been given, are
//! kept in `takes.json` in the app's own data folder.

use crate::files::write_atomic;
use once_cell::sync::Lazy;
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use tauri::ipc::{InvokeBody, Request, Response};
use tauri::{AppHandle, Manager};

const INDEX: &str = "takes.json";
const THUMBNAILS: &str = "TakeThumbnails";

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Take {
    pub id: String,
    /// The saved script's id, or `draft-<mode>` for one not saved yet.
    pub script_id: String,
    /// The file's name in the takes folder.
    pub file: String,
    /// `video` or `audio`.
    pub kind: String,
    /// When it was recorded, in milliseconds since 1970.
    pub recorded_at: f64,
    /// How long it runs, in seconds, pauses left out.
    pub duration: f64,
    #[serde(default)]
    pub favorite: bool,
    #[serde(default)]
    pub tags: Vec<String>,
    #[serde(default)]
    pub note: String,
}

/// A take as the window gets it: with where its file is, to play it from.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TakeView {
    #[serde(flatten)]
    take: Take,
    path: String,
    size: u64,
    has_thumbnail: bool,
}

/// A take being recorded: the file it's written to, and when it started.
struct Recording {
    path: PathBuf,
    file: File,
    started: f64,
}

/// Takes being recorded, by id.
static RECORDING: Lazy<Mutex<HashMap<String, Recording>>> = Lazy::new(|| Mutex::new(HashMap::new()));
/// One change to the index at a time.
static INDEX_LOCK: Lazy<Mutex<()>> = Lazy::new(|| Mutex::new(()));

/// Where takes are kept: Movies › CueCard on a Mac, Videos › CueCard on
/// Windows, or the app's own folder if neither can be found.
pub fn takes_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let base = app
        .path()
        .video_dir()
        .or_else(|_| app.path().app_data_dir().map(|dir| dir.join("Takes")))
        .map_err(|e| format!("No folder for takes: {}", e))?;
    Ok(base.join("CueCard"))
}

fn data_dir(app: &AppHandle) -> Result<PathBuf, String> {
    app.path().app_data_dir().map_err(|e| format!("No app data folder: {}", e))
}

/// Let the window play what's in the takes folder, and nothing else.
pub fn init(app: &AppHandle) {
    if let Ok(dir) = takes_dir(app) {
        let _ = fs::create_dir_all(&dir);
        let _ = app.asset_protocol_scope().allow_directory(&dir, true);
    }
}

fn read_index(app: &AppHandle) -> Vec<Take> {
    let Ok(dir) = data_dir(app) else { return Vec::new() };
    fs::read(dir.join(INDEX))
        .ok()
        .and_then(|data| serde_json::from_slice(&data).ok())
        .unwrap_or_default()
}

fn write_index(app: &AppHandle, takes: &[Take]) -> Result<(), String> {
    let dir = data_dir(app)?;
    fs::create_dir_all(&dir).map_err(|e| format!("Couldn't make the app data folder: {}", e))?;
    let data = serde_json::to_vec_pretty(takes).map_err(|e| e.to_string())?;
    write_atomic(&dir.join(INDEX), &data)
}

/// Change the index under the lock, and save it.
fn change_index<T>(app: &AppHandle, change: impl FnOnce(&mut Vec<Take>) -> T) -> Result<T, String> {
    let _guard = INDEX_LOCK.lock();
    let mut takes = read_index(app);
    let result = change(&mut takes);
    write_index(app, &takes)?;
    Ok(result)
}

fn thumbnail_path(app: &AppHandle, id: &str) -> Option<PathBuf> {
    if !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
        return None;
    }
    Some(data_dir(app).ok()?.join(THUMBNAILS).join(format!("{}.jpg", id)))
}

fn view(app: &AppHandle, dir: &std::path::Path, take: Take) -> Option<TakeView> {
    let path = dir.join(&take.file);
    let metadata = fs::metadata(&path).ok()?;
    let has_thumbnail = thumbnail_path(app, &take.id).is_some_and(|p| p.exists());
    Some(TakeView { path: path.to_string_lossy().into_owned(), size: metadata.len(), has_thumbnail, take })
}

/// Where a take's file is, or none if it's gone.
#[cfg(target_os = "macos")]
pub fn path_of(app: &AppHandle, id: &str) -> Option<PathBuf> {
    let take = read_index(app).into_iter().find(|take| take.id == id)?;
    let path = takes_dir(app).ok()?.join(take.file);
    path.exists().then_some(path)
}

#[derive(Serialize)]
pub struct Started {
    id: String,
}

/// Start a take's file, `extension` being what the recorder writes: `mp4`,
/// `webm` or `m4a`, or `wav` for a lossless one.
#[tauri::command]
pub async fn take_begin(app: AppHandle, extension: String) -> Result<Started, String> {
    if !matches!(extension.as_str(), "mp4" | "webm" | "m4a" | "mov" | "wav") {
        return Err(format!("“{}” isn't a kind of take", extension));
    }
    let dir = takes_dir(&app)?;
    fs::create_dir_all(&dir).map_err(|e| format!("Couldn't make the takes folder: {}", e))?;
    let stamp = chrono::Local::now().format("%Y-%m-%d at %H.%M.%S").to_string();
    let mut name = format!("CueCard {}.{}", stamp, extension);
    let mut n = 2;
    while dir.join(&name).exists() {
        name = format!("CueCard {} {}.{}", stamp, n, extension);
        n += 1;
    }
    let path = dir.join(&name);
    let file = OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(&path)
        .map_err(|e| format!("Couldn't start the take: {}", e))?;
    let id = uuid::Uuid::new_v4().to_string();
    let started = chrono::Utc::now().timestamp_millis() as f64;
    RECORDING.lock().insert(id.clone(), Recording { path, file, started });
    Ok(Started { id })
}

/// Add the next piece of a take, sent as the raw body with the take's id in
/// the `x-take-id` header.
#[tauri::command]
pub async fn take_write(request: Request<'_>) -> Result<(), String> {
    let id = request
        .headers()
        .get("x-take-id")
        .and_then(|value| value.to_str().ok())
        .ok_or("The take has no id")?
        .to_string();
    let InvokeBody::Raw(data) = request.body() else {
        return Err("Expected the take's bytes".into());
    };
    let mut recording = RECORDING.lock();
    let take = recording.get_mut(&id).ok_or("That take isn't being recorded")?;
    take.file.write_all(data).map_err(|e| format!("Couldn't write the take: {}", e))
}

/// Finish a take and file it under its script.
#[tauri::command]
pub async fn take_finish(
    app: AppHandle,
    id: String,
    script_id: String,
    kind: String,
    duration: f64,
) -> Result<Option<TakeView>, String> {
    let Recording { path, mut file, started } = RECORDING.lock().remove(&id).ok_or("That take isn't being recorded")?;
    file.flush().map_err(|e| format!("Couldn't finish the take: {}", e))?;
    let _ = file.sync_all();
    drop(file);
    // Nothing recorded is nothing to keep.
    let size = fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
    if size == 0 {
        let _ = fs::remove_file(&path);
        return Ok(None);
    }
    if path.extension().is_some_and(|ext| ext == "wav") {
        finish_wav(&path, size)?;
    }
    let take = Take {
        id,
        script_id,
        file: path.file_name().and_then(|n| n.to_str()).unwrap_or_default().to_string(),
        kind: if kind == "audio" { "audio".into() } else { "video".into() },
        recorded_at: started,
        duration: duration.max(0.0),
        favorite: false,
        tags: Vec::new(),
        note: String::new(),
    };
    change_index(&app, |takes| takes.push(take.clone()))?;
    let dir = takes_dir(&app)?;
    Ok(view(&app, &dir, take))
}

/// A WAV file's header is written before anyone knows how long it'll be:
/// once it's done, its sizes are filled in.
fn finish_wav(path: &std::path::Path, size: u64) -> Result<(), String> {
    use std::io::{Seek, SeekFrom};
    const HEADER: u64 = 44;
    if size < HEADER {
        return Ok(());
    }
    let riff = u32::try_from(size - 8).unwrap_or(u32::MAX);
    let data = u32::try_from(size - HEADER).unwrap_or(u32::MAX);
    let mut file = OpenOptions::new().write(true).open(path).map_err(|e| format!("Couldn't finish the take: {}", e))?;
    let mut write = |at: u64, value: u32| -> std::io::Result<()> {
        file.seek(SeekFrom::Start(at))?;
        file.write_all(&value.to_le_bytes())
    };
    write(4, riff).and_then(|_| write(40, data)).map_err(|e| format!("Couldn't finish the take: {}", e))
}

/// Throw away a take being recorded.
#[tauri::command]
pub async fn take_abort(id: String) {
    if let Some(Recording { path, file, .. }) = RECORDING.lock().remove(&id) {
        drop(file);
        let _ = fs::remove_file(path);
    }
}

/// A script's takes, newest first, or every take. Takes whose file is gone,
/// deleted in Finder say, are dropped from the index.
#[tauri::command]
pub async fn takes_list(app: AppHandle, script_id: Option<String>) -> Result<Vec<TakeView>, String> {
    let dir = takes_dir(&app)?;
    let _guard = INDEX_LOCK.lock();
    let takes = read_index(&app);
    let (present, missing): (Vec<Take>, Vec<Take>) = takes.into_iter().partition(|t| dir.join(&t.file).exists());
    if !missing.is_empty() {
        write_index(&app, &present)?;
        for take in &missing {
            if let Some(thumbnail) = thumbnail_path(&app, &take.id) {
                let _ = fs::remove_file(thumbnail);
            }
        }
    }
    let mut views: Vec<TakeView> = present
        .into_iter()
        .filter(|t| script_id.as_ref().is_none_or(|id| &t.script_id == id))
        .filter_map(|t| view(&app, &dir, t))
        .collect();
    views.sort_by(|a, b| b.take.recorded_at.total_cmp(&a.take.recorded_at));
    Ok(views)
}

/// How many takes each script has.
#[tauri::command]
pub async fn takes_counts(app: AppHandle) -> HashMap<String, usize> {
    let mut counts = HashMap::new();
    let Ok(dir) = takes_dir(&app) else { return counts };
    for take in read_index(&app) {
        if dir.join(&take.file).exists() {
            *counts.entry(take.script_id).or_insert(0) += 1;
        }
    }
    counts
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TakeChange {
    favorite: Option<bool>,
    tags: Option<Vec<String>>,
    note: Option<String>,
}

/// Change a take's heart, tags or note.
#[tauri::command]
pub async fn take_update(app: AppHandle, id: String, change: TakeChange) -> Result<(), String> {
    change_index(&app, |takes| {
        if let Some(take) = takes.iter_mut().find(|t| t.id == id) {
            if let Some(favorite) = change.favorite {
                take.favorite = favorite;
            }
            if let Some(tags) = change.tags {
                take.tags = tags.into_iter().map(|t| t.trim().to_string()).filter(|t| !t.is_empty()).collect();
            }
            if let Some(note) = change.note {
                take.note = note;
            }
        }
    })
}

/// Delete a take: its file, its thumbnail, and its entry.
#[tauri::command]
pub async fn take_delete(app: AppHandle, id: String) -> Result<(), String> {
    let dir = takes_dir(&app)?;
    let removed = change_index(&app, |takes| {
        let index = takes.iter().position(|t| t.id == id)?;
        Some(takes.remove(index))
    })?;
    if let Some(take) = removed {
        match fs::remove_file(dir.join(&take.file)) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => return Err(format!("Couldn't delete the take: {}", e)),
        }
    }
    if let Some(thumbnail) = thumbnail_path(&app, &id) {
        let _ = fs::remove_file(thumbnail);
    }
    Ok(())
}

/// A draft's takes go with it once it's saved as a script.
#[tauri::command]
pub async fn takes_move(app: AppHandle, from: String, to: String) -> Result<(), String> {
    change_index(&app, |takes| {
        for take in takes.iter_mut().filter(|t| t.script_id == from) {
            take.script_id = to.clone();
        }
    })
}

/// Keep a video take's picture, sent as JPEG bytes with its id in `x-take-id`.
#[tauri::command]
pub async fn take_thumbnail_save(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let id = request
        .headers()
        .get("x-take-id")
        .and_then(|value| value.to_str().ok())
        .ok_or("The take has no id")?
        .to_string();
    let InvokeBody::Raw(data) = request.body() else {
        return Err("Expected the picture's bytes".into());
    };
    let path = thumbnail_path(&app, &id).ok_or("That isn't a take's id")?;
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("Couldn't make the thumbnail folder: {}", e))?;
    }
    write_atomic(&path, data)
}

#[tauri::command]
pub async fn take_thumbnail(app: AppHandle, id: String) -> Result<Response, String> {
    let path = thumbnail_path(&app, &id).ok_or("That isn't a take's id")?;
    fs::read(path).map(Response::new).map_err(|_| "No thumbnail".into())
}
