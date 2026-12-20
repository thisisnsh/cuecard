import FirebaseAnalytics
import SwiftUI

// MARK: - Settings row

/// The theme in use, leading to where it's picked. On every page of Settings
/// but the camera's and the microphone's, and in the timer.
struct ThemeRow: View {
    @EnvironmentObject var settingsService: SettingsService
    let screen: String

    var body: some View {
        NavigationLink {
            ThemeView(settingsService: settingsService)
                .onAppear { AnalyticsEvents.logButtonClick("settings_theme", screen: screen) }
        } label: {
            HStack(spacing: 8) {
                SettingLabel("Theme", detail: "Light or dark, colors and font.", wraps: true)
                Spacer(minLength: 0)
                Text(verbatim: settingsService.settings.theme.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Picking a theme

/// Every theme, the ones that come with the app and the user's own, and
/// whether the app is light or dark. A tap puts a theme on right away.
struct ThemeView: View {
    // Passed on by hand: a pushed page may not get the sheet's environment.
    @ObservedObject var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric private var swatchWidth: CGFloat = 92

    /// The theme open in the editor.
    @State private var editing: AppTheme?
    @State private var themeToDelete: AppTheme?

    private static let screen = "theme"

    private var settings: TeleprompterSettings { settingsService.settings }
    private var theme: AppTheme { settings.theme }

    var body: some View {
        ThemedList {
            Section {
                ThemePreview(theme: theme, colorScheme: colorScheme)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(theme.palette(for: colorScheme).background.color)
            }

            Section {
                Picker(selection: $settingsService.settings.themePreference.loggingClicks("theme_appearance", screen: Self.screen)) {
                    ForEach(ThemePreference.allCases, id: \.self) { preference in
                        Text(preference.displayName).tag(preference)
                    }
                } label: {
                    SettingLabel("Appearance", detail: "Light, dark, or match your iPhone.")
                }
            }

            Section("Themes") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: swatchWidth), spacing: 12)], spacing: 16) {
                    ForEach(AppTheme.builtIns) { theme in
                        Button { use(theme) } label: {
                            VStack(spacing: 6) {
                                ThemeSwatch(theme: theme, isSelected: theme.id == self.theme.id)
                                    .frame(height: 56)
                                Text(verbatim: theme.name)
                                    .font(.theme(.footnote))
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxHeight: .infinity, alignment: .top)
                            .contentShape(Rectangle())
                        }
                        // Plain, so each has a tap of its own in the row.
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: theme.name))
                        .accessibilityAddTraits(theme.id == self.theme.id ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.vertical, 8)
            }

            Section {
                ForEach(settings.customThemes) { theme in
                    customRow(theme)
                }
                Button {
                    AnalyticsEvents.logButtonClick("new_theme", screen: Self.screen)
                    editing = theme.copy(named: newThemeName)
                } label: {
                    Label("New Theme", systemImage: "plus")
                }
                .foregroundStyle(.tint)
            } header: {
                Text("My Themes")
            } footer: {
                Text("A new theme starts as a copy of the one you're using.")
            }
        }
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { theme in
            ThemeEditor(theme: theme, isNew: !settings.customThemes.contains { $0.id == theme.id },
                        colorScheme: colorScheme) { edited in
                settingsService.settings.keep(edited)
            }
        }
        .confirmationDialog("Delete Theme?", isPresented: Binding(
            get: { themeToDelete != nil },
            set: { if !$0 { themeToDelete = nil } }
        ), titleVisibility: .visible, presenting: themeToDelete) { theme in
            Button("Delete", role: .destructive) {
                AnalyticsEvents.logButtonClick("delete_theme_confirm", screen: Self.screen)
                withAnimation { settingsService.settings.removeTheme(id: theme.id) }
            }
        } message: { theme in
            Text("“\(theme.name)” will be deleted.", comment: "Asked before deleting a theme the user made")
        }
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "ThemeView"
            ])
        }
    }

    /// A theme the user made: a tap on it uses it, and Edit opens it.
    private func customRow(_ theme: AppTheme) -> some View {
        let isSelected = theme.id == self.theme.id
        return HStack(spacing: 12) {
            Button { use(theme) } label: {
                HStack(spacing: 12) {
                    ThemeSwatch(theme: theme, isSelected: isSelected)
                        .frame(width: 64, height: 40)
                    Text(verbatim: theme.name)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: theme.name))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)

            Button("Edit") {
                AnalyticsEvents.logButtonClick("edit_theme", screen: Self.screen)
                editing = theme
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tint)
        }
        .swipeActions {
            Button {
                AnalyticsEvents.logButtonClick("delete_theme", screen: Self.screen)
                themeToDelete = theme
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(AppColors.red(for: colorScheme))
        }
    }

    private func use(_ theme: AppTheme) {
        // Built-in themes are named by ID, the same in every language. The
        // user's own names stay on the iPhone.
        let isBuiltIn = AppTheme.builtIns.contains { $0.id == theme.id }
        AnalyticsEvents.logButtonClick("use_theme", screen: Self.screen, parameters: ["theme": isBuiltIn ? theme.id : "custom"])
        settingsService.settings.themeID = theme.id
    }

    /// "My Theme", then "My Theme 2" and on.
    private var newThemeName: String {
        let name = String(localized: "My Theme", comment: "What a new theme is called until it's named")
        let taken = Set(settings.customThemes.map(\.name))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name
    }
}

// MARK: - Editing a theme

/// A theme's name, font and colors, with a preview that stays in view. Its
/// light and dark colors are set apart. Nothing changes until it's saved.
private struct ThemeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let isNew: Bool
    let onSave: (AppTheme) -> Void

    @State private var theme: AppTheme
    /// Which of its colors are being set.
    @State private var side: ColorScheme
    private let original: AppTheme

    private static let screen = "theme_editor"

    init(theme: AppTheme, isNew: Bool, colorScheme: ColorScheme, onSave: @escaping (AppTheme) -> Void) {
        self.isNew = isNew
        self.onSave = onSave
        original = theme
        _theme = State(initialValue: theme)
        _side = State(initialValue: colorScheme)
    }

    private var name: String { theme.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var palette: Binding<ThemePalette> { side == .dark ? $theme.dark : $theme.light }

    var body: some View {
        NavigationStack {
            ThemedList {
                Section("Name") {
                    TextField("Theme Name", text: $theme.name)
                        .submitLabel(.done)
                }

                Section {
                    // A page of its own, where each font shows as itself.
                    NavigationLink {
                        ThemeFontList(selection: $theme.font)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Font")
                            Spacer(minLength: 0)
                            Text(verbatim: theme.font.displayName)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } footer: {
                    Text("For the whole app. Cues keep a narrow font of their own, so they stand out.")
                }

                Section {
                    Picker("Colors", selection: $side) {
                        Text("Light").tag(ColorScheme.light)
                        Text("Dark").tag(ColorScheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("A theme has colors for when the app is light, and for when it's dark.")
                }

                Section("Script") {
                    colorRow("Background", \.background)
                    colorRow("Text", \.text)
                    colorRow("Secondary Text", \.secondaryText)
                    colorRow("Cues", \.cue)
                }

                Section("Timer") {
                    colorRow("Countdown", \.countdown)
                    colorRow("Normal", \.normal)
                    colorRow("Warning", \.warning)
                    colorRow("Overtime", \.overtime)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .top, spacing: 0) {
                ThemePreview(theme: theme, colorScheme: side)
                    .background(palette.wrappedValue.background.color)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.separator, lineWidth: 0.5))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(AppColors.background(for: colorScheme))
            }
            .navigationTitle(isNew ? "New Theme" : "Edit Theme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        AnalyticsEvents.logButtonClick("theme_cancel", screen: Self.screen)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        AnalyticsEvents.logButtonClick("theme_save", screen: Self.screen,
                                                       parameters: ["new": isNew ? 1 : 0, "font": theme.font.rawValue])
                        theme.name = name
                        onSave(theme)
                        dismiss()
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(theme != original)
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "ThemeEditor"
            ])
        }
    }

    private func colorRow(_ title: LocalizedStringKey, _ color: WritableKeyPath<ThemePalette, ThemeColor>) -> some View {
        let selection = Binding(
            get: { palette.wrappedValue[keyPath: color].color },
            set: { palette.wrappedValue[keyPath: color] = ThemeColor($0) }
        )
        return ColorPicker(selection: selection, supportsOpacity: false) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let warning = warning(for: color) {
                    Text(warning)
                        .font(.theme(.footnote))
                        .foregroundStyle(AppColors.red(for: colorScheme))
                }
            }
        }
    }

    /// What's wrong with a color where it is. The app's bars and sheets are
    /// light or dark with it, so a side's background has to match.
    private func warning(for color: WritableKeyPath<ThemePalette, ThemeColor>) -> LocalizedStringKey? {
        let palette = palette.wrappedValue
        if color == \.background {
            guard palette.background.isDark != (side == .dark) else { return nil }
            return side == .dark ? "Too light for Dark" : "Too dark for Light"
        }
        // The script is on the background, and cards are on their own.
        let contrast = min(palette[keyPath: color].contrast(with: palette.background),
                           palette[keyPath: color].contrast(with: palette.card))
        return contrast < ThemeColor.readableContrast ? "Hard to read" : nil
    }
}

/// Every font a theme can have, each shown as itself. A tap picks it and goes
/// back to the theme.
private struct ThemeFontList: View {
    @Binding var selection: ThemeFont
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ThemedList {
            ForEach(ThemeFont.allCases) { font in
                Button {
                    selection = font
                    dismiss()
                } label: {
                    HStack {
                        Text(verbatim: font.displayName)
                            .font(font.font(ofSize: 17))
                            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        Spacer(minLength: 8)
                        if font == selection {
                            Image(systemName: "checkmark")
                                .font(.theme(.body).weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(font == selection ? .isSelected : [])
            }
        }
        .navigationTitle("Font")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension ThemeColor {
    /// A color from the picker, which can be in a wider gamut than sRGB.
    init(_ color: Color) {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: red, green: green, blue: blue)
    }
}

// MARK: - Previews

/// A few words of a script in a theme, with a cue, and the timer at each of
/// its stages. It has no background of its own.
private struct ThemePreview: View {
    let theme: AppTheme
    let colorScheme: ColorScheme

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        VStack(alignment: .leading, spacing: 12) {
            (Text("Good morning, and thank you for being here.", comment: "Sample line of a script, in the preview of a theme")
                .font(theme.font.font(ofSize: 22))
                .foregroundColor(palette.text.color)
             + Text(verbatim: " ")
             + Text("smile", comment: "Sample cue in a script, in the preview of a theme")
                .font(.system(size: 18, weight: .semibold))
                .fontWidth(.condensed)
                .foregroundColor(palette.cue.color))
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                time("0:03", .countdown)
                Spacer(minLength: 4)
                time("2:45", .normal)
                Spacer(minLength: 4)
                time("0:10", .warning)
                Spacer(minLength: 4)
                time("-0:05", .overtime)
            }
            .accessibilityHidden(true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func time(_ time: String, _ stage: TeleprompterTimerState.Stage) -> some View {
        Text(verbatim: time)
            .font(.system(size: 15, weight: .bold, design: .monospaced))
            .foregroundStyle(theme.palette(for: colorScheme).color(of: stage).color)
    }
}

/// A theme at a glance: its light and dark side by side, each with its font
/// and the color of its cues.
private struct ThemeSwatch: View {
    let theme: AppTheme
    let isSelected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 0) {
            side(theme.light)
            side(theme.dark)
        }
        .clipShape(shape)
        .overlay(shape.stroke(.separator, lineWidth: 0.5))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 2.5)
                    .padding(-4)
            }
        }
    }

    private func side(_ palette: ThemePalette) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: "Aa")
                .font(theme.font.font(ofSize: 17, weight: .semibold))
                .foregroundStyle(palette.text.color)
            Capsule()
                .fill(palette.cue.color)
                .frame(width: 18, height: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background.color)
    }
}

#Preview {
    NavigationStack {
        ThemeView(settingsService: .shared)
    }
}
