/**
 * The settings the phone app keeps, plus the few a window has that a phone
 * does not. Each one is stored under its own key, applied the moment it
 * changes, and read back by whoever needs it.
 *
 * Teleprompter and Cards each keep their own text sizes and timer, as they do
 * on the phone. The theme, its colors and font, is the whole app's.
 */

import { t } from './i18n.js';
import { getStored, setStored, setInvisible, trackSetting } from './tauri.js';
import { BUILT_IN_THEMES, CLASSIC, applyTheme as paintTheme, sanitizeTheme } from './themes.js';

/** The script as it scrolls, or a card as it's read. */
export const VIEWER_SIZE_PRESETS = [
  { label: 'XS', value: 20 },
  { label: 'S', value: 24 },
  { label: 'M', value: 28 },
  { label: 'L', value: 34 },
  { label: 'XL', value: 40 },
];

/** The script as it's written. */
export const EDITOR_SIZE_PRESETS = [
  { label: 'XS', value: 12 },
  { label: 'S', value: 14 },
  { label: 'M', value: 16 },
  { label: 'L', value: 20 },
  { label: 'XL', value: 24 },
];

export const VIEWER_SIZE_RANGE = [16, 72];
export const EDITOR_SIZE_RANGE = [12, 40];
/** The speeds a typed lines-a-minute figure is held to. */
export const LPM_RANGE = [1, 300];
/** The delays a typed countdown is held to. */
export const COUNTDOWN_RANGE = [0, 60];
/** How far the window's background goes, from barely there to solid. It is
 *  only ever the background: the script on it stays as it is. */
export const OPACITY_RANGE = [5, 100];
/** How the teleprompter sets its lines. Left follows the script's language. */
export const TEXT_ALIGNMENTS = ['left', 'center', 'right'];
/** How far the script sits in from each side of the teleprompter, in pixels. */
export const SCRIPT_MARGIN_RANGE = [24, 400];
/** How far a card being read sits in from each side of the window, in pixels.
 *  The least is the room it always had. */
export const CARDS_MARGIN_RANGE = [20, 400];
/** What starts a new card as a deck is typed or pasted: only where the writer
 *  adds one, after a new line, or after a blank line. */
export const CARD_SPLITS = ['manual', 'newLine', 'blankLine'];
export const CARD_SPLIT_NAMES = { manual: t('Manually'), newLine: t('After New Line'), blankLine: t('After Blank Line') };
/** How strongly the teleprompter's script shows. Never less than this, so it
 *  can't disappear. */
export const TEXT_VISIBILITY_RANGE = [0.1, 1];
/** The sizes a camera records at, by the short side. */
export const VIDEO_RESOLUTIONS = [720, 1080, 2160];
/** How many pictures a second a camera records. */
export const VIDEO_FRAME_RATES = [24, 25, 30, 60, 120];
/** How a video take is packed. HEVC only where the window can record it. */
export const VIDEO_CODECS = ['h264', 'hevc'];
/** How an audio take is recorded: small, the best compressed, or every detail. */
export const AUDIO_QUALITIES = ['standard', 'high', 'lossless'];

/**
 * When a set timer changes color: one while there's time, another from
 * `warningSeconds` left, and a third from zero on into overtime. The colors
 * are the theme's. With no timer set it counts up in the normal one.
 */
export const DEFAULT_TIMER_STYLE = Object.freeze({ warningSeconds: 10 });

export const DEFAULTS = {
  opacity: 100,
  invisible: true,
  // Which side of the theme shows: light, dark, or whichever the computer is.
  theme: 'system',
  // The theme in use, by ID. One that's gone is Default.
  themeId: CLASSIC.id,
  // The themes the user made, in the order they were made.
  customThemes: [],

  // Teleprompter
  // No timer until one is set: a run nobody has given a length counts up from
  // zero rather than down from a length it was never asked for.
  timerMinutes: 0,
  timerSeconds: 0,
  timerStyle: DEFAULT_TIMER_STYLE,
  countdownSeconds: 5,
  linesPerMinute: 50,
  fontSize: 28,
  editorFontSize: 16,
  showsReadingGuide: true,
  // As high as the guide goes, so the most of the script is in view under it.
  readingGuidePosition: 0,
  mirrorsText: false,
  flipsTextVertically: false,
  textAlignment: 'left',
  // The timer shows while the script is read, and its button in the editor.
  showsTimer: true,
  scriptMargin: 40,
  // How far the script stops short of the top and the bottom of the room it
  // has, as shares of that room's height.
  scriptTopMargin: 0,
  scriptBottomMargin: 0,
  // How strongly the script shows, from 0.1 to 1. Only ever the script.
  textVisibility: 1,

  // Cards
  cardsTimerMinutes: 0,
  cardsTimerSeconds: 0,
  cardsTimerStyle: DEFAULT_TIMER_STYLE,
  cardsFontSize: 28,
  cardsEditorFontSize: 16,
  cardsShowsTimer: true,
  // What starts a new card as one is typed or pasted. Nothing does unless it's
  // chosen: a card can hold lines and paragraphs of its own.
  cardsSplit: 'manual',
  // How far a card being read sits in from each side, and down from the top
  // and up from the bottom of the room there is for it, as shares of its height.
  cardsMargin: CARDS_MARGIN_RANGE[0],
  cardsTopMargin: 0,
  cardsBottomMargin: 0,

  // Recording, for both modes. An empty camera or microphone is the system's own.
  cameraId: '',
  microphoneId: '',
  videoResolution: 1080,
  videoFrameRate: 30,
  // Plays almost anywhere.
  videoCodec: 'h264',
  // Play and pause in the teleprompter start and pause the camera's take.
  syncsCamera: true,
  // How strongly the camera's picture shows behind the script, from 0 to 1.
  cameraVisibility: 1,
  audioQuality: 'high',
};

const KEYS = {
  opacity: 'settings_opacity',
  invisible: 'settings_ghost_mode',
  theme: 'settings_theme',
  themeId: 'settings_theme_id',
  customThemes: 'settings_custom_themes',
  timerMinutes: 'settings_timer_minutes',
  timerSeconds: 'settings_timer_seconds',
  timerStyle: 'settings_timer_style',
  countdownSeconds: 'settings_countdown_seconds',
  linesPerMinute: 'settings_lines_per_minute',
  fontSize: 'settings_font_size',
  editorFontSize: 'settings_editor_font_size',
  showsReadingGuide: 'settings_reading_guide',
  readingGuidePosition: 'settings_reading_guide_position',
  mirrorsText: 'settings_flip_horizontal',
  flipsTextVertically: 'settings_flip_vertical',
  textAlignment: 'settings_text_alignment',
  cardsTimerMinutes: 'settings_cards_timer_minutes',
  cardsTimerSeconds: 'settings_cards_timer_seconds',
  cardsTimerStyle: 'settings_cards_timer_style',
  cardsFontSize: 'settings_cards_font_size',
  cardsEditorFontSize: 'settings_cards_editor_font_size',
  showsTimer: 'settings_shows_timer',
  cardsShowsTimer: 'settings_cards_shows_timer',
  scriptMargin: 'settings_script_margin',
  scriptTopMargin: 'settings_script_top_margin',
  scriptBottomMargin: 'settings_script_bottom_margin',
  cardsSplit: 'settings_cards_split',
  cardsMargin: 'settings_cards_margin',
  cardsTopMargin: 'settings_cards_top_margin',
  cardsBottomMargin: 'settings_cards_bottom_margin',
  textVisibility: 'settings_text_visibility',
  cameraId: 'settings_camera_id',
  microphoneId: 'settings_microphone_id',
  videoResolution: 'settings_video_resolution',
  videoFrameRate: 'settings_video_frame_rate',
  videoCodec: 'settings_video_codec',
  syncsCamera: 'settings_syncs_camera',
  cameraVisibility: 'settings_camera_visibility',
  audioQuality: 'settings_audio_quality',
};

/** The settings Reset to Defaults leaves alone: where things are, not how they
 *  look, and the themes the user made. */
const NOT_RESET = new Set([
  'readingGuidePosition', 'scriptMargin', 'scriptTopMargin', 'scriptBottomMargin',
  'cardsMargin', 'cardsTopMargin', 'cardsBottomMargin', 'cameraId', 'microphoneId', 'customThemes',
]);

/** The live settings. Read freely; change only through `setSetting`. */
export const settings = { ...DEFAULTS };

/** True when a timer duration was already stored, so nothing should seed one. */
export let hadStoredTimer = false;

const listeners = new Set();
export function onSettingsChange(fn) {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

export const clamp = (value, [min, max]) => Math.min(Math.max(value, min), max);

// =============================================================================
// PER MODE
// =============================================================================

/** The keys a mode keeps its own of. */
export const modeKey = (mode, key) =>
  mode === 'cards' ? `cards${key[0].toUpperCase()}${key.slice(1)}` : key;

export const modeSetting = (mode, key) => settings[modeKey(mode, key)];

export const timerDuration = (mode = 'teleprompter') =>
  modeSetting(mode, 'timerMinutes') * 60 + modeSetting(mode, 'timerSeconds');

export const timerStyle = (mode = 'teleprompter') => modeSetting(mode, 'timerStyle');

/** Whether a mode's timer shows as it's read, and its button in the editor. */
export const showsTimer = (mode = 'teleprompter') => modeSetting(mode, 'showsTimer');

/** How far along a timer is, with `remaining` seconds left of `duration`:
 *  `normal`, `warning` or `overtime`. Untimed counts up in the normal one. */
export function timerStage(style, remaining, duration) {
  if (duration <= 0) return 'normal';
  if (remaining <= 0) return 'overtime';
  if (remaining <= style.warningSeconds) return 'warning';
  return 'normal';
}

/** The theme's color for a stage, for `style.color`. */
export const timerStageColor = (stage) => `var(--timer-${stage})`;

// =============================================================================
// THEMES
// =============================================================================

/** Every theme: the ones that come with the app, then the user's own. */
export const allThemes = () => [...BUILT_IN_THEMES, ...settings.customThemes];

/** The theme in use. */
export const currentTheme = () => allThemes().find((theme) => theme.id === settings.themeId) || CLASSIC;

/** Whether the theme's dark side shows. */
export const showsDark = () => settings.theme === 'dark' || (settings.theme === 'system' && !prefersLight());

/** Keep a theme the user made, or the changes to it, and use it. */
export async function keepTheme(theme) {
  const themes = [...settings.customThemes];
  const index = themes.findIndex((t) => t.id === theme.id);
  if (index >= 0) themes[index] = theme;
  else themes.push(theme);
  await setSetting('customThemes', themes, { track: false });
  await setSetting('themeId', theme.id, { track: false });
}

export async function removeTheme(id) {
  if (settings.themeId === id) await setSetting('themeId', CLASSIC.id, { track: false });
  await setSetting('customThemes', settings.customThemes.filter((t) => t.id !== id), { track: false });
}

// =============================================================================
// LOADING
// =============================================================================

const isNumber = (value) => typeof value === 'number' && Number.isFinite(value);

/** Older styles carried the colors too, which are the theme's now. */
function sanitizeTimerStyle(value) {
  if (!value || typeof value !== 'object') return DEFAULT_TIMER_STYLE;
  return {
    warningSeconds: isNumber(value.warningSeconds) ? clamp(Math.round(value.warningSeconds), [0, 3599]) : 10,
  };
}

const share = (v) => (isNumber(v) ? clamp(v, [0, 1]) : undefined);

const VALIDATORS = {
  opacity: (v) => (isNumber(v) ? clamp(v, OPACITY_RANGE) : undefined),
  invisible: (v) => (typeof v === 'boolean' ? v : undefined),
  theme: (v) => (['system', 'light', 'dark'].includes(v) ? v : undefined),
  themeId: (v) => (typeof v === 'string' && v ? v : undefined),
  // Themes that can't be read aren't worth every other setting.
  customThemes: (v) => (Array.isArray(v) ? v.map(sanitizeTheme).filter(Boolean) : undefined),
  timerMinutes: (v) => (isNumber(v) ? clamp(v, [0, 59]) : undefined),
  timerSeconds: (v) => (isNumber(v) ? clamp(v, [0, 59]) : undefined),
  cardsTimerMinutes: (v) => (isNumber(v) ? clamp(v, [0, 59]) : undefined),
  cardsTimerSeconds: (v) => (isNumber(v) ? clamp(v, [0, 59]) : undefined),
  timerStyle: (v) => (v ? sanitizeTimerStyle(v) : undefined),
  cardsTimerStyle: (v) => (v ? sanitizeTimerStyle(v) : undefined),
  countdownSeconds: (v) => (isNumber(v) ? clamp(v, COUNTDOWN_RANGE) : undefined),
  linesPerMinute: (v) => (isNumber(v) ? clamp(v, LPM_RANGE) : undefined),
  fontSize: (v) => (isNumber(v) ? clamp(v, VIEWER_SIZE_RANGE) : undefined),
  cardsFontSize: (v) => (isNumber(v) ? clamp(v, VIEWER_SIZE_RANGE) : undefined),
  editorFontSize: (v) => (isNumber(v) ? clamp(v, EDITOR_SIZE_RANGE) : undefined),
  cardsEditorFontSize: (v) => (isNumber(v) ? clamp(v, EDITOR_SIZE_RANGE) : undefined),
  showsReadingGuide: (v) => (typeof v === 'boolean' ? v : undefined),
  readingGuidePosition: (v) => (isNumber(v) ? clamp(v, [0, 1]) : undefined),
  mirrorsText: (v) => (typeof v === 'boolean' ? v : undefined),
  flipsTextVertically: (v) => (typeof v === 'boolean' ? v : undefined),
  textAlignment: (v) => (TEXT_ALIGNMENTS.includes(v) ? v : undefined),
  showsTimer: (v) => (typeof v === 'boolean' ? v : undefined),
  cardsShowsTimer: (v) => (typeof v === 'boolean' ? v : undefined),
  scriptMargin: (v) => (isNumber(v) ? clamp(v, SCRIPT_MARGIN_RANGE) : undefined),
  scriptTopMargin: share,
  scriptBottomMargin: share,
  cardsSplit: (v) => (CARD_SPLITS.includes(v) ? v : undefined),
  cardsMargin: (v) => (isNumber(v) ? clamp(v, CARDS_MARGIN_RANGE) : undefined),
  cardsTopMargin: share,
  cardsBottomMargin: share,
  textVisibility: (v) => (isNumber(v) ? clamp(v, TEXT_VISIBILITY_RANGE) : undefined),
  cameraId: (v) => (typeof v === 'string' ? v : undefined),
  microphoneId: (v) => (typeof v === 'string' ? v : undefined),
  videoResolution: (v) => (VIDEO_RESOLUTIONS.includes(v) ? v : undefined),
  videoFrameRate: (v) => (VIDEO_FRAME_RATES.includes(v) ? v : undefined),
  videoCodec: (v) => (VIDEO_CODECS.includes(v) ? v : undefined),
  syncsCamera: (v) => (typeof v === 'boolean' ? v : undefined),
  cameraVisibility: (v) => (isNumber(v) ? clamp(v, [0, 1]) : undefined),
  audioQuality: (v) => (AUDIO_QUALITIES.includes(v) ? v : undefined),
};

export async function loadSettings() {
  for (const [key, storageKey] of Object.entries(KEYS)) {
    const value = VALIDATORS[key](await getStored(storageKey));
    settings[key] = value === undefined ? DEFAULTS[key] : value;
  }

  const storedMinutes = await getStored(KEYS.timerMinutes);
  const storedSeconds = await getStored(KEYS.timerSeconds);
  hadStoredTimer = isNumber(storedMinutes) || isNumber(storedSeconds);

  await migrateLegacy();
  applyAll();
}

/** Settings written by older versions, brought up to what they are now. */
async function migrateLegacy() {
  // A blank line was the only thing that could start a card.
  if (!CARD_SPLITS.includes(await getStored(KEYS.cardsSplit))) {
    if ((await getStored('settings_cards_splits_paragraphs')) === true) {
      settings.cardsSplit = 'blankLine';
      await setStored(KEYS.cardsSplit, 'blankLine');
    }
  }

  // Text size used to be Small, Medium or Large.
  if (!isNumber(await getStored(KEYS.fontSize))) {
    const preset = await getStored('settings_font_size_preset');
    const size = { small: 20, medium: 28, large: 40 }[preset];
    if (size) {
      settings.fontSize = size;
      await setStored(KEYS.fontSize, size);
    }
  }

  // Speed used to be a 0–2x multiplier applied per animation frame. Anyone who
  // set one carries that figure and no lines-a-minute setting, so convert it at
  // the speed it actually scrolled: 1x moved a 24px line about 2.5 times a second.
  if (!isNumber(await getStored(KEYS.linesPerMinute))) {
    const legacy = await getStored('settings_auto_scroll_speed');
    const multiplier = typeof legacy === 'string' ? { off: 0, low: 0.5, medium: 1, high: 2 }[legacy] : legacy;
    settings.linesPerMinute =
      isNumber(multiplier) && multiplier > 0 ? clamp(Math.round(multiplier * 150), LPM_RANGE) : DEFAULTS.linesPerMinute;
    await setStored(KEYS.linesPerMinute, settings.linesPerMinute);
  }
}

// =============================================================================
// CHANGING
// =============================================================================

/**
 * Change a setting: store it, apply it, and tell everyone who is watching.
 *
 * `force` writes even when the value has not changed, which is what seeding a
 * setting from an older install needs — the figure may already be the default,
 * and it still has to reach the store.
 */
export async function setSetting(key, value, { track = true, force = false } = {}) {
  if (!(key in KEYS)) return;
  if (settings[key] === value && !force) return;

  settings[key] = value;
  apply(key);
  listeners.forEach((fn) => fn(key, value));

  await setStored(KEYS[key], value);
  if (track) trackSetting(key, typeof value === 'object' ? JSON.stringify(value) : value);
}

/** Whether anything Reset to Defaults would change. */
export function canResetSettings() {
  return Object.keys(DEFAULTS).some(
    (key) => !NOT_RESET.has(key) && JSON.stringify(settings[key]) !== JSON.stringify(DEFAULTS[key])
  );
}

/** Put every setting back to what the app ships with. */
export async function resetSettings() {
  for (const [key, value] of Object.entries(DEFAULTS)) {
    if (NOT_RESET.has(key)) continue;
    settings[key] = value;
    await setStored(KEYS[key], value);
  }
  applyAll();
  listeners.forEach((fn) => fn('*', null));
}

// =============================================================================
// APPLYING
// =============================================================================

function apply(key) {
  const root = document.documentElement.style;
  switch (key) {
    case 'theme':
    case 'themeId':
    case 'customThemes':
      applyTheme();
      break;
    case 'opacity':
      root.setProperty('--bg-opacity', settings.opacity / 100);
      break;
    case 'editorFontSize':
      root.setProperty('--editor-size-teleprompter', `${settings.editorFontSize}px`);
      break;
    case 'cardsEditorFontSize':
      root.setProperty('--editor-size-cards', `${settings.cardsEditorFontSize}px`);
      break;
    case 'invisible':
      setInvisible(settings.invisible);
      break;
    default:
      break;
  }
}

function applyAll() {
  ['theme', 'opacity', 'editorFontSize', 'cardsEditorFontSize', 'invisible'].forEach(apply);
}

function applyTheme() {
  const root = document.documentElement;
  const dark = showsDark();
  root.classList.toggle('theme-light', !dark);
  root.classList.toggle('theme-dark', dark);
  root.style.colorScheme = dark ? 'dark' : 'light';
  paintTheme(currentTheme(), dark);
}

const prefersLight = () => window.matchMedia?.('(prefers-color-scheme: light)').matches ?? false;

/** Follow the system when the system is what we are following. */
export function watchSystemTheme() {
  window.matchMedia?.('(prefers-color-scheme: light)').addEventListener('change', () => {
    if (settings.theme === 'system') {
      applyTheme();
      listeners.forEach((fn) => fn('theme', settings.theme));
    }
  });
}
