//! Files the window can't reach on its own: the images placed in scripts,
//! kept in the app's own storage, and the storage folder the user picks, where
//! saved scripts are also kept as text files — the same folder the phone app
//! keeps them in, so a folder in iCloud Drive brings them to both.
//!
//! The folder is given as a path on each call. Everything else names a file
//! at its top, or in its `.cuecard-images` folder, and is never a path, so
//! nothing outside the folder can be reached through it.
//!
//! Images are read and written as raw bytes, so a photo crosses the bridge as
//! one buffer rather than a JSON array of numbers.

use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;
use tauri::ipc::{InvokeBody, Request, Response};
use tauri::{AppHandle, Manager};

/// Whether `name` could be one of the image store's files: letters, digits and
/// dashes, then an extension, as an `[image …]` tag allows. Never a path.
pub fn is_image_name(name: &str) -> bool {
    let Some((stem, ext)) = name.rsplit_once('.') else {
        return false;
    };
    !stem.is_empty()
        && !ext.is_empty()
        && stem.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        && ext.chars().all(|c| c.is_ascii_alphanumeric())
}

/// When a file was last changed, in milliseconds since 1970, to the fraction.
pub fn modified_ms(metadata: &fs::Metadata) -> Option<f64> {
    let modified = metadata.modified().ok()?;
    Some(modified.duration_since(UNIX_EPOCH).ok()?.as_secs_f64() * 1000.0)
}

/// Write a file whole or not at all: to a temporary file beside it, then moved
/// over it, so nothing ever reads half of one.
pub fn write_atomic(path: &Path, data: &[u8]) -> Result<(), String> {
    let name = path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("The file has no name")?;
    let temp = path.with_file_name(format!(".{}.cuecard-{}", name, uuid::Uuid::new_v4().simple()));
    fs::write(&temp, data).map_err(|e| format!("Couldn't write {}: {}", name, e))?;
    fs::rename(&temp, path).map_err(|e| {
        let _ = fs::remove_file(&temp);
        format!("Couldn't save {}: {}", name, e)
    })
}

// =============================================================================
// THE IMAGE STORE
// =============================================================================

fn images_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let base = app
        .path()
        .app_data_dir()
        .map_err(|e| format!("No app data folder: {}", e))?;
    Ok(base.join("ScriptImages"))
}

fn image_path(app: &AppHandle, name: &str) -> Result<PathBuf, String> {
    if !is_image_name(name) {
        return Err(format!("“{}” isn't an image name", name));
    }
    Ok(images_dir(app)?.join(name))
}

#[derive(Serialize)]
pub struct StoredImage {
    name: String,
    modified: Option<f64>,
}

/// Keep an image under `name`, sent as the raw body with the name in the
/// `x-image-name` header. A file already kept under that name is left as it
/// is: names are taken from what's in the file.
#[tauri::command]
pub async fn images_save(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let name = request
        .headers()
        .get("x-image-name")
        .and_then(|value| value.to_str().ok())
        .ok_or("The image has no name")?
        .to_string();
    let InvokeBody::Raw(data) = request.body() else {
        return Err("Expected the image's bytes".into());
    };
    let path = image_path(&app, &name)?;
    if path.exists() {
        return Ok(());
    }
    fs::create_dir_all(images_dir(&app)?).map_err(|e| format!("Couldn't make the image folder: {}", e))?;
    write_atomic(&path, data)
}

/// An image's bytes, or an error if it isn't kept here.
#[tauri::command]
pub async fn images_read(app: AppHandle, name: String) -> Result<Response, String> {
    let path = image_path(&app, &name)?;
    let data = fs::read(&path).map_err(|_| format!("No image “{}”", name))?;
    Ok(Response::new(data))
}

/// Every image kept, with when each was last changed.
#[tauri::command]
pub async fn images_list(app: AppHandle) -> Result<Vec<StoredImage>, String> {
    let dir = images_dir(&app)?;
    let Ok(entries) = fs::read_dir(&dir) else {
        return Ok(Vec::new());
    };
    Ok(entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().to_str()?.to_string();
            if !is_image_name(&name) {
                return None;
            }
            let modified = entry.metadata().ok().as_ref().and_then(modified_ms);
            Some(StoredImage { name, modified })
        })
        .collect())
}

#[tauri::command]
pub async fn images_remove(app: AppHandle, name: String) -> Result<(), String> {
    let path = image_path(&app, &name)?;
    match fs::remove_file(&path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(format!("Couldn't delete “{}”: {}", name, e)),
    }
}

// =============================================================================
// THE STORAGE FOLDER
// =============================================================================

/// The folder the images placed in scripts are kept in, inside the storage folder.
const FOLDER_IMAGES: &str = ".cuecard-images";

/// The largest file read as a script. Far more than any script runs to.
const MAX_SCRIPT_BYTES: u64 = 10 * 1024 * 1024;

/// A name at the top of a folder: never empty, never a path.
fn is_plain_name(name: &str) -> bool {
    !name.is_empty() && name != "." && name != ".." && !name.contains('/') && !name.contains('\\')
}

/// The storage folder, if it's there and is a folder.
fn folder_dir(folder: &str) -> Result<PathBuf, String> {
    let path = PathBuf::from(folder);
    if !path.is_absolute() {
        return Err("The storage folder isn't a full path".into());
    }
    if !path.is_dir() {
        return Err("The storage folder can't be reached".into());
    }
    Ok(path)
}

fn folder_file(folder: &str, name: &str) -> Result<PathBuf, String> {
    if !is_plain_name(name) {
        return Err(format!("“{}” isn't a file name", name));
    }
    Ok(folder_dir(folder)?.join(name))
}

/// An image in the folder's image folder: its name, or the stand-in iCloud
/// Drive leaves for one that isn't downloaded, `.name.icloud`.
fn folder_image(folder: &str, name: &str) -> Result<PathBuf, String> {
    let inner = name
        .strip_prefix('.')
        .and_then(|n| n.strip_suffix(".icloud"))
        .unwrap_or(name);
    if !is_image_name(inner) {
        return Err(format!("“{}” isn't an image name", name));
    }
    Ok(folder_dir(folder)?.join(FOLDER_IMAGES).join(name))
}

#[derive(Serialize)]
pub struct FolderEntry {
    name: String,
    #[serde(rename = "isDir")]
    is_dir: bool,
    size: u64,
    modified: Option<f64>,
    created: Option<f64>,
}

/// Whether the folder is there to be used.
#[tauri::command]
pub async fn folder_check(folder: String) -> bool {
    folder_dir(&folder).is_ok()
}

/// Whether the folder is in iCloud Drive, so the phone can share it.
#[tauri::command]
pub async fn folder_is_icloud(folder: String) -> bool {
    folder.contains("/Library/Mobile Documents/") || folder.contains("iCloudDrive")
}

/// Everything at the top of the folder, hidden files included, or an error if
/// it can't be listed — which is not the same as being empty.
#[tauri::command]
pub async fn folder_list(folder: String) -> Result<Vec<FolderEntry>, String> {
    let dir = folder_dir(&folder)?;
    let entries = fs::read_dir(&dir).map_err(|e| format!("Couldn't list the storage folder: {}", e))?;
    Ok(entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().to_str()?.to_string();
            let metadata = entry.metadata().ok()?;
            Some(FolderEntry {
                is_dir: metadata.is_dir(),
                size: metadata.len(),
                modified: modified_ms(&metadata),
                created: metadata
                    .created()
                    .ok()
                    .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map(|d| d.as_secs_f64() * 1000.0),
                name,
            })
        })
        .collect())
}

/// A file's text. Not UTF-8, it's read as near as it can be. Null if it's
/// missing or too large to be a script.
#[tauri::command]
pub async fn folder_read_text(folder: String, name: String) -> Result<Option<String>, String> {
    let path = folder_file(&folder, &name)?;
    let Ok(metadata) = fs::metadata(&path) else {
        return Ok(None);
    };
    if metadata.len() > MAX_SCRIPT_BYTES {
        return Ok(None);
    }
    let Ok(data) = fs::read(&path) else {
        return Ok(None);
    };
    Ok(Some(match String::from_utf8(data) {
        Ok(text) => text,
        Err(error) => String::from_utf8_lossy(error.as_bytes()).into_owned(),
    }))
}

/// Write a file whole, and say when it was last changed once written.
#[tauri::command]
pub async fn folder_write_text(folder: String, name: String, text: String) -> Result<Option<f64>, String> {
    let path = folder_file(&folder, &name)?;
    write_atomic(&path, text.as_bytes())?;
    Ok(fs::metadata(&path).ok().as_ref().and_then(modified_ms))
}

/// Rename a file at the top of the folder. Never over one that's there.
#[tauri::command]
pub async fn folder_rename(folder: String, from: String, to: String) -> Result<(), String> {
    let source = folder_file(&folder, &from)?;
    let target = folder_file(&folder, &to)?;
    // A change of case alone is the same file on most disks.
    if target.exists() && from.to_lowercase() != to.to_lowercase() {
        return Err(format!("“{}” is already there", to));
    }
    fs::rename(&source, &target).map_err(|e| format!("Couldn't rename “{}”: {}", from, e))
}

/// Delete a file, and its iCloud Drive stand-in if it isn't downloaded. True
/// once neither is there.
#[tauri::command]
pub async fn folder_remove(folder: String, name: String) -> Result<bool, String> {
    let dir = folder_dir(&folder)?;
    if !is_plain_name(&name) {
        return Err(format!("“{}” isn't a file name", name));
    }
    let gone = [name.clone(), format!(".{}.icloud", name)].iter().all(|candidate| {
        let path = dir.join(candidate);
        !path.exists() || fs::remove_file(&path).is_ok()
    });
    Ok(gone)
}

/// Ask iCloud Drive for a file that isn't downloaded yet. It's taken in on a
/// later sync, once it's arrived. Anywhere else this does nothing.
#[tauri::command]
pub async fn folder_download(folder: String, name: String) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        use objc2_foundation::{NSFileManager, NSString, NSURL};
        let path = if name.starts_with(FOLDER_IMAGES) {
            let image = name.trim_start_matches(FOLDER_IMAGES).trim_start_matches('/');
            folder_image(&folder, image)?
        } else {
            folder_file(&folder, &name)?
        };
        // Through the file manager rather than `brctl`, which the App Store
        // build's sandbox keeps from reaching iCloud Drive.
        let url = NSURL::fileURLWithPath(&NSString::from_str(&path.to_string_lossy()));
        let _ = NSFileManager::defaultManager().startDownloadingUbiquitousItemAtURL_error(&url);
    }
    #[cfg(not(target_os = "macos"))]
    let _ = (folder, name);
    Ok(())
}

/// The names in the folder's image folder, iCloud Drive's stand-ins included.
#[tauri::command]
pub async fn folder_images_list(folder: String) -> Result<Vec<String>, String> {
    let dir = folder_dir(&folder)?.join(FOLDER_IMAGES);
    let Ok(entries) = fs::read_dir(&dir) else {
        return Ok(Vec::new());
    };
    Ok(entries
        .flatten()
        .filter_map(|entry| entry.file_name().to_str().map(str::to_string))
        .collect())
}

/// An image's bytes from the folder, or an error if it isn't there yet.
#[tauri::command]
pub async fn folder_image_read(folder: String, name: String) -> Result<Response, String> {
    let path = folder_image(&folder, &name)?;
    let data = fs::read(&path).map_err(|_| format!("No image “{}” in the folder", name))?;
    Ok(Response::new(data))
}

/// Copy an image into the folder, sent as the raw body with the folder and the
/// name in the `x-folder` and `x-image-name` headers. One there already is left.
#[tauri::command]
pub async fn folder_image_write(request: Request<'_>) -> Result<(), String> {
    let header = |key: &str| {
        request
            .headers()
            .get(key)
            .and_then(|value| value.to_str().ok())
            .map(|value| urlencoding::decode(value).map(|v| v.into_owned()).unwrap_or_default())
            .ok_or_else(|| format!("No {}", key))
    };
    let folder = header("x-folder")?;
    let name = header("x-image-name")?;
    let InvokeBody::Raw(data) = request.body() else {
        return Err("Expected the image's bytes".into());
    };
    let path = folder_image(&folder, &name)?;
    if path.exists() {
        return Ok(());
    }
    fs::create_dir_all(folder_dir(&folder)?.join(FOLDER_IMAGES))
        .map_err(|e| format!("Couldn't make the folder's image folder: {}", e))?;
    write_atomic(&path, data)
}

/// Delete an image from the folder, or its iCloud Drive stand-in.
#[tauri::command]
pub async fn folder_image_remove(folder: String, name: String) -> Result<(), String> {
    let path = folder_image(&folder, &name)?;
    match fs::remove_file(&path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(format!("Couldn't delete “{}”: {}", name, e)),
    }
}

// =============================================================================
// KEEPING THE FOLDER WITHIN REACH
// =============================================================================

/// The Mac App Store build is sandboxed: it can reach a folder the user picked
/// only until it quits. A security-scoped bookmark of the folder, kept in the
/// app's data folder, opens it again on every launch after. Outside the
/// sandbox the bookmark is made and opened all the same, and changes nothing.
const FOLDER_BOOKMARK: &str = "storage-folder.bookmark";

fn bookmark_path(app: &AppHandle) -> Option<PathBuf> {
    Some(app.path().app_data_dir().ok()?.join(FOLDER_BOOKMARK))
}

#[cfg(target_os = "macos")]
mod bookmark {
    use objc2::runtime::Bool;
    use objc2_foundation::{NSData, NSString, NSURLBookmarkCreationOptions, NSURLBookmarkResolutionOptions, NSURL};

    /// A security-scoped bookmark of the folder at `path`.
    pub fn create(path: &str) -> Option<Vec<u8>> {
        let url = NSURL::fileURLWithPath_isDirectory(&NSString::from_str(path), true);
        url.bookmarkDataWithOptions_includingResourceValuesForKeys_relativeToURL_error(
            NSURLBookmarkCreationOptions::WithSecurityScope,
            None,
            None,
        )
        .ok()
        .map(|data| data.to_vec())
    }

    /// Open the bookmarked folder for as long as the app runs. A new bookmark
    /// if the old one has gone stale, as it does when the folder is moved.
    pub fn open(data: &[u8]) -> Option<Option<Vec<u8>>> {
        let data = NSData::with_bytes(data);
        let mut stale = Bool::NO;
        let url = unsafe {
            NSURL::URLByResolvingBookmarkData_options_relativeToURL_bookmarkDataIsStale_error(
                &data,
                NSURLBookmarkResolutionOptions::WithSecurityScope,
                None,
                &mut stale,
            )
        }
        .ok()?;
        // Never stopped: the folder is used until the app quits.
        unsafe { url.startAccessingSecurityScopedResource() };
        Some(if stale.as_bool() { create(&url.path()?.to_string()) } else { None })
    }
}

/// Open the storage folder chosen on an earlier launch. Run once, at launch,
/// before the window reads the folder.
pub fn restore_folder_access(app: &AppHandle) {
    #[cfg(target_os = "macos")]
    {
        let Some(path) = bookmark_path(app) else { return };
        let Ok(data) = fs::read(&path) else { return };
        if let Some(Some(fresh)) = bookmark::open(&data) {
            let _ = write_atomic(&path, &fresh);
        }
    }
    #[cfg(not(target_os = "macos"))]
    let _ = app;
}

/// Remember the folder just picked, so it can be reached after a relaunch.
#[tauri::command]
pub async fn folder_grant(app: AppHandle, folder: String) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        let data = bookmark::create(&folder).ok_or("Couldn't remember the storage folder")?;
        let path = bookmark_path(&app).ok_or("No app data folder")?;
        if let Some(dir) = path.parent() {
            fs::create_dir_all(dir).map_err(|e| format!("Couldn't make the app data folder: {}", e))?;
        }
        write_atomic(&path, &data)?;
    }
    #[cfg(not(target_os = "macos"))]
    let _ = (app, folder);
    Ok(())
}

/// Forget the folder once it's no longer used.
#[tauri::command]
pub async fn folder_forget(app: AppHandle) -> Result<(), String> {
    if let Some(path) = bookmark_path(&app) {
        let _ = fs::remove_file(path);
    }
    Ok(())
}

// =============================================================================
// SHARING
// =============================================================================

/// Where a file made to be shared waits while another app takes it. Only the
/// latest is kept.
fn share_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let base = app.path().app_cache_dir().map_err(|e| format!("No cache folder: {}", e))?;
    Ok(base.join("Shared"))
}

/// The file `share_file_save` kept under `name`.
#[cfg(target_os = "macos")]
pub fn share_file_path(app: &AppHandle, name: &str) -> Result<PathBuf, String> {
    if !is_plain_name(name) {
        return Err(format!("“{}” isn't a file name", name));
    }
    Ok(share_dir(app)?.join(name))
}

/// Keep a file to share, sent as the raw body with its name, percent-encoded,
/// in the `x-file-name` header.
#[tauri::command]
pub async fn share_file_save(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let name = request
        .headers()
        .get("x-file-name")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| urlencoding::decode(value).ok())
        .ok_or("The file has no name")?
        .into_owned();
    if !is_plain_name(&name) {
        return Err(format!("“{}” isn't a file name", name));
    }
    let InvokeBody::Raw(data) = request.body() else {
        return Err("Expected the file's bytes".into());
    };
    let dir = share_dir(&app)?;
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).map_err(|e| format!("Couldn't make the folder to share from: {}", e))?;
    write_atomic(&dir.join(&name), data)
}

// =============================================================================
// TEXTBUNDLES
// =============================================================================

/// The most of a TextBundle that's read, as for the other documents imported.
const MAX_BUNDLE_FILE: u64 = 100 * 1024 * 1024;

fn bundle_dir(bundle: &str) -> Result<PathBuf, String> {
    let path = PathBuf::from(bundle);
    let is_bundle = path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("textbundle"));
    if !is_bundle || !path.is_dir() {
        return Err("That isn't a TextBundle".into());
    }
    Ok(path)
}

/// The files in a TextBundle, a folder that holds a script and its pictures:
/// those at its top, and in the folders there.
#[tauri::command]
pub async fn text_bundle_list(bundle: String) -> Result<Vec<String>, String> {
    let dir = bundle_dir(&bundle)?;
    let names = |dir: &Path| -> Vec<(String, bool)> {
        fs::read_dir(dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| Some((entry.file_name().to_str()?.to_string(), entry.file_type().ok()?.is_dir())))
            .collect()
    };
    let mut files = Vec::new();
    for (name, is_dir) in names(&dir) {
        if is_dir {
            files.extend(names(&dir.join(&name)).into_iter().filter(|(_, is_dir)| !is_dir).map(|(file, _)| format!("{}/{}", name, file)));
        } else {
            files.push(name);
        }
    }
    Ok(files)
}

/// One of a TextBundle's files, named as `text_bundle_list` does.
#[tauri::command]
pub async fn text_bundle_read(bundle: String, name: String) -> Result<Response, String> {
    let dir = bundle_dir(&bundle)?;
    if name.split('/').count() > 2 || !name.split('/').all(is_plain_name) {
        return Err(format!("“{}” isn't in the TextBundle", name));
    }
    let path = dir.join(&name);
    let metadata = fs::symlink_metadata(&path).map_err(|_| format!("No “{}”", name))?;
    if !metadata.is_file() || metadata.len() > MAX_BUNDLE_FILE {
        return Err(format!("“{}” can't be read", name));
    }
    fs::read(&path).map(Response::new).map_err(|e| format!("Couldn't read “{}”: {}", name, e))
}
