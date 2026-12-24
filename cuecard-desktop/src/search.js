/**
 * The library's search, and how well a script matches it, as on the phone.
 * Punctuation, case and accents don't matter: "loud just" finds "Loud, just".
 */

/** How well a script matches, best first. */
export const TIER = {
  /** Every word, one after another. */
  exact: 0,
  /** Most of the words, in the order they were typed. */
  ordered: 1,
  /** Most of the words, in any order. */
  anyOrder: 2,
  /** Most of the words, some only as parts of longer ones. */
  partial: 3,
};

const APOSTROPHE = /['’‘ʼ]/;
const SEPARATOR = /[\s\p{P}]/u;

/** More than half. */
const most = (count) => Math.floor(count / 2) + 1;

const fold = (word) => word.toLowerCase().normalize('NFKD').replace(/\p{Mn}+/gu, '');

/** Above 0 when `a` is the better match, below when `b` is. */
export function compareRanks(a, b) {
  if (a.tier !== b.tier) return b.tier - a.tier;
  for (let i = 0; i < Math.min(a.scores.length, b.scores.length); i += 1) {
    if (a.scores[i] !== b.scores[i]) return a.scores[i] - b.scores[i];
  }
  return a.scores.length - b.scores.length;
}

/**
 * A text split into its words, to be searched again and again. Each word's
 * `text` is in lowercase, without accents or apostrophes, and it runs from
 * `start` up to `end` in the source, without any quotes around it.
 */
export function splitWords(source) {
  const words = [];
  let letters = '';
  let start = 0;
  let end = 0;
  const finish = () => {
    if (letters) words.push({ text: fold(letters), start, end });
    letters = '';
  };
  let index = 0;
  for (const character of source) {
    // An apostrophe is left out wherever it is, so "don't" is one word
    // however it's written.
    if (SEPARATOR.test(character) && !APOSTROPHE.test(character)) finish();
    else if (!APOSTROPHE.test(character)) {
      if (!letters) start = index;
      letters += character;
      end = index + character.length;
    }
    index += character.length;
  }
  finish();
  return { source, words, vocabulary: [...new Set(words.map((w) => w.text))].join(' ') };
}

/** A search for `typed`. */
export function createSearch(typed) {
  const query = String(typed || '').trim();
  /** Every word typed, in order, and the place of each different one. */
  const words = splitWords(query).words.map((w) => w.text);
  const places = new Map();
  words.forEach((word, index) => places.has(word) || places.set(word, index));

  /**
   * One or two letters are part of nearly every script, so among other words
   * they only count whole. The last word may still be being typed. Chinese
   * and Japanese words are that short, and aren't kept apart.
   */
  const canBePart = (word) =>
    words.length === 1 || word === words[words.length - 1] || word.length > 2
    || word[0].toLowerCase() === word[0].toUpperCase();

  /** Where the text has any of the search's words, or `parts` in longer ones. */
  const hits = (text, parts) =>
    text.flatMap((word, index) => {
      if (places.has(word.text)) return [{ index, place: places.get(word.text) }];
      return [...parts].filter(([part]) => word.text.includes(part)).map(([, place]) => ({ index, place }));
    });

  /** Where every word comes one after another, or -1. */
  function phrase(text) {
    for (let start = 0; start + words.length <= text.length; start += 1) {
      if (words.every((word, i) => text[start + i].text === word)) return start;
    }
    return -1;
  }

  /** The most of the search's words found in the order they were typed,
   *  whatever comes between them. */
  function longestRun(found) {
    const lengths = new Array(words.length + 1).fill(0);
    for (const { place } of found) {
      let diagonal = 0;
      for (let i = 0; i < words.length; i += 1) {
        const above = lengths[i + 1];
        lengths[i + 1] = words[i] === words[place] ? diagonal + 1 : Math.max(above, lengths[i]);
        diagonal = above;
      }
    }
    return lengths[words.length];
  }

  /** Where the most of the search's words come close together, and how many. */
  function closest(found) {
    const reach = words.length * 3;
    let best = null;
    for (let first = 0; first < found.length; first += 1) {
      const near = new Set();
      for (let i = first; i < found.length && found[i].index < found[first].index + reach; i += 1) near.add(found[i].place);
      if (near.size > (best?.count ?? 0)) best = { index: found[first].index, count: near.size };
      if (near.size === places.size) break;
    }
    return best;
  }

  /** The search's words a text only has as parts of others, if at all. */
  function partsMissing(text) {
    const found = new Set(text.words.map((w) => w.text));
    return [...places].filter(([word]) => !found.has(word) && canBePart(word));
  }

  /** Where `part` is in a word as it's written, accents and all. */
  function partRange(part, word, source) {
    let folded = '';
    /** Where each folded character comes from, and ends. */
    const origins = [];
    let index = word.start;
    for (const character of source.slice(word.start, word.end)) {
      const end = index + character.length;
      if (!APOSTROPHE.test(character)) {
        const piece = fold(character);
        folded += piece;
        for (let i = 0; i < piece.length; i += 1) origins.push([index, end]);
      }
      index = end;
    }
    const at = folded.indexOf(part);
    if (at < 0) return [word.start, word.end];
    return [origins[at][0], origins[at + part.length - 1][1]];
  }

  return {
    query,
    isEmpty: !query,

    /** How well a script matches, as `{ tier, scores }`, or null if it doesn't.
     *  The scores break ties: how many words matched, how close together they
     *  come, how many were found at all, and how many in the title. */
    rank(title, content) {
      // Only punctuation, which is looked for as it is.
      if (!words.length) {
        if (!query) return null;
        const inTitle = title.source.includes(query);
        if (!inTitle && !content.source.includes(query)) return null;
        return { tier: TIER.exact, scores: [inTitle ? 1 : 0] };
      }

      const all = [...title.words, ...content.words];
      const whole = hits(all, []);
      const found = new Set(whole.map((hit) => hit.place));
      const titleCount = new Set(title.words.filter((w) => places.has(w.text)).map((w) => w.text)).size;

      if (found.size === places.size) {
        // In the title before anywhere else.
        const inTitle = phrase(title.words) >= 0;
        if (inTitle || phrase(content.words) >= 0) return { tier: TIER.exact, scores: [inTitle ? 1 : 0] };
      }
      const inOrder = longestRun(whole);
      if (inOrder >= most(words.length)) {
        return { tier: TIER.ordered, scores: [inOrder, closest(whole)?.count ?? 0, found.size, titleCount] };
      }
      if (found.size >= most(places.size)) {
        return { tier: TIER.anyOrder, scores: [found.size, closest(whole)?.count ?? 0, titleCount] };
      }

      const parts = [...places].filter(([word, place]) =>
        !found.has(place) && canBePart(word) && (title.vocabulary.includes(word) || content.vocabulary.includes(word)));
      const matched = found.size + parts.length;
      if (matched < most(places.size)) return null;
      const close = places.size === 1 ? 1 : closest(hits(all, parts))?.count ?? 0;
      const titleParts = parts.filter(([word]) => title.vocabulary.includes(word)).length;
      return { tier: TIER.partial, scores: [matched, close, found.size, titleCount + titleParts] };
    },

    /** Where the best match starts in a text, or -1 if it has none. */
    bestMatch(text) {
      if (!words.length) return query ? text.source.indexOf(query) : -1;
      const start = phrase(text.words);
      if (start >= 0) return text.words[start].start;
      const near = closest(hits(text.words, partsMissing(text)));
      return near ? text.words[near.index].start : -1;
    },

    /** The words, or parts of words, to pick out in a text, as `[start, end)`. */
    matches(text) {
      if (!words.length) {
        const ranges = [];
        for (let at = query ? text.source.indexOf(query) : -1; at >= 0; at = text.source.indexOf(query, at + query.length)) {
          ranges.push([at, at + query.length]);
        }
        return ranges;
      }
      const parts = partsMissing(text);
      return text.words.flatMap((word) => {
        if (places.has(word.text)) return [[word.start, word.end]];
        return parts.filter(([part]) => word.text.includes(part)).map(([part]) => partRange(part, word, text.source));
      });
    },
  };
}

/**
 * The library's scripts split into words, kept while they don't change, so
 * each letter typed only compares them.
 */
export function createSearchIndex(plain) {
  const entries = new Map();
  return {
    /** How well a script matches, or null if it doesn't. */
    rank(id, title, content, search) {
      let entry = entries.get(id);
      if (!entry || entry.title !== title || entry.content !== content) {
        entry = { title, content, titleWords: splitWords(title), contentWords: splitWords(plain(content)), query: null, rank: null };
        entries.set(id, entry);
      }
      if (entry.query !== search.query) {
        entry.query = search.query;
        entry.rank = search.rank(entry.titleWords, entry.contentWords);
      }
      return entry.rank;
    },
  };
}

/** The words around the best match in `plain`, on one line. */
export function snippet(plain, search) {
  const match = search.bestMatch(splitWords(plain));
  if (match < 0) return plain.replace(/\s+/g, ' ').trim().slice(0, 160);
  let start = Math.max(0, match - 30);
  // From a whole word, if there's one before the match.
  if (start > 0) {
    const space = plain.slice(start, match).search(/\s/);
    if (space >= 0) start += space + 1;
  }
  const words = plain.slice(start, match + 130).replace(/\s+/g, ' ').trim();
  return start === 0 ? words : `…${words}`;
}
