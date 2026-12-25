/**
 * Themes, as the phone app has them: a font, and colors for when the app is
 * light and when it's dark. Six come with the app, and anyone can make their
 * own from a copy of the one they're using.
 *
 * A theme paints the window's background, its sheets and cards, the text,
 * every cue, and the timer. Colors that mean something, like red for delete,
 * and the app's green accent stay the same in every theme. Cues keep a narrow
 * font of their own, so they never read as part of the script.
 */
import { t } from './i18n.js';

// =============================================================================
// COLORS
// =============================================================================

const clamp01 = (value) => Math.min(Math.max(value, 0), 1);

/** `#RRGGBB` as red, green and blue from 0 to 1. */
function components(hex) {
  const value = parseInt(String(hex).slice(1), 16) || 0;
  return [((value >> 16) & 0xff) / 255, ((value >> 8) & 0xff) / 255, (value & 0xff) / 255];
}

function hexOf([red, green, blue]) {
  const byte = (value) => Math.round(clamp01(value) * 255).toString(16).padStart(2, '0');
  return `#${byte(red)}${byte(green)}${byte(blue)}`.toUpperCase();
}

/** `#RRGGBB`, or nothing if it isn't one. */
export function hexColor(value) {
  return typeof value === 'string' && /^#[0-9a-f]{6}$/i.test(value) ? value.toUpperCase() : null;
}

/** As `r, g, b`, for `rgba()`. */
export const rgbOf = (hex) => components(hex).map((value) => Math.round(value * 255)).join(', ');

/** How light it looks, from 0 to 1, as accessibility guidelines measure it. */
export function luminance(hex) {
  const linear = (value) => (value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4);
  const [red, green, blue] = components(hex);
  return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue);
}

/** White reads better on it than black does. */
export const isDark = (hex) => luminance(hex) < 0.179;

/** From 1, the same, to 21, black on white. */
export function contrast(a, b) {
  const [lighter, darker] = [Math.max(luminance(a), luminance(b)), Math.min(luminance(a), luminance(b))];
  return (lighter + 0.05) / (darker + 0.05);
}

/** The least contrast text is easy to read at. */
export const READABLE_CONTRAST = 4.5;

/** `hex` with `amount` of `other` in it, from 0 to 1. */
export function mixed(hex, other, amount) {
  const from = components(hex);
  const to = components(other);
  return hexOf(from.map((value, i) => value + (to[i] - value) * amount));
}

/** Text moved toward black or white until it reads on every background given. */
export function readable(hex, background, ...others) {
  const target = isDark(background) ? '#FFFFFF' : '#000000';
  const backgrounds = [background, ...others];
  for (let step = 0; step <= 10; step += 1) {
    const color = mixed(hex, target, step / 10);
    if (backgrounds.every((surface) => contrast(color, surface) >= READABLE_CONTRAST)) return color;
  }
  return target;
}

// =============================================================================
// PALETTES
// =============================================================================

/** The colors of one side of a theme, each saved as `#RRGGBB`. */
export const PALETTE_KEYS = ['background', 'text', 'secondaryText', 'cue', 'timer', 'warning', 'overtime'];

function surfaceTint(palette) {
  const tint = isDark(palette.background) ? '#FFFFFF' : '#000000';
  if (isDark(mixed(palette.background, tint, 0.18)) === isDark(palette.background)) return tint;
  return isDark(palette.background) ? '#000000' : '#FFFFFF';
}

/** Sheets, and the cards of a list. A palette without its own takes one from
 *  its background. */
export const sheetOf = (palette) => palette.sheetColor || mixed(palette.background, surfaceTint(palette), 0.09);
export const cardOf = (palette) => palette.cardColor || mixed(palette.background, surfaceTint(palette), 0.18);

/** The app's own colors, as they were before themes. */
const CLASSIC_LIGHT = {
  background: '#F7F4EF', text: '#141312', secondaryText: '#5F5B55',
  cue: '#B82A82', timer: '#0C7A29', warning: '#B36A00', overtime: '#C23A36',
  sheetColor: '#EFECE6', cardColor: '#FFFFFF',
};

const CLASSIC_DARK = {
  background: '#000000', text: '#FFFFFF', secondaryText: '#A8A6A6',
  cue: '#FF6ADF', timer: '#19C332', warning: '#FEBC2E', overtime: '#FF605C',
  sheetColor: '#161618', cardColor: '#1C1C1E',
};

const palette = (background, text, secondaryText, cue, timer, warning, overtime, sheetColor, cardColor) =>
  ({ background, text, secondaryText, cue, timer, warning, overtime, sheetColor, cardColor });

// =============================================================================
// FONTS
// =============================================================================

const SYSTEM = '-apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI Variable Text", "Segoe UI", Roboto, sans-serif';

/**
 * The fonts a theme can set the app in, each with a stack that falls back to
 * something close on a computer that lacks it. The id is saved with the theme.
 */
export const FONTS = [
  { id: 'system', name: 'SF Pro', windowsName: 'Segoe UI', stack: SYSTEM },
  { id: 'rounded', name: 'SF Rounded', windowsName: 'Rounded', stack: `ui-rounded, "SF Pro Rounded", "Arial Rounded MT Bold", ${SYSTEM}` },
  { id: 'newYork', name: 'New York', windowsName: 'Serif', stack: 'ui-serif, "New York", Cambria, Georgia, serif' },
  { id: 'mono', name: 'SF Mono', windowsName: 'Mono', stack: 'ui-monospace, "SF Mono", SFMono-Regular, "Cascadia Mono", Consolas, Menlo, monospace' },
  { id: 'georgia', name: 'Georgia', stack: 'Georgia, Cambria, serif' },
  { id: 'avenirNext', name: 'Avenir Next', stack: `"Avenir Next", Avenir, "Segoe UI Variable Display", ${SYSTEM}` },
  { id: 'charter', name: 'Charter', stack: 'Charter, "Bitstream Charter", Cambria, Georgia, serif' },
  { id: 'typewriter', name: 'American Typewriter', stack: '"American Typewriter", "Courier New", Courier, monospace' },
];

export const fontById = (id) => FONTS.find((font) => font.id === id) || FONTS[0];

/** A font's own name, the same in every language. Windows names the
 *  system's designs for what they are, as it has none of Apple's. */
export const fontName = (id, isMac) => {
  const font = fontById(id);
  return isMac ? font.name : font.windowsName || font.name;
};

// =============================================================================
// THEMES
// =============================================================================

/** The colors the app had before themes. Its ID stays, as it's saved as the
 *  one chosen. */
export const CLASSIC = Object.freeze({ id: 'classic', name: t('Default'), font: 'system', light: CLASSIC_LIGHT, dark: CLASSIC_DARK });

export const BUILT_IN_THEMES = Object.freeze([
  CLASSIC,
  {
    id: 'rose', name: t('Rose'), font: 'rounded',
    light: palette('#FAEBEF', '#33141D', '#754D59', '#B4236A', '#1A6643', '#855000', '#B3201F', '#F4E0E6', '#FFF9FA'),
    dark: palette('#1A0E12', '#F7E3E8', '#B8949E', '#FF8FB8', '#7FD6A4', '#F5C060', '#FF8070', '#29171F', '#3A222C'),
  },
  {
    id: 'ocean', name: t('Ocean'), font: 'system',
    light: palette('#E6F0F8', '#0F2537', '#486074', '#0B5CAD', '#086354', '#7F5200', '#B52934', '#DAE7F2', '#F7FBFE'),
    dark: palette('#081521', '#E2EDF7', '#97AEC1', '#5CC8FF', '#4FD8B0', '#FFC45C', '#FF7A7A', '#0F2233', '#183147'),
  },
  {
    id: 'forest', name: t('Forest'), font: 'newYork',
    light: palette('#ECF1E8', '#18261A', '#52624F', '#4F6512', '#1E6B2E', '#7D5200', '#B0302A', '#E0E8DA', '#F9FBF6'),
    dark: palette('#0F1612', '#E3ECDF', '#A3B39F', '#B5D46A', '#7FD08A', '#E9C063', '#FF8A78', '#18221B', '#233026'),
  },
  {
    id: 'sun', name: t('Sun'), font: 'avenirNext',
    light: palette('#FFF6DC', '#2E2205', '#6E5A2A', '#7A5A00', '#2D6A1E', '#A83E12', '#B42318', '#FBEBC2', '#FFFCF1'),
    dark: palette('#1A1408', '#FAEED0', '#C2B08A', '#FFD54A', '#8BD67A', '#FF9F4A', '#FF7B6B', '#2A2110', '#3A2E17'),
  },
  {
    id: 'graphite', name: t('Graphite'), font: 'system',
    light: palette('#E9EBEE', '#23272D', '#545B65', '#4B5563', '#1B6636', '#7C4E00', '#AD2B2B', '#DDE1E6', '#F7F8FA'),
    dark: palette('#16181C', '#E1E4E8', '#A9B0BA', '#B8C0CC', '#7FCF95', '#E8BD62', '#FF9A92', '#22252B', '#30343B'),
  },
]);

export const isBuiltIn = (id) => BUILT_IN_THEMES.some((theme) => theme.id === id);

/** A palette read back from the store, or nothing if it can't be. */
function sanitizePalette(value) {
  if (!value || typeof value !== 'object') return null;
  const result = {};
  for (const key of PALETTE_KEYS) {
    const color = hexColor(value[key]);
    if (!color) return null;
    result[key] = color;
  }
  const sheet = hexColor(value.sheetColor);
  const card = hexColor(value.cardColor);
  if (sheet) result.sheetColor = sheet;
  if (card) result.cardColor = card;
  return result;
}

/** A theme the user made, read back from the store, or nothing. */
export function sanitizeTheme(value) {
  if (!value || typeof value !== 'object' || typeof value.id !== 'string' || !value.id) return null;
  const light = sanitizePalette(value.light);
  const dark = sanitizePalette(value.dark);
  if (!light || !dark) return null;
  const name = String(value.name || '').trim().slice(0, 40) || t('My Theme');
  return { id: value.id, name, font: fontById(value.font).id, light, dark };
}

/** The same look under a name and ID of its own, to be changed. */
export function copyTheme(theme, name) {
  return {
    id: globalThis.crypto?.randomUUID?.().toUpperCase() || `theme-${Date.now()}`,
    name,
    font: theme.font,
    light: { ...theme.light, sheetColor: sheetOf(theme.light), cardColor: cardOf(theme.light) },
    dark: { ...theme.dark, sheetColor: sheetOf(theme.dark), cardColor: cardOf(theme.dark) },
  };
}

/**
 * A side of a theme as the app draws it: its own colors, with its text made
 * easy to read on its background, sheets and cards. A background on the wrong
 * side, too light for dark or too dark for light, would leave the window's
 * own controls hard to see, so Default's side stands in for it there. Cue and
 * timer colors are left as they were picked.
 */
export function shown(theme, dark) {
  const side = { ...(dark ? theme.dark : theme.light) };
  if (isDark(side.background) !== dark) return { ...(dark ? CLASSIC_DARK : CLASSIC_LIGHT) };
  if (isDark(sheetOf(side)) !== isDark(side.background)) delete side.sheetColor;
  if (isDark(cardOf(side)) !== isDark(side.background)) delete side.cardColor;
  const surfaces = [side.background, sheetOf(side), cardOf(side)];
  side.text = readable(side.text, ...surfaces);
  side.secondaryText = readable(side.secondaryText, ...surfaces);
  return side;
}

/** The timer's color at a stage of a talk: `normal`, `warning` or `overtime`. */
export const stageColor = (side, stage) => (stage === 'warning' ? side.warning : stage === 'overtime' ? side.overtime : side.timer);

// =============================================================================
// PUTTING IT ON
// =============================================================================

/** Paint the window in a side of a theme: the variables the stylesheet draws with. */
export function applyTheme(theme, dark) {
  const side = shown(theme, dark);
  const sheet = sheetOf(side);
  const card = cardOf(side);
  const root = document.documentElement.style;
  const set = (name, value) => root.setProperty(name, value);

  set('--color-bg', side.background);
  set('--color-bg-rgb', rgbOf(side.background));
  set('--text-primary', side.text);
  set('--text-primary-rgb', rgbOf(side.text));
  set('--text-secondary', side.secondaryText);
  set('--sheet-bg', sheet);
  set('--surface', card);
  // A step up from a card, as iOS raises a cell on dark; light has none.
  set('--surface-2', dark ? mixed(card, '#FFFFFF', 0.07) : card);
  set('--card-rgb', rgbOf(card));
  set('--cue-color', side.cue);
  set('--cue-teleprompter', side.cue);
  set('--cue-cards', side.cue);
  set('--timer-normal', side.timer);
  set('--timer-warning', side.warning);
  set('--timer-overtime', side.overtime);
  set('--font-family', fontById(theme.font).stack);
}
