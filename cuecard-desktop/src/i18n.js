/**
 * The app's languages. Text is written in English where it's used, inside
 * `t()`, and that English is the key its translations are found by in
 * `strings/`. Text without a translation shows in English.
 *
 * Keys are written as the phone app's are — `%@` for text, `%lld` for a
 * number, `%1$@` where a translation moves them — so the two share theirs.
 *
 * The language is known before anything else loads, from the window's own
 * storage, so text made as a module loads is in it too. Choosing another
 * reloads the window (see `chooseLanguage`).
 */

import en from './strings/en.js';
import es from './strings/es.js';
import fr from './strings/fr.js';
import ptBR from './strings/pt-BR.js';
import ru from './strings/ru.js';

const STRINGS = { en, es, fr, 'pt-BR': ptBR, ru };

/** Each language, by its own name. */
export const LANGUAGES = [
  { id: 'en', name: 'English' },
  { id: 'es', name: 'Español' },
  { id: 'fr', name: 'Français' },
  { id: 'pt-BR', name: 'Português (Brasil)' },
  { id: 'ru', name: 'Русский' },
];

const STORAGE_KEY = 'cuecard_language';

export const isLanguage = (id) => LANGUAGES.some((l) => l.id === id);

/** The one of the app's languages that's nearest to the computer's. */
function systemLanguage() {
  for (const tag of navigator.languages?.length ? navigator.languages : [navigator.language || 'en']) {
    const base = tag.toLowerCase().split('-')[0];
    const match = LANGUAGES.find((l) => l.id.toLowerCase().split('-')[0] === base);
    if (match) return match.id;
  }
  return 'en';
}

function storedLanguage() {
  try {
    const id = localStorage.getItem(STORAGE_KEY);
    return isLanguage(id) ? id : '';
  } catch {
    return '';
  }
}

/** The language chosen in Settings, or empty to follow the computer. */
export const chosenLanguage = storedLanguage();

/** The language the app is showing. */
export const language = chosenLanguage || systemLanguage();

/** For dates and times: the app's language, as the computer's own region
 *  writes it where they're the same. */
export const locale = (navigator.languages || []).find((tag) => tag.toLowerCase().split('-')[0] === language.toLowerCase().split('-')[0]) || language;

const strings = STRINGS[language] || {};
const plurals = new Intl.PluralRules(language);

/** Show the app in another language, or the computer's when `id` is empty. The
 *  window starts again in it. */
export function chooseLanguage(id) {
  try {
    if (isLanguage(id)) localStorage.setItem(STORAGE_KEY, id);
    else localStorage.removeItem(STORAGE_KEY);
  } catch {
    return;
  }
  window.location.reload();
}

/**
 * `key` in the app's language, with `args` put in where it says. One that
 * counts something has a form for each number, picked by its first number.
 */
export function t(key, ...args) {
  let text = strings[key] ?? en[key] ?? key;
  if (typeof text === 'object') {
    const count = args.find((arg) => typeof arg === 'number') ?? 0;
    text = text[plurals.select(count)] ?? text.other;
  }
  if (!args.length) return text;
  let next = 0;
  return text.replace(/%(?:(\d+)\$)?(?:@|lld|d)|%%/g, (match, position) => {
    if (match === '%%') return '%';
    const index = position ? Number(position) - 1 : next++;
    return index < args.length ? String(args[index]) : match;
  });
}

/** `key` as each of the app's languages has it. */
export const everyLanguage = (key) => [key, ...Object.values(STRINGS).map((list) => list[key]).filter(Boolean)];

/** Translate what `index.html` was written with: its text, and what its
 *  controls are called. Only for markup that has nothing of the user's in it. */
export function translateDocument(root = document.body) {
  document.documentElement.lang = language;
  if (language === 'en') return;
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const node = walker.currentNode;
    const text = node.data.trim().replace(/\s+/g, ' ');
    if (text) node.data = node.data.replace(/\S[\s\S]*\S|\S/, () => t(text));
  }
  for (const name of ['title', 'aria-label', 'placeholder']) {
    root.querySelectorAll(`[${name}]`).forEach((el) => el.setAttribute(name, t(el.getAttribute(name))));
  }
}
