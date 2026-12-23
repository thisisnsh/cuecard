/**
 * Splitting text into cards, as the phone does: at the separators, at what
 * Start a New Card chose, and at the caret when + Card is clicked.
 *
 * Only what was just typed or pasted is cut. The rest of a card stays as it
 * was written, however many lines it has.
 */

import { cueMatches, emphases, reservedMatches } from './parser.js';

const SEPARATOR = /\[separator\]/gi;
const LINE_BREAK = /\n\s*/g;
const BLANK_LINE = /\n[ \t]*\n\s*/g;

const matches = (pattern, text) =>
  [...text.matchAll(new RegExp(pattern.source, pattern.flags))].map((m) => ({ index: m.index, length: m[0].length }));

const end = (range) => range.index + range.length;

/** Line breaks written one way, so they can be looked for. */
export const normalizingLineBreaks = (text) => String(text || '').replace(/\r\n?/g, '\n');

/** Where `text` would be cut into cards by `split`, as the blank space each
 *  cut replaces. A line break at the end starts an empty card. */
export function breaks(text, split) {
  if (split === 'newLine') return matches(LINE_BREAK, text);
  if (split === 'blankLine') return matches(BLANK_LINE, text);
  return [];
}

/** What's new in `next`: everything between the start and the end it shares
 *  with `previous`. */
export function editedRange(previous, next) {
  const shortest = Math.min(previous.length, next.length);
  let prefix = 0;
  while (prefix < shortest && previous[prefix] === next[prefix]) prefix += 1;
  let suffix = 0;
  while (suffix < shortest - prefix && previous[previous.length - 1 - suffix] === next[next.length - 1 - suffix]) suffix += 1;
  return { index: prefix, length: next.length - prefix - suffix };
}

/** The cuts an edit from `previous` to `next` asks for: only those in what was
 *  just typed or pasted, and only where a line break was. */
export function editedBreaks(next, previous, split) {
  const edit = editedRange(previous, next);
  return breaks(next, split).filter((cut) => {
    const from = Math.max(cut.index, edit.index);
    const to = Math.min(end(cut), end(edit));
    return to > from && next.slice(from, to).includes('\n');
  });
}

/**
 * The text cut at its separators and at `cuts`, with the line breaks around
 * each piece left out: `[{ text, index, length }]`, where each was.
 */
export function pieces(text, cuts = []) {
  const all = [...matches(SEPARATOR, text), ...cuts].sort((a, b) => a.index - b.index);
  const result = [];
  let start = 0;
  const add = (upTo) => {
    let from = start;
    let to = Math.max(upTo, start);
    while (from < to && text[from] === '\n') from += 1;
    while (to > from && text[to - 1] === '\n') to -= 1;
    result.push({ text: text.slice(from, to), index: from, length: to - from });
  };
  for (const cut of all) {
    if (cut.index < start) continue;
    add(cut.index);
    start = end(cut);
  }
  add(text.length);
  return result;
}

export const isBlank = (text) => !String(text || '').trim();

/**
 * A card cut in two at `location`, with the blank space there left out. A cue,
 * picture or anchor isn't cut but stays on the first card, and emphasis that
 * runs across the cut is closed on one and opened on the other.
 */
export function splitting(card, location) {
  let at = Math.min(Math.max(location, 0), card.length);
  const tags = [...cueMatches(card), ...reservedMatches(card)];
  const inside = tags.find((tag) => tag.index < at && at < end(tag));
  if (inside) at = end(inside);

  const closed = emphases(card, tags).filter((emphasis) => emphasis.close);
  const range = (e) => ({ index: e.open.index, length: end(e.close) - e.open.index });
  const blank = (from, to) => isBlank(card.slice(from, Math.max(to, from)));

  // With nothing to emphasize on one side, the markers stay with the words.
  // Innermost first, as stepping out of one can land at the edge of the next.
  for (const e of [...closed].sort((a, b) => range(a).length - range(b).length)) {
    const outer = range(e);
    if (!(outer.index < at && at < end(outer))) continue;
    if (blank(Math.min(e.content.index, at), at) || at <= e.content.index) at = outer.index;
    else if (at >= end(e.content) || blank(at, end(e.content))) at = end(outer);
  }
  const across = closed
    .filter((e) => range(e).index < at && at < end(range(e)))
    .sort((a, b) => a.open.index - b.open.index);

  let before = card.slice(0, at).replace(/\s+$/, '');
  let after = card.slice(at).replace(/^\s+/, '');
  const marker = (r) => card.slice(r.index, end(r));
  before += [...across].reverse().map((e) => marker(e.close)).join('');
  after = across.map((e) => marker(e.open)).join('') + after;
  return { before, after };
}
