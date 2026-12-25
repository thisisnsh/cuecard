use std::path::{Path, PathBuf};
use std::process::Command;

fn main() {
    // Verify firebase-config.json exists at build time
    let firebase_config_path = Path::new("firebase-config.json");
    if !firebase_config_path.exists() {
        panic!(
            "\n\n\
            ========================================\n\
            ERROR: firebase-config.json not found!\n\
            ========================================\n\n\
            The Firebase configuration file is required for the build.\n\n\
            To fix this:\n\
            1. Copy the example file:\n\
               cp firebase-config.example.json firebase-config.json\n\n\
            2. Fill in your Firebase project settings from:\n\
               Firebase Console -> Project Settings -> Your apps\n\n\
            See README.md for more details.\n\n"
        );
    }

    // Tell Cargo to re-run this build script if firebase-config.json changes
    println!("cargo:rerun-if-changed=firebase-config.json");

    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        build_native_macos();
    }

    tauri_build::build()
}

/// The oldest macOS the Mac app runs on, as `bundle > macOS > minimumSystemVersion` says.
const MACOS_MINIMUM: &str = "13.0";

/// The iPhone app's sources the Mac compiles in as they are, so Suggestions AI
/// reads a script by exactly the same rules on both.
const IOS_SOURCES: &[&str] = &[
    "Services/ScriptSuggestions.swift",
    "Models/TeleprompterParser.swift",
    "Models/RichText.swift",
    "Models/CueCards.swift",
    "Models/CueCardRun.swift",
];

/// The iPhone app's Objective-C that turns AVFoundation's exceptions, which
/// Swift can't catch, into errors. Its header bridges it to Swift.
const EXCEPTION_CATCHER: &str = "Services/ExceptionCatcher";

/// Compile `native/macos` (speech recognition and Apple Intelligence) and the
/// iOS sources it uses into a static library, and link it with what it needs.
fn build_native_macos() {
    let manifest = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    let arch = match std::env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => "arm64",
        "x86_64" => "x86_64",
        other => panic!("No Swift target for {other}"),
    };

    let native_dir = manifest.join("native/macos");
    let ios_dir = manifest.join("../../cuecard-mobile/ios/CueCard/CueCard");
    let mut sources: Vec<PathBuf> = std::fs::read_dir(&native_dir)
        .expect("native/macos is missing")
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "swift"))
        .collect();
    sources.sort();
    for name in IOS_SOURCES {
        let path = ios_dir.join(name);
        assert!(path.exists(), "{} is missing: the Mac app compiles it in", path.display());
        sources.push(path);
    }
    println!("cargo:rerun-if-changed={}", native_dir.display());
    for source in &sources {
        println!("cargo:rerun-if-changed={}", source.display());
    }

    let sdk = output("xcrun", &["--sdk", "macosx", "--show-sdk-path"]);
    let swiftc = output("xcrun", &["--find", "swiftc"]);
    let toolchain_lib = Path::new(&swiftc)
        .parent()
        .and_then(Path::parent)
        .expect("swiftc is not in a toolchain")
        .join("lib/swift/macosx");

    let target = format!("{arch}-apple-macos{MACOS_MINIMUM}");
    let bridging_header = ios_dir.join(format!("{EXCEPTION_CATCHER}.h"));
    let catcher = ios_dir.join(format!("{EXCEPTION_CATCHER}.m"));
    let catcher_object = out.join("ExceptionCatcher.o");
    for path in [&bridging_header, &catcher] {
        assert!(path.exists(), "{} is missing: the Mac app compiles it in", path.display());
        println!("cargo:rerun-if-changed={}", path.display());
    }
    let status = Command::new("xcrun")
        .args(["clang", "-c", "-fobjc-arc", "-fobjc-arc-exceptions", "-O2", "-target", &target, "-isysroot", &sdk, "-o"])
        .arg(&catcher_object)
        .arg(&catcher)
        .status()
        .expect("Couldn't run clang");
    assert!(status.success(), "ExceptionCatcher.m didn't compile");

    let library = out.join("libcuecard_native.a");
    let status = Command::new("xcrun")
        .args(["swiftc", "-emit-library", "-static", "-parse-as-library", "-swift-version", "5", "-O"])
        .args(["-module-name", "CueCardNative"])
        .args(["-target", &target, "-import-objc-header"])
        .arg(&bridging_header)
        .arg("-sdk")
        .arg(&sdk)
        // FoundationModels is only on macOS 26 and later: it's weak-linked
        // below, so the app still opens on older versions without it.
        .args(["-Xfrontend", "-disable-autolink-framework", "-Xfrontend", "FoundationModels"])
        .arg("-module-cache-path")
        .arg(out.join("swift-module-cache"))
        .arg("-o")
        .arg(&library)
        .args(&sources)
        .arg(&catcher_object)
        .status()
        .expect("Couldn't run swiftc");
    assert!(status.success(), "The Swift sources in native/macos didn't compile");

    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=cuecard_native");
    println!("cargo:rustc-link-search=native={}", toolchain_lib.display());
    println!("cargo:rustc-link-search=native={sdk}/usr/lib/swift");
    println!("cargo:rustc-link-arg=-Wl,-rpath,/usr/lib/swift");
    println!("cargo:rustc-link-arg=-Wl,-weak_framework,FoundationModels");
    for framework in ["AppKit", "AVFoundation", "Speech", "NaturalLanguage", "StoreKit"] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}

fn output(program: &str, args: &[&str]) -> String {
    let result = Command::new(program).args(args).output().unwrap_or_else(|e| panic!("Couldn't run {program}: {e}"));
    assert!(result.status.success(), "{program} {} failed", args.join(" "));
    String::from_utf8(result.stdout).unwrap().trim().to_string()
}
