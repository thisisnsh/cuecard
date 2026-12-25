#!/usr/bin/env node
/**
 * Checks the translations in src/strings against the text the app uses: what's
 * missing in a language, what's no longer used, and placeholders that don't
 * match the English. Fails if anything would show wrongly.
 *
 *   npm run check-strings            what's wrong
 *   npm run check-strings -- --keys  every text the app uses, as JSON
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const src = path.join(root, 'src');
const read = (...parts) => fs.readFileSync(path.join(root, ...parts), 'utf8');
const keys = new Set();

/** The text in a string literal, as the app would have it. */
const valueOf = (literal) => new Function(`return ${literal}`)();

/** The string literals in a call's first `count` arguments. A comparison's
 *  isn't shown, and an argument that's a call of its own is found by itself. */
function literalsIn(source, start, count) {
  const found = [];
  let depth = 0;
  let argument = 0;
  for (let at = start; at < source.length; at += 1) {
    const c = source[at];
    if ('\'"`'.includes(c)) {
      let end = at + 1;
      while (source[end] !== c) end += source[end] === '\\' ? 2 : 1;
      if (depth === 0 && argument < count && c !== '`' && !/[=!]==?\s*$/.test(source.slice(start, at))) found.push(valueOf(source.slice(at, end + 1)));
      at = end;
    } else if ('([{'.includes(c)) depth += 1;
    else if (')]}'.includes(c)) {
      if (depth === 0) break;
      depth -= 1;
    } else if (c === ',' && depth === 0) argument += 1;
  }
  return found;
}

for (const file of fs.readdirSync(src).filter((name) => name.endsWith('.js') && name !== 'i18n.js')) {
  const source = read('src', file).replace(/^\s*(\/\/|\/?\*).*$/gm, '');
  for (const match of source.matchAll(/(?<![\w.$])(t|topic)\(/g)) {
    for (const key of literalsIn(source, match.index + match[0].length, match[1] === 'topic' ? 2 : 1)) keys.add(key);
  }
}

// The samples, which are kept apart from where they're translated.
const samples = /const SAMPLES = (\{[\s\S]*?\n\});/.exec(read('src', 'notes.js'));
for (const text of Object.values(valueOf(samples[1]))) keys.add(text);

// The window's own markup.
const html = read('src', 'index.html').replace(/<!--[\s\S]*?-->/g, '').replace(/^[\s\S]*<body[^>]*>/, '');
const unescaped = (text) => text.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&nbsp;/g, '\u00a0').trim().replace(/\s+/g, ' ');
for (const [, text] of html.matchAll(/>([^<>]+)</g)) keys.add(unescaped(text));
for (const [, text] of html.matchAll(/\s(?:title|aria-label|placeholder|data-own-title|data-all-title)="([^"]+)"/g)) keys.add(unescaped(text));

// What the native side says when something can't be done.
const native = [
  ...['SpeechListener.swift', 'Intelligence.swift'].map((name) => read('src-tauri', 'native', 'macos', name)),
  read('src-tauri', 'src', 'voice_windows.rs'),
  read('src-tauri', 'src', 'native.rs'),
].join('\n').replace(/^\s*\/\/.*$/gm, '');
for (const [, text] of native.matchAll(/"([A-Z][^"\\]*\s[^"\\]*)"/g)) keys.add(text);

// Names stay as they are.
for (const key of keys) if (!/\p{L}{2}/u.test(key) || key === 'CueCard') keys.delete(key);

if (process.argv.includes('--keys')) {
  console.log(JSON.stringify([...keys].sort(), null, 1));
  process.exit(0);
}

const placeholders = (text) => {
  let next = 0;
  return [...text.matchAll(/%(?:(\d+)\$)?(@|lld)/g)].map((m) => `${m[1] || (next += 1)}${m[2]}`).sort().join(' ');
};
const forms = (value) => (typeof value === 'object' ? Object.values(value) : [value]);

let problems = 0;
const say = (language, what, key) => {
  problems += 1;
  console.log(`${language}: ${what}: ${JSON.stringify(key)}`);
};

const english = (await import(path.join(src, 'strings', 'en.js'))).default;
for (const key of Object.keys(english)) if (!keys.has(key)) say('en', 'not used', key);
for (const language of ['es', 'fr', 'pt-BR', 'ru']) {
  const strings = (await import(path.join(src, 'strings', `${language}.js`))).default;
  const plurals = new Intl.PluralRules(language).resolvedOptions().pluralCategories;
  for (const key of keys) if (!(key in strings)) say(language, 'missing', key);
  for (const [key, value] of Object.entries(strings)) {
    if (!keys.has(key)) say(language, 'not used', key);
    if (typeof value === 'object') {
      for (const plural of plurals) if (!(plural in value) && !('other' in value)) say(language, `no form for ${plural}`, key);
    } else if (typeof english[key] === 'object') say(language, 'needs a form for each number', key);
    for (const text of forms(value)) {
      // A form for one can leave the number out.
      if (placeholders(text) !== placeholders(key) && !(typeof value === 'object' && !placeholders(text))) say(language, 'placeholders differ', key);
      // Text goes into markup as it is.
      if (/[<>"]|&(?!\s)/.test(text)) say(language, 'has markup in it', key);
    }
  }
}
console.log(problems ? `${problems} problems` : `${keys.size} texts, in every language`);
process.exitCode = problems ? 1 : 0;
