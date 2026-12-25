# CueCard App

Desktop client built with Tauri that keeps your speaker notes on top of every other window while staying invisible to screen sharing, screenshots, and recordings.

### Highlights

- **Cross-platform:** macOS and Windows support
- Always-on-top window visible across all workspaces
- Screenshot protection (notes won't appear in screen shares)
- No sign-in: scripts and settings live on the device. Google sign-in is asked for only to read the notes of a Google Slides deck
- Notes API: Keynote, PowerPoint, Deckset or any script can send speaker notes to the local server (see [API.md](API.md))
- Mac: from the Mac App Store, one purchase with the iPhone app. Windows: installers on GitHub releases, with auto-update

### Architecture

- **Frontend:** vanilla HTML/JS in `src/`
- **Tauri shell:** `src-tauri/` Rust crate exposes commands for Slides, timers, notes, and window control
- **Local store:** `tauri-plugin-store` caches the Google Slides tokens, timers, and preferences
- **Firebase REST bridge:** an anonymous Firebase sign-in reads the OAuth client credentials from Firestore; nobody is asked for an account

### Platform-Specific Features

| Feature | macOS | Windows |
|---------|-------|---------|
| **Always-on-top** | NSPanel with `full_screen_auxiliary` | `HWND_TOPMOST` |
| **Hide from dock/taskbar** | `ActivationPolicy::Accessory` | `WS_EX_TOOLWINDOW` |
| **Screen capture protection** | `set_content_protected` | `SetWindowDisplayAffinity` |
| **No focus stealing** | `nonactivating_panel` | `WS_EX_NOACTIVATE` |
| **Visible on all workspaces** | NSPanel collection behavior | Always-on-top behavior |

### Firebase Configuration

The desktop app requires a `firebase-config.json` file in the `src-tauri/` directory. This file is bundled into the app and used by the Rust backend to reach Firebase and to report analytics.

1. Copy the example file:
   ```bash
   cd src-tauri
   cp firebase-config.example.json firebase-config.json
   ```
2. Fill every field under the `firebase` key with the values from your Firebase project settings (Project Settings → General → Your apps).

**Note:** The build will fail if `firebase-config.json` is missing. This ensures configuration issues are caught at build time rather than runtime.

### Run in Development

```bash
npm run tauri dev
```

### Build for Production

#### macOS (Universal, macOS 13+)

CueCard targets macOS 13.0 and later and ships as a universal binary (Intel + Apple Silicon), through the Mac App Store only. See [Mac App Store](#mac-app-store) below.

For a local build to try out:

```bash
npm run tauri build -- --target universal-apple-darwin
```

Build artifacts are written to: `src-tauri/target/universal-apple-darwin/release/bundle/`

#### Windows (Windows 10+)

CueCard targets Windows 10 and later. Supported architectures:
- x64 (Intel / AMD) — primary target
- ARM64 — optional (Surface, Snapdragon)

```bash
# 64-bit Intel/AMD
npm run tauri build -- --target x86_64-pc-windows-msvc

# ARM64 (Surface, Snapdragon)
npm run tauri build -- --target aarch64-pc-windows-msvc
```

Build artifacts are written to: `src-tauri/target/<arch>/release/bundle/`

Artifacts:
- `msi/CueCard_<version>_<arch>.msi` — Windows Installer (enterprise-friendly)
- `nsis/CueCard_<version>_<arch>-setup.exe` — Consumer installer

Note: 32-bit (x86) Windows builds are intentionally not supported.

## Release Process

### Mac App Store

The Mac app is the same app with `src-tauri/tauri.appstore.conf.json` merged on top. It uses the iOS app's bundle ID, `com.thisisnsh.cuecard.ios`, so it is the macOS platform of the iPhone app's App Store Connect record, and one purchase covers both. It is sandboxed (`src-tauri/appstore/Entitlements.plist`) and leaves the updater out, since the App Store delivers updates. It is not notarized and there is no DMG.

It is built and uploaded from a Mac. Every build gets the date and time as its build number. Once a version is released, App Store Connect takes no more builds of it, so bump the version in `src-tauri/tauri.macos.conf.json` first. The Mac app shares its version numbers with the iPhone app; the Windows app has its own, in `src-tauri/tauri.conf.json`, `src-tauri/Cargo.toml` and `package.json`.

**One-time setup**

1. In App Store Connect, open CueCard and add the **macOS** platform.
2. In Xcode → Settings → Accounts → Manage Certificates, add an **Apple Distribution** and a **Mac Installer Distribution** certificate.
3. In the developer portal, create a **Mac App Store Connect** provisioning profile (type Mac) for `com.thisisnsh.cuecard.ios` with the Apple Distribution certificate, and copy it into place (git-ignored). Replace it when it or the certificate expires:
   ```bash
   cp ~/Downloads/<profile>.provisionprofile src-tauri/appstore/embedded.provisionprofile
   ```
4. Install Transporter from the Mac App Store and sign in with your Apple ID.

**Each release**

1. Set `version` in `src-tauri/tauri.macos.conf.json` to the version of the macOS release in App Store Connect.

2. Build the signed package, from `cuecard-desktop`:
   ```bash
   npm install
   scripts/build-appstore.sh
   open src-tauri/target/universal-apple-darwin/release/bundle/appstore
   ```

3. Drag the newest `CueCard_<version>_<build>.pkg` into Transporter and click **Deliver**. No API key is needed.

4. Once Apple has processed it, open the macOS release in App Store Connect, add the build, and submit it for review. It can also go to TestFlight first.

**Uploading from the command line (optional)**

This skips Transporter, and is the only thing that needs an API key. Create a team key with the App Manager role in App Store Connect → Users and Access → Integrations, save it as `~/.appstoreconnect/private_keys/AuthKey_<id>.p8`, then run:

```bash
APP_STORE_CONNECT_API_KEY_ID=<key id> APP_STORE_CONNECT_API_ISSUER_ID=<issuer id> scripts/build-appstore.sh --upload
```

### Windows

1. Generate signing keys (first time only):
   ```bash
   npm run tauri signer generate -- -w ~/.tauri/cuecard.key
   ```

2. Build for all Windows architectures:
   ```bash
   # x64 (64-bit Intel/AMD)
   TAURI_SIGNING_PRIVATE_KEY="" \
   TAURI_SIGNING_PRIVATE_KEY_PASSWORD="" \
   npm run tauri build -- --target x86_64-pc-windows-msvc

   # ARM64 (Surface, Snapdragon)
   TAURI_SIGNING_PRIVATE_KEY="" \
   TAURI_SIGNING_PRIVATE_KEY_PASSWORD="" \
   npm run tauri build -- --target aarch64-pc-windows-msvc
   ```

3. Locate build artifacts in `src-tauri/target/<arch>/release/bundle/`:
   - `msi/CueCard_<version>_<arch>.msi` - Windows Installer
   - `nsis/CueCard_<version>_<arch>-setup.exe` - NSIS Installer
   - `nsis/CueCard_<version>_<arch>-setup.exe.sig` - Updater signature

4. Sign Artifacts
   ```bash
   # Windows code signing (run on a Windows machine with Windows SDK installed)

   # Path to your code signing certificate (.pfx)
   $CERT_PATH="C:\path\to\CueCard.pfx"

   # Certificate password (avoid hardcoding in CI)
   $CERT_PASSWORD="YOUR_CERT_PASSWORD"

   # Timestamp server (example: DigiCert)
   $TIMESTAMP_URL="http://timestamp.digicert.com"

   # Sign NSIS installer (.exe)
   signtool sign `
   /f $CERT_PATH `
   /p $CERT_PASSWORD `
   /fd SHA256 `
   /tr $TIMESTAMP_URL `
   /td SHA256 `
   "src-tauri\target\x86_64-pc-windows-msvc\release\bundle\nsis\CueCard_1.0.1_x64-setup.exe"

   # Sign MSI installer (.msi)
   signtool sign `
   /f $CERT_PATH `
   /p $CERT_PASSWORD `
   /fd SHA256 `
   /tr $TIMESTAMP_URL `
   /td SHA256 `
   "src-tauri\target\x86_64-pc-windows-msvc\release\bundle\msi\CueCard_1.0.1_x64.msi"
   ```

5. Generate the updater manifests:
   ```bash
   # Windows x64
   cp src-tauri/latest/windows-x86_64-latest.example.json src-tauri/latest/windows-x86_64-latest.json
   # Edit src-tauri/latest/windows-x86_64-latest.json with correct version, notes, pub_date, and signature

   # Windows ARM64
   cp src-tauri/latest/windows-aarch64-latest.example.json src-tauri/latest/windows-aarch64-latest.json
   # Edit src-tauri/latest/windows-aarch64-latest.json with correct version, notes, pub_date, and signature
   ```

6. Create GitHub Release:
   - Tag the release: `git tag v<version>`
   - Push tag: `git push origin v<version>`
   - Create release on GitHub
   - Upload: (x64)
      | Local build artifact path                                                                         | Upload as                             | Notes                             |
      | ------------------------------------------------------------------------------------------------- | ------------------------------------- | --------------------------------- |
      | `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/CueCard_<version>_x64-setup.exe`     | `CueCard_<version>_x64-setup.exe`     | NSIS installer (manual + updater) |
      | `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/CueCard_<version>_x64-setup.exe.sig` | `CueCard_<version>_x64-setup.exe.sig` | Updater signature                 |
      | `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/msi/CueCard_<version>_x64.msi`            | `CueCard_<version>_x64.msi`           | MSI installer (manual only)       |
      | `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/msi/CueCard_<version>_x64.msi.sig`        | `CueCard_<version>_x64.msi.sig`       | MSI signature                     |
      | `src-tauri/latest/windows-x86_64-latest.json`                                                               | `windows-x86_64-latest.json`          | Windows x64 updater feed          |
   - Upload: (ARM64)
      | Local build artifact path                                                                            | Upload as                               | Notes                             |
      | ---------------------------------------------------------------------------------------------------- | --------------------------------------- | --------------------------------- |
      | `src-tauri/target/aarch64-pc-windows-msvc/release/bundle/nsis/CueCard_<version>_arm64-setup.exe`     | `CueCard_<version>_arm64-setup.exe`     | NSIS installer (manual + updater) |
      | `src-tauri/target/aarch64-pc-windows-msvc/release/bundle/nsis/CueCard_<version>_arm64-setup.exe.sig` | `CueCard_<version>_arm64-setup.exe.sig` | Updater signature                 |
      | `src-tauri/target/aarch64-pc-windows-msvc/release/bundle/msi/CueCard_<version>_arm64.msi`            | `CueCard_<version>_arm64.msi`           | MSI installer (manual only)       |
      | `src-tauri/target/aarch64-pc-windows-msvc/release/bundle/msi/CueCard_<version>_arm64.msi.sig`        | `CueCard_<version>_arm64.msi.sig`       | MSI signature                     |
      | `src-tauri/latest/windows-aarch64-latest.json`                                                                 | `windows-aarch64-latest.json`           | Windows ARM64 updater feed        |

### Generating Updater Manifests (latest.json)

Tauri 2.x no longer auto-generates `latest.json` files. You must create them manually for each Windows architecture before uploading to GitHub Releases. The Mac app has none: the App Store updates it.

**Template files in `src-tauri/latest/` folder:**
- `src-tauri/latest/windows-x86_64-latest.example.json` — Windows x64
- `src-tauri/latest/windows-aarch64-latest.example.json` — Windows ARM64

**To create a manifest:**

1. Copy the appropriate example file:
   ```bash
   cp src-tauri/latest/windows-x86_64-latest.example.json src-tauri/latest/windows-x86_64-latest.json
   ```

2. Update the fields:
   - `version`: Must match the version in `src-tauri/tauri.conf.json`
   - `notes`: Release notes (can be brief or detailed)
   - `pub_date`: ISO 8601 timestamp (e.g., `2024-01-15T12:00:00Z`)
   - `url`: Direct download URL from GitHub Releases (use the latest release URL format)
   - `signature`: Paste the **contents** of the `.sig` file (not the file path)

3. Get the signature content:
   ```bash
   # Windows x64
   cat src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/CueCard_<version>_x64-setup.exe.sig

   # Windows ARM64
   cat src-tauri/target/aarch64-pc-windows-msvc/release/bundle/nsis/CueCard_<version>_arm64-setup.exe.sig
   ```

**Example manifest (windows-x86_64-latest.json):**
```json
{
  "version": "1.0.1",
  "notes": "Bug fixes and performance improvements",
  "pub_date": "2024-01-15T12:00:00Z",
  "url": "https://github.com/thisisnsh/cuecard/releases/latest/download/CueCard_1.0.1_x64-setup.exe",
  "signature": "dW50cnVzdGVkIGNvbW1lbnQ6IHNpZ25hdHVyZSBmcm9tIHRhdXJpIHNlY3JldCBrZXkKUlVUbkVYSjhEVTFtNW..."
}
```

### Notes

- macOS builds are signed for the Mac App Store and reviewed by Apple; they are not notarized.
- Windows installers (.exe and .msi) should be Authenticode code-signed to avoid SmartScreen warnings.
- Tauri updater signatures (.sig files) are separate from OS-level code signing and are required for auto-updates.
