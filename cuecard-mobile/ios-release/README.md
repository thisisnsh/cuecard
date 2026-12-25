# CueCard App Store screenshots

Run these commands in `cuecard-mobile/ios-release` on a Mac with Node 20 or newer, Xcode, the iOS 26.5 and watchOS 26.5 runtimes, and the local CueCard Firebase plist used for development. The desktop source must be available at `../../cuecard-desktop/src`.

```sh
npm ci
npx playwright install webkit
npm run screenshots
```

Open `output/review-en-US.png` to compare the platforms. Review the other four contact sheets before using the numbered PNGs under `output/<locale>/<device>/`. Keep past releases in a separate folder. This command regenerates the local files and never uploads them or changes the iCloud originals.

## Prompt for the next release

> Refresh CueCard's App Store screenshots using cuecard-mobile/ios-release. Read its README and check the current iOS, watchOS and Mac features. Keep the strongest existing stories, update any outdated screens and claims, and include the most important new feature. Use dummy data and the saved Bear Talk camera image. Build the disposable Xcode project and use simulators only for screenshot capture. Regenerate all five iPhone localizations plus English iPad, Watch and Mac. Check Apple's current screenshot sizes, inspect every review sheet for clipping, system notices, stale UI and legibility, fix any issues, and return links to the output and previews. Leave production sources and existing iCloud files alone. Do not submit to App Store Connect.

## Output

| Device | Pixels | Localizations |
| --- | --- | --- |
| iPhone 17 Pro Max | 1320 × 2868 | en-US, es-MX, fr-FR, pt-BR, ru |
| iPad Pro 13-inch | 2064 × 2752 | en-US |
| Apple Watch Series 11, 46 mm | 416 × 496 | en-US |
| Mac | 2560 × 1600 | en-US |

The [App Store Connect specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) list the accepted sizes. Watch files retain their original interface with no marketing frame. The iPhone captions and app language change by locale. Sample text, the Home Screen and the Watch inset stay in English.

## Editing and rerunning

- Change the copy and order in `headlines.json`, then adjust framing in `design.css`. Use `npm run render` to reuse local captures. The renderer checks dimensions, fits the headlines and writes opaque RGB files. Pass `npm run render -- mac` for a single platform preview. Rerun the full render for a combined English sheet.
- Change sample scripts, cards and the library in `stories.json`. The built-in image generator created `assets/studio.png` from `assets/studio.txt`. It replaces only the camera feed. Reuse this image or replace it with another portrait still before recapturing.
- Run `npm run mobile` for a fresh temporary Xcode build and capture. For a retry with existing builds use `node capture.mjs watch`, `node capture.mjs iphone` or `node capture.mjs ipad`. The iPhone Watch story needs a Watch capture too. Run `npm run desktop` for fresh Mac views. Follow with `npm run render`.
- `build.mjs` copies the Xcode project into `.work`, inserts the Swift fixtures there, and builds the simulator apps. If app code changes around a hook, the build stops with the file and pattern to update. Keep fixture code out of the shipping project. `capture.mjs` creates disposable devices and removes only those devices on exit. Set the runtime identifiers and simulator types there for a future Xcode release.
- The floating window uses the app's PiP page renderer in `Overlay.swift`, composited on a fresh simulator Home Screen because system screenshots can omit PiP. The Mac app protects its window from screen capture. `desktop.mjs` runs its actual HTML, CSS and JavaScript in Playwright WebKit with an in-memory Tauri store, mocked native services and no external requests. A sample workshop slide illustrates the floating reader.
- `.work/`, `captures/`, `output/` and `node_modules/` are ignored. The first two can be removed after rendering. With slow simulators increase the waits in `capture.mjs` if a launch transition or notification appears.
