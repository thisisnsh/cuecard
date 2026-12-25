// simctl can omit system-composited PiP. Export the app's own page separately.
extension TeleprompterPiPManager {
    static func exportPage(text: String, settings: TeleprompterSettings) {
        let page = TeleprompterOverlayRenderer(text: text, settings: settings, marginShare: 0,
                                              timerDuration: settings.timerDurationSeconds,
                                              palette: settings.theme.shown(in: .light))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        let image = UIGraphicsImageRenderer(size: page.logicalSize, format: format).image { context in
            page.draw(in: context.cgContext, linePosition: 3,
                      state: TeleprompterPlaybackState(elapsedTime: 14),
                      readsFromTop: false, isMirrored: false, isFlippedVertically: false)
        }
        try! image.pngData()!.write(to: URL.documentsDirectory.appendingPathComponent("overlay.png"))
    }
}
