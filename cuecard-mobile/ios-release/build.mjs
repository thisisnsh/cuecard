// Patch a private copy so release builds never contain the fixtures or capture hooks.
import { cpSync, readFileSync, writeFileSync, rmSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('.', import.meta.url)));
const copy = '.work/CueCard';
rmSync(copy, { recursive: true, force: true });
cpSync('../ios/CueCard', copy, { recursive: true, filter: path => !path.endsWith('/xcuserdata') });
const read = file => readFileSync(file, 'utf8');
function patch(file, ...changes) {
  const path = copy + '/' + file + '.swift';
  let src = read(path);
  for (const [pattern, value] of changes) {
    const next = src.replace(pattern, () => value);
    if (next === src) throw Error('Update screenshot hook in ' + file + ' for ' + pattern);
    src = next;
  }
  writeFileSync(path, src);
}
patch('CueCard/CueCardApp',
  [/    var body: some Scene[\s\S]*?class AppDelegate/, `    init() { StoreScene.seed() }

    var body: some Scene {
        WindowGroup {
            StoreScene()
                .environmentObject(settingsService)
                .environmentObject(notifications)
                .preferredColorScheme(["camera", "reader"].contains(StoreScene.shot) ? .dark : .light)
                .themedFont()
        }
    }
}

class AppDelegate`],
  [/FirebaseApp.configure\(\)[\s\S]*?return true/, `FirebaseApp.configure()
        Analytics.setAnalyticsCollectionEnabled(false)
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(false)
        return true`],
  [/$/, '\n' + read('Mobile.swift').replace('STORIES_JSON', read('stories.json'))]);
patch('CueCard/Services/TeleprompterPiPManager', [/$/, '\n' + read('Overlay.swift')]);
patch('CueCard/Services/WalkthroughProgress', ['seen.contains(catalog.key(for: step))', 'true']);
patch('CueCard/Views/TeleprompterView', ['var showingCamera = false',
  'var showingCamera = ProcessInfo.processInfo.environment["SHOT"] == "camera"']);
patch('CueCard/Services/CameraRecorder', ['func prepare(scriptID: UUID?) async {',
  'func prepare(scriptID: UUID?) async {\n        if ProcessInfo.processInfo.environment["SHOT"] != nil { isReady = true; return }']);
patch('CueCard/Views/CameraRecordingView',
  [/CameraPreview\(session: recorder.capture.session,[\s\S]*?camera.preview = \$0 \}/,
   `GeometryReader { proxy in
            Image(uiImage: UIImage(contentsOfFile: URL.documentsDirectory.appendingPathComponent("studio.png").path)!)
                .resizable().scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }`]);
patch('CueCardWatch/WatchConnector', ['private(set) var phone:', 'var phone:']);
patch('CueCardWatch/CueCardWatchApp', ['WatchConnector.shared.activate()', 'seedWatch()'], [/$/, '\n@MainActor\n' + read('Watch.swift').replace('CARDS_JSON', JSON.stringify(JSON.parse(read('stories.json')).cards))]);
patch('CueCardWatch/WatchHomeView', ['var path: [Route] = []', `var path: [Route] = {
        switch ProcessInfo.processInfo.environment["SHOT"] {
        case "cards": return [.savedDeck(DeckStore.shared.decks[0].id)]
        case "remote": return [.teleprompter]
        default: return []
        }
    }()`]);

for (const [scheme, platform] of [['CueCard', 'iOS'], ['CueCardWatch', 'watchOS']]) {
  execFileSync('xcodebuild', ['-quiet', '-project', copy + '/CueCard.xcodeproj', '-scheme', scheme,
    '-configuration', 'Debug', '-derivedDataPath', '.work/DerivedData',
    '-destination', 'generic/platform=' + platform + ' Simulator', 'build'], { stdio: 'inherit' });
}
