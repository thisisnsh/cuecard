/**
 * Theme: every theme, the ones that come with the app and the user's own, and
 * whether the app is light or dark. A click puts a theme on right away.
 *
 * A theme of one's own starts as a copy of the one in use, and is edited on a
 * page of its own: its name, its font, and its colors for light and for dark,
 * with a preview that stays in view. Nothing changes until it's saved.
 */

import { t } from './i18n.js';
import { icon } from './icons.js';
import {
  BUILT_IN_THEMES,
  FONTS,
  READABLE_CONTRAST,
  cardOf,
  contrast,
  copyTheme,
  fontById,
  fontName,
  hexColor,
  isBuiltIn,
  isDark,
  sheetOf,
  shown,
  stageColor,
} from './themes.js';
import { currentTheme, keepTheme, onSettingsChange, removeTheme, setSetting, settings, showsDark } from './settings.js';
import { isMac, trackClick, trackScreen } from './tauri.js';
import * as ui from './ui.js';

const esc = ui.escapeHtml;
const SCREEN = 'theme';

/** The colors a theme is edited by, in the order the phone lists them. */
const COLOR_GROUPS = [
  [t('Surfaces'), [['background', t('Background')], ['sheetColor', t('Sheet Background')], ['cardColor', t('Cards and Tiles')]]],
  [t('Script'), [['text', t('Text')], ['secondaryText', t('Secondary Text')], ['cue', t('Cues')]]],
  [t('Timer'), [['timer', t('Timer')], ['warning', t('Warning')], ['overtime', t('Overtime')]]],
];

const APPEARANCES = [['system', t('System')], ['light', t('Light')], ['dark', t('Dark')]];

// =============================================================================
// DRAWING A THEME
// =============================================================================

/** The theme's page, card and sheet colors behind a sample script and timer. */
function previewHtml(theme, dark) {
  const side = shown(theme, dark);
  const font = fontById(theme.font).stack;
  return `
    <div class="theme-preview" style="background: ${side.background}; border-color: ${side.secondaryText}40">
      <p class="theme-preview-line" style="background: ${cardOf(side)}; color: ${side.text}; font-family: ${esc(font)}">
        ${t('Good morning, and thank you for being here.')}
        <span class="theme-preview-cue" style="color: ${side.cue}">${t('smile')}</span>
      </p>
      <div class="theme-preview-timer" style="background: ${sheetOf(side)}" aria-hidden="true">
        <span style="color: ${stageColor(side, 'normal')}">2:45</span>
        <span style="color: ${stageColor(side, 'warning')}">0:10</span>
        <span style="color: ${stageColor(side, 'overtime')}">-0:05</span>
      </div>
    </div>`;
}

/** A theme at a glance: its light and dark side by side, each with its font
 *  and the color of its cues. */
function swatchHtml(theme, isSelected) {
  const side = (palette) => `
    <span class="theme-swatch-side" style="background: ${palette.background}">
      <span class="theme-swatch-card" style="background: ${cardOf(palette)}">
        <span class="theme-swatch-aa" style="color: ${palette.text}; font-family: ${esc(fontById(theme.font).stack)}">Aa</span>
        <span class="theme-swatch-cue" style="background: ${palette.cue}"></span>
      </span>
    </span>`;
  return `
    <span class="theme-swatch${isSelected ? ' is-selected' : ''}">
      ${side(shown(theme, false))}${side(shown(theme, true))}
      <span class="theme-swatch-check">${icon('check', 10, 3)}</span>
    </span>`;
}

// =============================================================================
// PICKING A THEME
// =============================================================================

/** @param from Where it was opened from, for analytics. */
export function openThemeSheet({ from = 'settings' } = {}) {
  trackClick('settings_theme', from);
  trackScreen(SCREEN);

  let editing = null;
  const sheet = ui.presentSheet({
    title: t('Theme'),
    className: 'theme-sheet',
    onClose: () => unsubscribe(),
  });

  // ---------------------------------------------------------------------------
  // THE LIST
  // ---------------------------------------------------------------------------

  function renderList() {
    const theme = currentTheme();
    const dark = showsDark();
    sheet.body.innerHTML = `
      <div class="sheet-page">
        <section class="group">${previewHtml(theme, dark)}</section>

        <section class="group">
          <div class="cells">
            <div class="cell">
              <span class="cell-label">
                <span class="cell-title">${t('Appearance')}</span>
                <span class="cell-sub">${t('Light, dark, or match your computer.')}</span>
              </span>
              <div class="segmented" data-role="appearance" role="group" aria-label="${t('Appearance')}">
                ${APPEARANCES.map(([value, label]) => `
                  <button class="segment${settings.theme === value ? ' is-selected' : ''}" data-value="${value}">${label}</button>`).join('')}
              </div>
            </div>
          </div>
        </section>

        <section class="group">
          <h3 class="group-title">${t('Themes')}</h3>
          <div class="cells">
            <div class="theme-grid">
              ${BUILT_IN_THEMES.map((option) => `
                <button class="theme-tile${option.id === theme.id ? ' is-selected' : ''}" data-use="${option.id}"
                  aria-label="${esc(option.name)}" aria-pressed="${option.id === theme.id}">
                  ${swatchHtml(option, option.id === theme.id)}
                  <span class="theme-tile-name">${esc(option.name)}</span>
                </button>`).join('')}
            </div>
          </div>
        </section>

        <section class="group">
          <h3 class="group-title">${t('My Themes')}</h3>
          <div class="cells">
            ${settings.customThemes.map((option) => `
              <div class="cell theme-row${option.id === theme.id ? ' is-selected' : ''}">
                <button class="theme-row-use" data-use="${esc(option.id)}" aria-pressed="${option.id === theme.id}">
                  ${swatchHtml(option, option.id === theme.id)}
                  <span class="cell-title">${esc(option.name)}</span>
                </button>
                <button class="text-btn" data-edit="${esc(option.id)}">${t('Edit')}</button>
                <button class="icon-btn is-small is-destructive" data-delete="${esc(option.id)}" aria-label="${t('Delete “%@”', esc(option.name))}"
                  title="${t('Delete')}">${icon('trash', 13)}</button>
              </div>`).join('')}
            <button class="cell is-action" data-role="new">
              <span class="cell-title is-tinted theme-new">${icon('plus', 13, 2.2)}${t('New Theme')}</span>
            </button>
          </div>
          <p class="group-footer">${t("A new theme starts as a copy of the one you're using.")}</p>
        </section>
      </div>`;
  }

  /** "My Theme", then "My Theme 2" and on. */
  function newThemeName() {
    const taken = new Set(settings.customThemes.map((t) => t.name));
    const name = t('My Theme');
    if (!taken.has(name)) return name;
    for (let n = 2; ; n += 1) if (!taken.has(`${name} ${n}`)) return `${name} ${n}`;
  }

  function use(id) {
    // Built-in themes are named by ID. The user's own names stay on the computer.
    trackClick('use_theme', SCREEN, { theme: isBuiltIn(id) ? id : 'custom' });
    void setSetting('themeId', id, { track: false });
  }

  async function confirmDelete(id) {
    const theme = settings.customThemes.find((t) => t.id === id);
    if (!theme) return;
    trackClick('delete_theme', SCREEN);
    const sure = await ui.confirmAction({
      title: t('Delete Theme?'),
      message: t('“%@” will be deleted.', theme.name),
      confirmLabel: t('Delete'),
      destructive: true,
    });
    if (!sure) return;
    trackClick('delete_theme_confirm', SCREEN);
    await removeTheme(id);
  }

  // ---------------------------------------------------------------------------
  // EDITING
  // ---------------------------------------------------------------------------

  /** Open a theme on a page of its own: a copy of it, until it's saved. */
  function edit(theme, isNew) {
    trackScreen('theme_editor');
    editing = {
      theme: structuredClone(theme),
      original: JSON.stringify(theme),
      isNew,
      dark: showsDark(),
      choosingFont: false,
    };
    sheet.setTitle(isNew ? t('New Theme') : t('Edit Theme'));
    sheet.setBack(t('Cancel'), async () => {
      const changed = JSON.stringify(editing.theme) !== editing.original;
      if (changed) {
        const sure = await ui.confirmAction({
          title: t('Discard Changes?'),
          message: t('Your changes to this theme are lost.'),
          confirmLabel: t('Discard'),
          destructive: true,
        });
        if (!sure) return;
      }
      trackClick('theme_cancel', 'theme_editor');
      closeEditor();
    });
    renderEditor();
  }

  function closeEditor() {
    editing = null;
    sheet.setTitle(t('Theme'));
    sheet.setBack(null);
    sheet.setDone(null);
    renderList();
  }

  async function save() {
    const name = editing.theme.name.trim();
    if (!name) return;
    trackClick('theme_save', 'theme_editor', { new: editing.isNew ? 1 : 0, font: editing.theme.font });
    editing.theme.name = name;
    await keepTheme(editing.theme);
    closeEditor();
  }

  /** What's wrong with a color, if anything, as the phone warns of it. */
  function warning(key, palette, dark) {
    const value = key === 'sheetColor' ? sheetOf(palette) : key === 'cardColor' ? cardOf(palette) : palette[key];
    if (key === 'background' || key === 'sheetColor' || key === 'cardColor') {
      if (isDark(value) !== dark) return dark ? t('Too light for Dark') : t('Too dark for Light');
      if (key === 'sheetColor' && value === palette.background) return t('Matches Background');
      if (key === 'cardColor' && (value === palette.background || value === sheetOf(palette))) return t('Matches Background');
      return '';
    }
    const least = Math.min(contrast(value, palette.background), contrast(value, sheetOf(palette)), contrast(value, cardOf(palette)));
    return least < READABLE_CONTRAST ? t('Hard to read') : '';
  }

  function colorOf(key, palette) {
    if (key === 'sheetColor') return sheetOf(palette);
    if (key === 'cardColor') return cardOf(palette);
    return palette[key];
  }

  function renderEditor() {
    const { theme, dark } = editing;
    const palette = dark ? theme.dark : theme.light;
    sheet.setDone(t('Save'), () => void save(), { disabled: !theme.name.trim() });

    sheet.body.innerHTML = `
      <div class="theme-editor-preview" data-role="preview">${previewHtml(theme, dark)}</div>
      <div class="sheet-page">
        <section class="group">
          <h3 class="group-title">${t('Name')}</h3>
          <div class="cells">
            <div class="cell">
              <input class="text-field" data-role="name" type="text" maxlength="40" placeholder="${t('Theme Name')}"
                value="${ui.escapeAttribute(theme.name)}" aria-label="${t('Theme Name')}" spellcheck="false">
            </div>
          </div>
        </section>

        <section class="group">
          <h3 class="group-title">${t('Font')}</h3>
          <div class="cells">
            ${FONTS.map((font) => `
              <button class="cell is-action" data-font="${font.id}" aria-pressed="${font.id === theme.font}">
                <span class="cell-title theme-font-name" style="font-family: ${esc(font.stack)}">${esc(fontName(font.id, isMac))}</span>
                <span class="theme-font-check"${font.id === theme.font ? '' : ' hidden'}>${icon('check', 14, 2.4)}</span>
              </button>`).join('')}
          </div>
          <p class="group-footer">${t('For the whole app. Cues keep a narrow font of their own, so they stand out.')}</p>
        </section>

        <section class="group">
          <div class="theme-side-picker">
            <div class="segmented is-wide" data-role="side" role="group" aria-label="${t('Colors')}">
              <button class="segment${dark ? '' : ' is-selected'}" data-value="light">${t('Light')}</button>
              <button class="segment${dark ? ' is-selected' : ''}" data-value="dark">${t('Dark')}</button>
            </div>
          </div>
          <p class="group-footer">${t("A theme has colors for when the app is light, and for when it's dark.")}</p>
        </section>

        ${COLOR_GROUPS.map(([title, rows]) => `
          <section class="group">
            <h3 class="group-title">${title}</h3>
            <div class="cells">
              ${rows.map(([key, label]) => {
                const problem = warning(key, palette, dark);
                return `
                  <label class="cell theme-color-row">
                    <span class="cell-label">
                      <span class="cell-title">${label}</span>
                      <span class="cell-sub is-warning" data-warning="${key}"${problem ? '' : ' hidden'}>${problem}</span>
                    </span>
                    <input type="color" class="color-well" data-color="${key}" value="${colorOf(key, palette).toLowerCase()}"
                      aria-label="${label}">
                  </label>`;
              }).join('')}
            </div>
          </section>`).join('')}
      </div>`;
  }

  /** A color moved: the preview and the warnings follow, without redrawing
   *  the page under the picker. */
  function refreshEditor() {
    const { theme, dark } = editing;
    const palette = dark ? theme.dark : theme.light;
    sheet.body.querySelector('[data-role="preview"]').innerHTML = previewHtml(theme, dark);
    sheet.body.querySelectorAll('[data-warning]').forEach((el) => {
      const problem = warning(el.dataset.warning, palette, dark);
      el.textContent = problem;
      el.hidden = !problem;
    });
    sheet.setDone(t('Save'), () => void save(), { disabled: !theme.name.trim() });
  }

  // ---------------------------------------------------------------------------
  // CLICKS
  // ---------------------------------------------------------------------------

  sheet.body.addEventListener('click', (event) => {
    const target = event.target;
    if (editing) {
      const font = target.closest('[data-font]');
      if (font) {
        editing.theme.font = font.dataset.font;
        sheet.body.querySelectorAll('[data-font]').forEach((row) => {
          const on = row.dataset.font === editing.theme.font;
          row.setAttribute('aria-pressed', String(on));
          row.querySelector('.theme-font-check').hidden = !on;
        });
        refreshEditor();
        return;
      }
      const side = target.closest('[data-role="side"] .segment');
      if (side) {
        editing.dark = side.dataset.value === 'dark';
        const scroll = sheet.body.scrollTop;
        renderEditor();
        sheet.body.scrollTop = scroll;
      }
      return;
    }

    const appearance = target.closest('[data-role="appearance"] .segment');
    if (appearance) {
      trackClick('theme_appearance', SCREEN);
      void setSetting('theme', appearance.dataset.value);
      return;
    }
    const usable = target.closest('[data-use]');
    if (usable) return use(usable.dataset.use);
    const editable = target.closest('[data-edit]');
    if (editable) {
      const theme = settings.customThemes.find((t) => t.id === editable.dataset.edit);
      if (theme) {
        trackClick('edit_theme', SCREEN);
        edit(theme, false);
      }
      return;
    }
    const deletable = target.closest('[data-delete]');
    if (deletable) return void confirmDelete(deletable.dataset.delete);
    if (target.closest('[data-role="new"]')) {
      trackClick('new_theme', SCREEN);
      edit(copyTheme(currentTheme(), newThemeName()), true);
    }
    return undefined;
  });

  sheet.body.addEventListener('input', (event) => {
    if (!editing) return;
    const target = event.target;
    if (target.matches('[data-role="name"]')) {
      editing.theme.name = target.value;
      sheet.setDone(t('Save'), () => void save(), { disabled: !target.value.trim() });
      return;
    }
    const key = target.dataset?.color;
    const color = key && hexColor(target.value);
    if (!color) return;
    const palette = editing.dark ? editing.theme.dark : editing.theme.light;
    palette[key] = color;
    refreshEditor();
  });

  sheet.body.addEventListener('keydown', (event) => {
    if (editing && event.key === 'Enter' && event.target.matches('[data-role="name"]')) event.target.blur();
  });

  // The list follows the theme and appearance, wherever they were changed.
  const unsubscribe = onSettingsChange((key) => {
    if (editing) return;
    if (['theme', 'themeId', 'customThemes', '*'].includes(key)) renderList();
  });

  renderList();
}
