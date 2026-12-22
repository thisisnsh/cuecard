package com.thisisnsh.cuecard.android.views

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.AppTheme
import com.thisisnsh.cuecard.android.models.CueFontFamily
import com.thisisnsh.cuecard.android.models.ThemeColor
import com.thisisnsh.cuecard.android.models.ThemeFont
import com.thisisnsh.cuecard.android.models.ThemePalette
import com.thisisnsh.cuecard.android.models.TimerStage
import com.thisisnsh.cuecard.android.services.SettingsService
import com.thisisnsh.cuecard.android.services.ThemePreference
import kotlinx.coroutines.launch

private const val THEME_SCREEN = "theme"
private const val THEME_EDITOR_SCREEN = "theme_editor"

// MARK: - Settings row

/**
 * The theme in use, leading to where it's picked. In Settings, in a reader's
 * settings and in the timer.
 */
@Composable
internal fun ThemeRow(screen: String, isDark: Boolean) {
    val context = LocalContext.current
    val settingsService = remember { SettingsService.getInstance(context) }
    val settings by settingsService.settings.collectAsState()
    var showing by remember { mutableStateOf(false) }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickableWithoutRipple {
                AnalyticsEvents.logButtonClick("settings_theme", screen)
                showing = true
            }
            .padding(horizontal = 20.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        SettingLabel(
            title = stringResource(R.string.theme),
            detail = stringResource(R.string.theme_row_detail),
            isDark = isDark,
            wraps = true,
            modifier = Modifier.weight(1f)
        )
        Spacer(modifier = Modifier.width(8.dp))
        Text(
            text = settings.theme.name,
            fontSize = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.blue(isDark),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        Icon(
            imageVector = Icons.AutoMirrored.Filled.KeyboardArrowRight,
            contentDescription = null,
            tint = AppColors.textSecondary(isDark),
            modifier = Modifier.size(20.dp)
        )
    }

    if (showing) {
        FullScreenDialog(onDismiss = { showing = false }) {
            ThemeView(settingsService = settingsService, onDismiss = { showing = false })
        }
    }
}

/** A screen of its own over whatever opened it, from a sheet as well as a screen. */
@Composable
internal fun FullScreenDialog(onDismiss: () -> Unit, content: @Composable () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    ) {
        Box(modifier = Modifier.fillMaxSize()) { content() }
    }
}

// MARK: - Picking a theme

/**
 * Every theme, the ones that come with the app and the user's own, and
 * whether the app is light or dark. A tap puts a theme on right away.
 */
@Composable
private fun ThemeView(settingsService: SettingsService, onDismiss: () -> Unit) {
    val isDark = LocalIsDarkTheme.current
    val scope = rememberCoroutineScope()
    val settings by settingsService.settings.collectAsState()
    val theme = settings.theme

    /** The theme open in the editor, and whether it's a new one. */
    var editing by remember { mutableStateOf<Pair<AppTheme, Boolean>?>(null) }
    var themeToDelete by remember { mutableStateOf<AppTheme?>(null) }

    fun use(choice: AppTheme) {
        // Built-in themes are named by ID, the same in every language. The
        // user's own names stay on the phone.
        AnalyticsEvents.logButtonClick(
            "use_theme", THEME_SCREEN,
            mapOf("theme" to if (choice.isBuiltIn) choice.id else "custom")
        )
        scope.launch { settingsService.update { it.copy(themeId = choice.id) } }
    }

    val myTheme = stringResource(R.string.my_theme)
    /** "My Theme", then "My Theme 2" and on. */
    fun newThemeName(): String {
        val taken = settings.customThemes.map { it.name }.toSet()
        if (myTheme !in taken) return myTheme
        return generateSequence(2) { it + 1 }.map { "$myTheme $it" }.first { it !in taken }
    }

    SettingsScreen(screen = THEME_SCREEN, title = stringResource(R.string.theme), onDismiss = onDismiss) {
        Box(modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp)) {
            ThemePreview(theme = theme, isDark = isDark)
        }

        SettingsSection(isDark = isDark) {
            MenuPickerRow(
                label = stringResource(R.string.appearance),
                detail = stringResource(R.string.theme_detail),
                options = ThemePreference.entries,
                selected = settings.themePreference,
                optionLabel = { it.displayName },
                isDark = isDark,
                onSelect = { preference ->
                    AnalyticsEvents.logButtonClick("theme_appearance", THEME_SCREEN)
                    scope.launch { settingsService.update { it.copy(themePreference = preference) } }
                }
            )
        }

        SettingsSection(isDark = isDark, title = stringResource(R.string.themes)) {
            ThemeGrid(themes = AppTheme.builtIns, selectedId = theme.id, isDark = isDark, onSelect = ::use)
        }

        SettingsSection(
            isDark = isDark,
            title = stringResource(R.string.my_themes),
            footer = stringResource(R.string.new_theme_footer)
        ) {
            for (custom in settings.customThemes) {
                CustomThemeRow(
                    theme = custom,
                    isSelected = custom.id == theme.id,
                    isDark = isDark,
                    onSelect = { use(custom) },
                    onEdit = {
                        AnalyticsEvents.logButtonClick("edit_theme", THEME_SCREEN)
                        editing = custom to false
                    },
                    onDelete = {
                        AnalyticsEvents.logButtonClick("delete_theme", THEME_SCREEN)
                        themeToDelete = custom
                    }
                )
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickableWithoutRipple {
                        AnalyticsEvents.logButtonClick("new_theme", THEME_SCREEN)
                        editing = theme.duplicate(newThemeName()) to true
                    }
                    .padding(horizontal = 20.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Filled.Add, contentDescription = null, tint = AppColors.blue(isDark), modifier = Modifier.size(20.dp))
                Spacer(modifier = Modifier.width(12.dp))
                Text(stringResource(R.string.new_theme), fontSize = 17.sp, color = AppColors.blue(isDark))
            }
        }
    }

    editing?.let { (edited, isNew) ->
        FullScreenDialog(onDismiss = { editing = null }) {
            ThemeEditor(
                theme = edited,
                isNew = isNew,
                onCancel = { editing = null },
                onSave = { saved ->
                    scope.launch { settingsService.update { it.keeping(saved) } }
                    editing = null
                }
            )
        }
    }

    themeToDelete?.let { doomed ->
        ConfirmDialog(
            title = stringResource(R.string.delete_theme_title),
            message = stringResource(R.string.delete_theme_message, doomed.name),
            confirmLabel = stringResource(R.string.delete),
            isDark = isDark,
            onDismiss = { themeToDelete = null },
            onConfirm = {
                AnalyticsEvents.logButtonClick("delete_theme_confirm", THEME_SCREEN)
                scope.launch { settingsService.update { it.removingTheme(doomed.id) } }
                themeToDelete = null
            }
        )
    }
}

/** The themes that come with the app, as many to a row as fit. */
@Composable
private fun ThemeGrid(themes: List<AppTheme>, selectedId: String, isDark: Boolean, onSelect: (AppTheme) -> Unit) {
    BoxWithConstraints(modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)) {
        val columns = maxOf(1, ((maxWidth + 12.dp) / (92.dp + 12.dp)).toInt())
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            themes.chunked(columns).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    row.forEach { theme ->
                        val isSelected = theme.id == selectedId
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clickableWithoutRipple { onSelect(theme) }
                                .semantics(mergeDescendants = true) {
                                    role = Role.Button
                                    selected = isSelected
                                },
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            ThemeSwatch(theme, isSelected, isDark, Modifier.fillMaxWidth().height(56.dp))
                            Text(
                                text = theme.name,
                                fontSize = 13.sp,
                                fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                                color = AppColors.textPrimary(isDark),
                                textAlign = TextAlign.Center
                            )
                        }
                    }
                    repeat(columns - row.size) { Spacer(modifier = Modifier.weight(1f)) }
                }
            }
        }
    }
}

/** A theme the user made: a tap on it uses it, and its menu edits or deletes it. */
@Composable
private fun CustomThemeRow(
    theme: AppTheme,
    isSelected: Boolean,
    isDark: Boolean,
    onSelect: () -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit
) {
    var menu by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .clickableWithoutRipple(onSelect)
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    selected = isSelected
                },
            verticalAlignment = Alignment.CenterVertically
        ) {
            ThemeSwatch(theme, isSelected, isDark, Modifier.size(width = 64.dp, height = 40.dp))
            Spacer(modifier = Modifier.width(12.dp))
            Text(
                text = theme.name,
                fontSize = 17.sp,
                fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                color = AppColors.textPrimary(isDark),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        TextButton(onClick = onEdit) {
            Text(stringResource(R.string.edit), color = AppColors.blue(isDark))
        }
        Box {
            val more = stringResource(R.string.more_options)
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clickableWithoutRipple { menu = true }
                    .semantics { contentDescription = more },
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Filled.MoreVert, contentDescription = null, tint = AppColors.textSecondary(isDark))
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = AppColors.sheet(isDark)) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.delete), color = AppColors.red(isDark)) },
                    onClick = {
                        menu = false
                        onDelete()
                    }
                )
            }
        }
    }
}

// MARK: - Editing a theme

/** Which of a theme's colors a row sets. */
private enum class ThemeColorSlot(val title: Int) {
    BACKGROUND(R.string.theme_background), SHEET(R.string.theme_sheet_background), CARD(R.string.theme_cards_and_tiles),
    TEXT(R.string.theme_text), SECONDARY_TEXT(R.string.theme_secondary_text), CUE(R.string.theme_cues),
    TIMER(R.string.timer), WARNING(R.string.warning), OVERTIME(R.string.overtime);

    val isSurface: Boolean get() = this == BACKGROUND || this == SHEET || this == CARD

    fun get(palette: ThemePalette): ThemeColor = when (this) {
        BACKGROUND -> palette.background
        SHEET -> palette.sheet
        CARD -> palette.card
        TEXT -> palette.text
        SECONDARY_TEXT -> palette.secondaryText
        CUE -> palette.cue
        TIMER -> palette.timer
        WARNING -> palette.warning
        OVERTIME -> palette.overtime
    }

    fun set(palette: ThemePalette, color: ThemeColor): ThemePalette = when (this) {
        BACKGROUND -> palette.copy(background = color)
        SHEET -> palette.copy(sheetColor = color)
        CARD -> palette.copy(cardColor = color)
        TEXT -> palette.copy(text = color)
        SECONDARY_TEXT -> palette.copy(secondaryText = color)
        CUE -> palette.copy(cue = color)
        TIMER -> palette.copy(timer = color)
        WARNING -> palette.copy(warning = color)
        OVERTIME -> palette.copy(overtime = color)
    }
}

/**
 * A theme's name, font and colors, with a preview that stays in view. Its
 * light and dark colors are set apart. Nothing changes until it's saved.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ThemeEditor(theme: AppTheme, isNew: Boolean, onCancel: () -> Unit, onSave: (AppTheme) -> Unit) {
    val appIsDark = LocalIsDarkTheme.current
    var edited by remember { mutableStateOf(theme) }
    /** Which of its colors are being set. */
    var editsDark by remember { mutableStateOf(appIsDark) }
    var picking by remember { mutableStateOf<ThemeColorSlot?>(null) }
    var choosingFont by remember { mutableStateOf(false) }
    val name = edited.name.trim()
    val palette = edited.palette(editsDark)

    LaunchedEffect(Unit) { AnalyticsEvents.logScreenView(THEME_EDITOR_SCREEN) }

    fun setColor(slot: ThemeColorSlot, color: ThemeColor) {
        edited = if (editsDark) edited.copy(dark = slot.set(edited.dark, color)) else edited.copy(light = slot.set(edited.light, color))
    }

    Scaffold(
        containerColor = AppColors.sheet(appIsDark),
        topBar = {
            TopAppBar(
                title = {
                    Text(
                        stringResource(if (isNew) R.string.new_theme else R.string.edit_theme),
                        fontSize = 17.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = AppColors.textPrimary(appIsDark)
                    )
                },
                navigationIcon = {
                    TextButton(onClick = {
                        AnalyticsEvents.logButtonClick("theme_cancel", THEME_EDITOR_SCREEN)
                        onCancel()
                    }) { Text(stringResource(R.string.cancel), color = AppColors.blue(appIsDark)) }
                },
                actions = {
                    TextButton(
                        enabled = name.isNotEmpty(),
                        onClick = {
                            AnalyticsEvents.logButtonClick(
                                "theme_save", THEME_EDITOR_SCREEN,
                                mapOf("new" to if (isNew) 1 else 0, "font" to edited.font.rawValue)
                            )
                            onSave(edited.copy(name = name))
                        }
                    ) {
                        Text(
                            stringResource(R.string.save),
                            fontWeight = FontWeight.SemiBold,
                            color = if (name.isNotEmpty()) AppColors.blue(appIsDark) else AppColors.textSecondary(appIsDark).copy(alpha = 0.5f)
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = AppColors.sheet(appIsDark))
            )
        }
    ) { padding ->
        Column(modifier = Modifier.fillMaxSize().padding(padding).imePadding()) {
            // The preview stays in view as the colors scroll under it.
            Box(modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
                ThemePreview(theme = edited, isDark = editsDark)
            }
            Column(modifier = Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                SettingsSection(isDark = appIsDark, title = stringResource(R.string.name)) {
                    OutlinedTextField(
                        value = edited.name,
                        onValueChange = { edited = edited.copy(name = it) },
                        placeholder = { Text(stringResource(R.string.theme_name)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp)
                    )
                }

                SettingsSection(isDark = appIsDark, footer = stringResource(R.string.theme_font_footer)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickableWithoutRipple { choosingFont = true }
                            .padding(horizontal = 20.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(stringResource(R.string.font), fontSize = 17.sp, color = AppColors.textPrimary(appIsDark), modifier = Modifier.weight(1f))
                        Text(edited.font.displayName, fontSize = 17.sp, color = AppColors.textSecondary(appIsDark), fontFamily = edited.font.fontFamily)
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = AppColors.textSecondary(appIsDark), modifier = Modifier.size(20.dp))
                    }
                }

                SettingsSection(isDark = appIsDark, footer = stringResource(R.string.theme_colors_footer)) {
                    SideToggle(editsDark = editsDark, isDark = appIsDark, onChange = { editsDark = it })
                }

                SettingsSection(isDark = appIsDark, title = stringResource(R.string.theme_surfaces)) {
                    listOf(ThemeColorSlot.BACKGROUND, ThemeColorSlot.SHEET, ThemeColorSlot.CARD).forEach { slot ->
                        ColorRow(slot, palette, editsDark, appIsDark) { picking = slot }
                    }
                }
                SettingsSection(isDark = appIsDark, title = stringResource(R.string.theme_script)) {
                    listOf(ThemeColorSlot.TEXT, ThemeColorSlot.SECONDARY_TEXT, ThemeColorSlot.CUE).forEach { slot ->
                        ColorRow(slot, palette, editsDark, appIsDark) { picking = slot }
                    }
                }
                SettingsSection(isDark = appIsDark, title = stringResource(R.string.timer)) {
                    listOf(ThemeColorSlot.TIMER, ThemeColorSlot.WARNING, ThemeColorSlot.OVERTIME).forEach { slot ->
                        ColorRow(slot, palette, editsDark, appIsDark) { picking = slot }
                    }
                }
                Spacer(modifier = Modifier.height(32.dp))
            }
        }
    }

    picking?.let { slot ->
        ColorPickerDialog(
            title = stringResource(slot.title),
            initial = slot.get(palette),
            isDark = appIsDark,
            onDismiss = { picking = null },
            onPick = { color ->
                setColor(slot, color)
                picking = null
            }
        )
    }

    if (choosingFont) {
        FontPickerDialog(current = edited.font, isDark = appIsDark, onDismiss = { choosingFont = false }) { font ->
            edited = edited.copy(font = font)
            choosingFont = false
        }
    }
}

/** Light or Dark: which of a theme's colors are being set. */
@Composable
private fun SideToggle(editsDark: Boolean, isDark: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .padding(horizontal = 20.dp, vertical = 4.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(AppColors.textSecondary(isDark).copy(alpha = 0.15f))
            .padding(2.dp)
    ) {
        listOf(false to R.string.theme_light, true to R.string.theme_dark).forEach { (dark, label) ->
            val isSelected = dark == editsDark
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(32.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (isSelected) AppColors.card(isDark) else Color.Transparent)
                    .clickableWithoutRipple { onChange(dark) }
                    .semantics {
                        role = Role.Tab
                        selected = isSelected
                    },
                contentAlignment = Alignment.Center
            ) {
                Text(
                    stringResource(label),
                    fontSize = 14.sp,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    color = AppColors.textPrimary(isDark)
                )
            }
        }
    }
}

/** One of a theme's colors, with a word on what's wrong with it, if anything. */
@Composable
private fun ColorRow(slot: ThemeColorSlot, palette: ThemePalette, editsDark: Boolean, isDark: Boolean, onClick: () -> Unit) {
    val value = slot.get(palette)
    val warning = warning(slot, palette, editsDark)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickableWithoutRipple(onClick)
            .padding(horizontal = 20.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(slot.title), fontSize = 17.sp, color = AppColors.textPrimary(isDark))
            warning?.let { Text(stringResource(it), fontSize = 13.sp, color = AppColors.red(isDark)) }
        }
        Box(
            modifier = Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(value.color)
                .border(1.dp, AppColors.textSecondary(isDark).copy(alpha = 0.35f), CircleShape)
        )
    }
}

private fun warning(slot: ThemeColorSlot, palette: ThemePalette, editsDark: Boolean): Int? {
    val value = slot.get(palette)
    if (slot.isSurface) {
        if (value.isDark != editsDark) return if (editsDark) R.string.too_light_for_dark else R.string.too_dark_for_light
        if (slot == ThemeColorSlot.SHEET && value == palette.background) return R.string.matches_background
        if (slot == ThemeColorSlot.CARD && (value == palette.background || value == palette.sheet)) return R.string.matches_background
        return null
    }
    val contrast = minOf(value.contrast(palette.background), value.contrast(palette.sheet), value.contrast(palette.card))
    return if (contrast < ThemeColor.READABLE_CONTRAST) R.string.hard_to_read else null
}

/** Every font a theme can have, each shown as itself. */
@Composable
private fun FontPickerDialog(current: ThemeFont, isDark: Boolean, onDismiss: () -> Unit, onPick: (ThemeFont) -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = AppColors.sheet(isDark),
        title = { Text(stringResource(R.string.font)) },
        text = {
            Column {
                ThemeFont.entries.forEach { font ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickableWithoutRipple { onPick(font) }
                            .padding(vertical = 12.dp)
                            .semantics { selected = font == current },
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            font.displayName,
                            fontSize = 17.sp,
                            fontFamily = font.fontFamily,
                            color = AppColors.textPrimary(isDark),
                            modifier = Modifier.weight(1f)
                        )
                        if (font == current) {
                            Icon(Icons.Filled.Check, contentDescription = null, tint = AppColors.blue(isDark), modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel), color = AppColors.blue(isDark)) }
        }
    )
}

/**
 * A color picked by hue, saturation and brightness, or typed as a hex code.
 * Android has no color picker of its own to hand.
 */
@Composable
private fun ColorPickerDialog(title: String, initial: ThemeColor, isDark: Boolean, onDismiss: () -> Unit, onPick: (ThemeColor) -> Unit) {
    val start = remember { FloatArray(3).also { android.graphics.Color.colorToHSV(0xFF000000.toInt() or initial.rgb, it) } }
    var hue by remember { mutableFloatStateOf(start[0]) }
    var saturation by remember { mutableFloatStateOf(start[1]) }
    var brightness by remember { mutableFloatStateOf(start[2]) }
    val color = ThemeColor(android.graphics.Color.HSVToColor(floatArrayOf(hue, saturation, brightness)) and 0xFFFFFF)
    var hex by remember { mutableStateOf(initial.hex) }
    LaunchedEffect(color) { if (ThemeColor.parse(hex) != color) hex = color.hex }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = AppColors.sheet(isDark),
        title = { Text(title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(56.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(color.color)
                        .border(1.dp, AppColors.textSecondary(isDark).copy(alpha = 0.35f), RoundedCornerShape(12.dp))
                )
                ColorSlider(stringResource(R.string.hue), hue, 0f..360f, isDark) { hue = it }
                ColorSlider(stringResource(R.string.saturation), saturation, 0f..1f, isDark) { saturation = it }
                ColorSlider(stringResource(R.string.brightness), brightness, 0f..1f, isDark) { brightness = it }
                OutlinedTextField(
                    value = hex,
                    onValueChange = { text ->
                        hex = text.take(7)
                        ThemeColor.parse(hex)?.let { parsed ->
                            val hsv = FloatArray(3)
                            android.graphics.Color.colorToHSV(0xFF000000.toInt() or parsed.rgb, hsv)
                            hue = hsv[0]
                            saturation = hsv[1]
                            brightness = hsv[2]
                        }
                    },
                    label = { Text(stringResource(R.string.hex_color)) },
                    singleLine = true,
                    textStyle = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Monospace),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, imeAction = ImeAction.Done),
                    modifier = Modifier.fillMaxWidth()
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onPick(color) }) { Text(stringResource(R.string.done), color = AppColors.blue(isDark)) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel), color = AppColors.blue(isDark)) }
        }
    )
}

@Composable
private fun ColorSlider(label: String, value: Float, range: ClosedFloatingPointRange<Float>, isDark: Boolean, onChange: (Float) -> Unit) {
    Column {
        Text(label, fontSize = 13.sp, color = AppColors.textSecondary(isDark))
        Slider(
            value = value,
            onValueChange = onChange,
            valueRange = range,
            colors = SliderDefaults.colors(
                thumbColor = AppColors.textPrimary(isDark),
                activeTrackColor = AppColors.green(isDark),
                inactiveTrackColor = AppColors.textSecondary(isDark).copy(alpha = 0.25f)
            )
        )
    }
}

// MARK: - Previews

/** The theme's page, card and sheet colors behind a sample script and timer. */
@Composable
private fun ThemePreview(theme: AppTheme, isDark: Boolean) {
    val palette = theme.shown(isDark)
    val line = stringResource(R.string.theme_preview_line)
    val cue = stringResource(R.string.theme_preview_cue)
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(palette.background.color)
            .border(1.dp, palette.secondaryText.color.copy(alpha = 0.25f), shape)
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = buildAnnotatedString {
                withStyle(SpanStyle(fontFamily = theme.font.fontFamily, fontSize = 22.sp, fontWeight = FontWeight.Medium, color = palette.text.color)) {
                    append(line)
                }
                append(" ")
                withStyle(SpanStyle(fontFamily = CueFontFamily, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = palette.cue.color)) {
                    append(cue)
                }
            },
            lineHeight = 28.sp,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(palette.card.color)
                .padding(10.dp)
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(palette.sheet.color)
                .padding(10.dp)
                .semantics(mergeDescendants = true) {},
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            listOf("2:45" to TimerStage.NORMAL, "0:10" to TimerStage.WARNING, "-0:05" to TimerStage.OVERTIME).forEach { (time, stage) ->
                Text(time, fontSize = 15.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, color = palette.color(stage).color)
            }
        }
    }
}

/** A theme at a glance: its light and dark side by side, each with its font and the color of its cues. */
@Composable
private fun ThemeSwatch(theme: AppTheme, isSelected: Boolean, isDark: Boolean, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(12.dp)
    val selectionColor = AppColors.blue(isDark)
    Box(modifier = modifier) {
        if (isSelected) {
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .padding(0.dp)
                    .offset(0.dp, 0.dp)
                    .border(2.dp, selectionColor, RoundedCornerShape(14.dp))
            )
        }
        Row(
            modifier = Modifier
                .matchParentSize()
                .padding(if (isSelected) 4.dp else 0.dp)
                .clip(shape)
                .border(0.5.dp, AppColors.textSecondary(isDark).copy(alpha = 0.35f), shape)
        ) {
            SwatchSide(theme, theme.shown(isDark = false), Modifier.weight(1f))
            SwatchSide(theme, theme.shown(isDark = true), Modifier.weight(1f))
        }
        if (isSelected) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = 5.dp, y = (-5).dp)
                    .size(18.dp)
                    .clip(CircleShape)
                    .background(selectionColor),
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Filled.Check, contentDescription = null, tint = AppColors.card(isDark), modifier = Modifier.size(11.dp))
            }
        }
    }
}

@Composable
private fun SwatchSide(theme: AppTheme, palette: ThemePalette, modifier: Modifier) {
    Box(
        modifier = modifier.fillMaxSize().background(palette.background.color),
        contentAlignment = Alignment.Center
    ) {
        Column(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .background(palette.card.color)
                .padding(4.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Text("Aa", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, fontFamily = theme.font.fontFamily, color = palette.text.color)
            Box(
                modifier = Modifier
                    .size(width = 18.dp, height = 4.dp)
                    .clip(CircleShape)
                    .background(palette.cue.color)
            )
        }
    }
}
