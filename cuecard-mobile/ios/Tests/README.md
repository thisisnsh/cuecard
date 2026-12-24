# Card splitting and margins

Pure logic, run on the Mac from `cuecard-mobile/ios/CueCard`. Splitting uses UIKit colors, so it's built for Mac Catalyst:

```sh
SDK=$(xcrun --show-sdk-path --sdk macosx)
xcrun swiftc -target arm64-apple-ios17.0-macabi -sdk $SDK -Fsystem $SDK/System/iOSSupport/System/Library/Frameworks -I $SDK/System/iOSSupport/usr/lib/swift -L $SDK/System/iOSSupport/usr/lib/swift CueCard/Models/{CardSplitting,CueCards,CueCardRun,RichText,TeleprompterParser,AppColors}.swift ../Tests/CardSplittingTests.swift -o /tmp/cuecard-splitting-tests && /tmp/cuecard-splitting-tests
xcrun swiftc CueCard/Models/ReaderArea.swift ../Tests/ReaderAreaTests.swift -o /tmp/cuecard-area-tests && /tmp/cuecard-area-tests
```

They cover cutting text at new lines and blank lines, only splitting what was just typed or pasted, the cut at the cursor, the margins' limits, and the reading line staying between them. Dragging, focus and the keyboard need a device.

# Themes

Also pure logic, built for Mac Catalyst the same way, with the `SDK` from above:

```sh
xcrun swiftc -target arm64-apple-ios17.0-macabi -sdk $SDK -Fsystem $SDK/System/iOSSupport/System/Library/Frameworks -I $SDK/System/iOSSupport/usr/lib/swift -L $SDK/System/iOSSupport/usr/lib/swift CueCard/Models/{AppTheme,ThemePalette,AppColors,TeleprompterTimerState,RichText,TeleprompterParser,CueCards,CueCardRun}.swift ../Tests/ThemeTests.swift -o /tmp/cuecard-theme-tests && /tmp/cuecard-theme-tests
```

They cover the contrast of every theme that comes with the app and its cards being lighter than the rest, how a custom one is shown (hard-to-read text moved until it's readable, and Default standing in for a background on the wrong side), what's sent to a watch app from before themes, and saving a custom theme. How a theme looks needs a device.

# Library search

```sh
xcrun swiftc CueCard/Models/LibrarySearch.swift ../Tests/LibrarySearchTests.swift -o /tmp/cuecard-search-tests && /tmp/cuecard-search-tests
```

They cover how well a script matches (every word together, most in order, most in any order, then parts of words), punctuation and accents not mattering, which match comes first, and what's shown and picked out in a result.

# Camera quality validation

## Automated checks

Run from `cuecard-mobile/ios`:

```sh
xcrun swiftc CueCard/CueCard/Services/CameraSettings.swift Tests/CameraSettingsTests.swift -o /tmp/cuecard-camera-tests
/tmp/cuecard-camera-tests
xcodebuild -project CueCard/CueCard.xcodeproj -scheme CueCard -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

The executable tests compile the production settings model. They cover preserving saved preferences, decoding incomplete/unknown preferences, aperture round-tripping, landscape/portrait/square sensor dimensions, and Auto FPS constraints. They do not exercise AVFoundation hardware or assess image quality.

## Findings from the code audit

| Area | Previous behavior | Change |
| --- | --- | --- |
| New-install quality | 1080p SDR, standard stabilization | Prefer 4K HDR/HEVC, automatic stabilization; retain saved choices and expose individual controls |
| New front cameras | Discover only wide-angle for ordinary video; accept only landscape 16:9 formats | Prefer available ultra-wide front camera; accept portrait-native and supported square-to-16:9 formats |
| Cinematic depth | Real Cinematic capture, but no aperture control | Expose supported f-stops, clamp per format, show insufficient-light status |
| Cinematic focus | A tap immediately forced strong tracking | A tap allows automatic focus transitions; long press holds a focus plane |
| Ordinary focus | Smooth autofocus left off; no subject-area reset | Enable smooth autofocus and restore automatic focus/exposure after reframing, respecting locks |
| Low light | Frame duration always fixed | Offer supported Auto FPS without increasing the requested maximum frame rate |
| Stabilization | Format ranking could favor a non-binned format lacking the requested mode | Filter by requested stabilization before ranking; add automatic and enhanced options |
| Zoom | Abrupt button zoom; assumed 2× stop on every camera | Ramp lens-button zoom, use system display factors and native lens/crop stops |
| Lens selection | Movie output's default restricted switching | Allow automatic lens selection during recording on supported virtual cameras |
| Settings | Combined front/rear capabilities | Show choices for the active side and display effective capture settings |
| Playback | Automatic Photos delivery can stream a medium-quality iCloud version | Request the high-quality current rendered version |

Original movie files continue to go directly to Photos. Cinematic depth/metadata is preserved; the app does not flatten these files or apply a generic compression export. The pre-iOS-18 pause fallback uses passthrough export, and cannot capture Cinematic (which requires iOS 26).

## Required device comparison

Target reported by the user: iPhone 18 Pro Max, latest installed iOS. The paired phone was offline during development. Visual parity has **not** been established.

1. Record the exact model and iOS build. Match resolution, frame rate, HDR, stabilization crop, lens, framing, mirror setting, and Cinematic f-number between CueCard and Camera using the individual settings controls. Keep phone position, lighting, and subject distance fixed.
2. Front and rear, ordinary video: compare 4K/30 HDR and 1080p/30 SDR. Include fine text/hair, a bright window, skin tones, a moving face, and a near-to-far focus change. Verify preview orientation and full saved framing in portrait and landscape.
3. Front and rear, Cinematic: match resolution/rate/f-number. Check foreground and background blur, hair/glasses edges, automatic subject changes, tap-to-focus, long-press lock, and subsequent tap to release. Compare f/2.8 with f/8. Check Photos recognizes the take as Cinematic and allows depth edits.
4. Dim the scene: verify the Cinematic light notice appears and clears. Compare Auto FPS on/off at 30 and 60 fps; metadata should never show an unexpected higher capture rate. Explicit 24/25 fps and Cinematic must remain fixed-rate.
5. Rear zoom: record transitions across supported native stops, including near subjects and dim scenes. Check lens changes, brightness continuity, and button ramp smoothness. Front: check the wide view and orientation of the newer sensor; pinch should still allow digital zoom.
6. Switch cameras and Cinematic repeatedly, including 4K HDR → 1080p SDR → Cinematic → ordinary video. Verify available settings, active readout, focus reset, and no exception. Change depth before recording, then pause/resume a take and confirm both segments retain depth and audio.
7. Verify new captures in both Photos and CueCard Takes, including an iCloud-only take. Compare actual frame dimensions, codec, frame rate, HDR metadata, and bitrate/file size in addition to appearance. Do not judge HDR through an SDR screenshot.
8. Smoke-test a pre-iOS-26 phone and an older front camera: hide unsupported Cinematic, dynamic-aspect and enhanced features, keep ordinary capture working, and confirm old SDR preferences survive upgrading.

The native Camera app has additional policies and controls. This change addresses identifiable capture/configuration gaps; it does not establish identical processing, add Action mode, or implement a separate Cinematic editing UI.

References: [Apple Cinematic capture](https://developer.apple.com/videos/play/wwdc2025/319/), [Apple Center Stage front-camera capture](https://developer.apple.com/videos/play/wwdc2026/341/). API availability and preconditions were also checked against the installed iOS 27.1 SDK headers.
