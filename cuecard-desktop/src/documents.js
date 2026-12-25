/**
 * The words in a PDF, a Word document or rich text, as a script. The files are
 * read here in the window and go nowhere else.
 */

import { unzip } from './zip.js';

/** The largest document imported. Its pictures count, though they aren't kept. */
export const MAX_DOCUMENT_BYTES = 100 * 1024 * 1024;

/** What went wrong, in `reason`: `empty`, as a scan is, `locked`, `large` or `unreadable`. */
export class DocumentError extends Error {
  constructor(reason) {
    super(reason);
    this.reason = reason;
  }
}

/** `pdf`, `word` or `rtf`, by the file's name, or null for anything else. */
export function documentKind(name) {
  if (/\.pdf$/i.test(name)) return 'pdf';
  if (/\.docx$/i.test(name)) return 'word';
  if (/\.rtf$/i.test(name)) return 'rtf';
  return null;
}

/** The words of a document, given its bytes. Throws a `DocumentError`. */
export async function readDocument(bytes, kind) {
  if (bytes.length > MAX_DOCUMENT_BYTES) throw new DocumentError('large');
  let text;
  try {
    text = kind === 'pdf' ? await readPdf(bytes) : kind === 'rtf' ? readRtf(bytes) : await readWord(bytes);
  } catch (error) {
    if (error instanceof DocumentError) throw error;
    if (error?.reason === 'large') throw new DocumentError('large');
    console.error('Reading a document:', error);
    throw new DocumentError('unreadable');
  }
  if (!text.trim()) throw new DocumentError('empty');
  return text;
}

// =============================================================================
// PDF
// =============================================================================

/** Loaded the first time a PDF is imported: it's far bigger than the rest of
 *  the app's scripts. */
async function readPdf(bytes) {
  // With its worker's code already here, pdf.js reads the file in the window
  // rather than starting a worker, which not every web view allows from the
  // app's own files.
  globalThis.pdfjsWorker ||= await import('./vendor/pdfjs/pdf.worker.min.mjs');
  const pdfjs = await import('./vendor/pdfjs/pdf.min.mjs');
  // Nothing in the file is run, and nothing is drawn.
  const loading = pdfjs.getDocument({ data: bytes, isEvalSupported: false, disableFontFace: true, enableXfa: false, verbosity: 0 });
  try {
    const document = await loading.promise;
    const pages = [];
    for (let number = 1; number <= document.numPages; number += 1) {
      const page = await document.getPage(number);
      pages.push(linesOf((await page.getTextContent()).items));
      page.cleanup();
    }
    return paragraphs(pages);
  } catch (error) {
    if (error?.name === 'PasswordException') throw new DocumentError('locked');
    throw error;
  } finally {
    void loading.destroy();
  }
}

/** Each line of a page as `{ text, x, width, y }`, `y` up from its bottom. */
export function linesOf(items) {
  const lines = [];
  let line = null;
  const finish = () => {
    const text = line?.text.replace(/\s+/g, ' ').trim();
    if (text && Number.isFinite(line.start)) lines.push({ text, x: line.start, width: line.end - line.start, y: line.y });
    line = null;
  };
  for (const item of items) {
    if (typeof item.str !== 'string') continue;
    line ||= { text: '', start: Infinity, end: -Infinity, y: Infinity };
    line.text += item.str;
    if (item.str.trim()) {
      const [, , , , x, y] = item.transform;
      line.start = Math.min(line.start, x);
      line.end = Math.max(line.end, x + item.width);
      line.y = Math.min(line.y, y);
    }
    if (item.hasEOL) finish();
  }
  finish();
  return lines;
}

/** Written, typeset, and only shown where a word breaks. */
const HYPHENS = '-\u2010\u00AD';
const LIST_ITEM = /^([•◦▪‣●○–-]\s|\d{1,3}[.)]\s)/;
const WORD = /\p{L}+(?:[-\u2010]\p{L}+)*/gu;
const IDEOGRAPHIC = /[\u3000-\u9FFF\uFF00-\uFFEF]/;

const isPageNumber = (line) => /^\d{1,4}$/.test(line.text);
const endsSentence = (text) => /[.!?:…。！？]["'”’»)\]]*$/.test(text);

/**
 * Puts the lines of a PDF back together into paragraphs. A PDF only knows
 * lines, broken where they ran out of room. A new paragraph shows on the page
 * by more space above it, its first line set in, or a line before it that
 * stops short.
 */
export function paragraphs(allPages) {
  const pages = allPages.map((page) => {
    const lines = [...page];
    // The page's number, at its top or bottom.
    if (lines.length && isPageNumber(lines[lines.length - 1])) lines.pop();
    if (lines.length && isPageNumber(lines[0])) lines.shift();
    return lines;
  });
  const all = pages.flat();
  if (!all.length) return '';
  // Past the few widest, which can be a title across two columns.
  const fullWidth = all.map((l) => l.width).sort((a, b) => b - a)[Math.floor(all.length / 10)];
  const spacings = pages
    .flatMap((page) => page.slice(1).map((line, i) => page[i].y - line.y))
    .filter((space) => space > 0)
    .sort((a, b) => a - b);
  const spacing = spacings.length ? spacings[Math.floor(spacings.length / 2)] : Infinity;
  // The words written whole somewhere, to tell a word split over a line from
  // one with a hyphen.
  const known = new Set();
  for (const { text } of all) {
    for (const match of text.matchAll(WORD)) {
      if (match.index + match[0].length < text.length) known.add(match[0].toLowerCase());
    }
  }
  // Whether words are split to fill the lines, as in a book. Word and Google
  // Docs don't, so the odd hyphen that ends a line there is the word's own.
  const broken = new Set(all.filter((l) => HYPHENS.includes(l.text.at(-1))).map((l) => l.text.split(' ').pop())).size;
  const splitsWords = broken >= 2 && broken >= all.length * 0.03;

  const starts = (line, last, onSamePage) => {
    if (LIST_ITEM.test(line.text)) return true;
    if (onSamePage && last.y - line.y > spacing * 1.35) return true;
    // Set in, but not so far that it's the next column.
    const inset = line.x - last.x;
    if (onSamePage && last.y > line.y && inset >= spacing * 0.5 && inset <= spacing * 4) return true;
    if (HYPHENS.includes(last.text.at(-1))) return false;
    if (last.width < fullWidth * 0.7) return true;
    // Room was left for the next word, so the line was ended there. Measured
    // roughly, so only where a sentence ends too.
    const word = line.text.split(/\s/, 1)[0].length + 1;
    return last.width + (line.width * word) / line.text.length < fullWidth && endsSentence(last.text);
  };

  const result = [];
  let last = null;
  for (const page of pages) {
    page.forEach((line, index) => {
      if (last && !starts(line, last, index > 0)) {
        result[result.length - 1] = join(result[result.length - 1], line.text, known, splitsWords);
      } else {
        result.push(line.text);
      }
      last = line;
    });
  }
  return result.join('\n\n');
}

/**
 * Two lines of a paragraph as one. A word split over the break with a hyphen
 * is made whole; a hyphen of its own stays. How the text writes the word
 * elsewhere tells which it is, or else whether it splits words at all.
 */
function join(first, second, known, splitsWords) {
  const last = first.at(-1);
  if (HYPHENS.includes(last)) {
    const start = first.slice(0, -1);
    const before = start.match(/\p{L}+$/u)?.[0].toLowerCase();
    if (!before || !/^\p{Ll}/u.test(second)) return first + second;
    const after = second.match(/^\p{L}+/u)[0].toLowerCase();
    const keepsHyphen = last !== '\u00AD' && !known.has(before + after)
      && (!splitsWords || known.has(`${before}-${after}`) || known.has(`${before}\u2010${after}`));
    return (keepsHyphen ? first : start) + second;
  }
  // Chinese and Japanese run on without a space.
  return IDEOGRAPHIC.test(last) && IDEOGRAPHIC.test(second[0]) ? first + second : `${first} ${second}`;
}

// =============================================================================
// WORD
// =============================================================================

/** Where a .docx, a ZIP of XML, keeps its words. */
const WORD_PATH = 'word/document.xml';

/** An earlier version of what's written, or a copy of it for older apps. */
const LEFT_OUT = new Set(['del', 'moveFrom', 'rPrChange', 'pPrChange', 'Fallback']);

async function readWord(bytes) {
  // One with a password isn't a ZIP at all, but an older kind of file.
  if (bytes[0] === 0xd0 && bytes[1] === 0xcf && bytes[2] === 0x11 && bytes[3] === 0xe0) throw new DocumentError('locked');
  const xml = new TextDecoder().decode(await unzip(bytes, WORD_PATH));
  // Word never writes a document type, which could be made to grow without end.
  if (/<!DOCTYPE/i.test(xml)) throw new DocumentError('unreadable');
  const document = new DOMParser().parseFromString(xml, 'application/xml');
  if (document.getElementsByTagName('parsererror').length) throw new DocumentError('unreadable');
  return markdown(wordPieces(document.documentElement));
}

/**
 * The document's words in stretches of one style, `{ text, bold, italic }`,
 * each paragraph on a line of its own.
 */
export function wordPieces(root) {
  const pieces = [];
  let style = { bold: false, italic: false };
  let inRun = false;
  const add = (text, { bold, italic } = { bold: false, italic: false }) => {
    const last = pieces[pieces.length - 1];
    if (last && last.bold === bold && last.italic === italic) last.text += text;
    else pieces.push({ text, bold, italic });
  };
  /** `<w:b/>` turns it on, and `<w:b w:val="0"/>` off. */
  const isOn = (element) => {
    const value = [...element.attributes].find((a) => a.localName === 'val')?.value;
    return !['0', 'false', 'off'].includes(value);
  };

  const visit = (element) => {
    const name = element.localName;
    if (LEFT_OUT.has(name)) return;
    const isWord = element.namespaceURI?.includes('wordprocessingml');
    if (isWord) {
      if (name === 'r') {
        inRun = true;
        style = { bold: false, italic: false };
      } else if (name === 'b' && inRun && isOn(element)) style = { ...style, bold: true };
      else if (name === 'i' && inRun && isOn(element)) style = { ...style, italic: true };
      else if (name === 't') return add(element.textContent, style);
      else if (name === 'tab' && inRun) add(' ', style);
      else if ((name === 'br' || name === 'cr') && inRun) add('\n', style);
    }
    for (let child = element.firstChild; child; child = child.nextSibling) if (child.nodeType === 1) visit(child);
    if (isWord && name === 'r') inRun = false;
    if (isWord && name === 'p') add('\n');
    return undefined;
  };
  visit(root);
  return pieces;
}

// =============================================================================
// RICH TEXT
// =============================================================================

/** Groups that hold something other than what's written: fonts, colors,
 *  styles, pictures, what's at the edges of a page. */
const RTF_LEFT_OUT = new Set([
  'fonttbl', 'colortbl', 'stylesheet', 'listtable', 'listoverridetable', 'revtbl', 'rsidtbl', 'info', 'pict', 'object',
  'header', 'headerl', 'headerr', 'headerf', 'footer', 'footerl', 'footerr', 'footerf', 'footnote', 'annotation',
  'fldinst', 'themedata', 'colorschememapping', 'latentstyles', 'datastore', 'generator', 'xmlnstbl', 'mmathPr',
  'bkmkstart', 'bkmkend', 'NeXTGraphic',
]);

const RTF_CHARACTERS = {
  par: '\n', line: '\n', sect: '\n', page: '\n', row: '\n', tab: ' ', cell: ' ', emdash: '\u2014', endash: '\u2013', bullet: '\u2022',
  lquote: '\u2018', rquote: '\u2019', ldblquote: '\u201C', rdblquote: '\u201D', '~': '\u00A0', _: '\u2011',
};

/** Characters set by number are in the code page of the font in use. These
 *  are the character sets fonts name, as code pages. */
const RTF_CHARSETS = { 0: 1252, 128: 932, 129: 949, 134: 936, 136: 950, 161: 1253, 162: 1254, 163: 1258, 177: 1255, 178: 1256, 186: 1257, 204: 1251, 222: 874, 238: 1250 };
const RTF_ENCODINGS = { 932: 'shift_jis', 936: 'gbk', 949: 'euc-kr', 950: 'big5', 10000: 'macintosh', 65001: 'utf-8' };

function rtfDecoder(page) {
  try {
    return new TextDecoder(RTF_ENCODINGS[page] || `windows-${page}`);
  } catch {
    return new TextDecoder('windows-1252');
  }
}

function readRtf(bytes) {
  const source = new TextDecoder('windows-1252').decode(bytes);
  if (!source.startsWith('{\\rtf')) throw new DocumentError('unreadable');
  return markdown(rtfPieces(source));
}

/** Rich text's words in stretches of one style, `{ text, bold, italic }`. */
export function rtfPieces(source) {
  const pieces = [];
  let state = { bold: false, italic: false, skipping: false, skip: 1, font: null };
  const stack = [];
  let page = 1252;
  const fontPages = new Map();
  /** Bytes of characters written by number, which can take two each. */
  let pending = [];
  /** Characters to pass over: a plain stand-in for the one before them. */
  let passing = 0;

  const add = (text) => {
    if (state.skipping || !text) return;
    const { bold, italic } = state;
    const last = pieces[pieces.length - 1];
    if (last && last.bold === bold && last.italic === italic) last.text += text;
    else pieces.push({ text, bold, italic });
  };
  const flush = () => {
    if (!pending.length) return;
    add(rtfDecoder(fontPages.get(state.font) || page).decode(new Uint8Array(pending)));
    pending = [];
  };

  const token = /\\([a-zA-Z]+)(-?\d+)? ?|\\'([0-9a-fA-F]{2})|\\([^a-zA-Z])|([{}])|([^\\{}\r\n]+)|[\r\n]+/g;
  let inFonts = 0;
  let tableFont = null;
  for (const [, word, number, hex, symbol, brace, plain] of source.matchAll(token)) {
    if (hex) {
      if (passing) passing -= 1;
      else pending.push(Number.parseInt(hex, 16));
      continue;
    }
    if (plain && passing) {
      const kept = [...plain].slice(passing).join('');
      passing = Math.max(passing - [...plain].length, 0);
      flush();
      add(kept);
      continue;
    }
    flush();
    if (brace === '{') {
      passing = 0;
      stack.push({ ...state });
    } else if (brace === '}') {
      passing = 0;
      state = stack.pop() || state;
      if (inFonts && stack.length < inFonts) inFonts = 0;
    } else if (plain) add(plain);
    else if (symbol) {
      if (symbol === '*') state.skipping = true;
      else if (symbol === '\n' || symbol === '\r') add('\n');
      else if ('\\{}'.includes(symbol)) add(symbol);
      else add(RTF_CHARACTERS[symbol] || '');
    } else if (word) {
      const value = number === undefined ? null : Number(number);
      if (word === 'fonttbl') inFonts = stack.length;
      if (RTF_LEFT_OUT.has(word)) state.skipping = true;
      else if (word === 'f') {
        if (inFonts) tableFont = value;
        else state.font = value;
      } else if (word === 'fcharset' && inFonts) fontPages.set(tableFont, RTF_CHARSETS[value]);
      else if (word === 'ansicpg') page = value || 1252;
      else if (word === 'mac') page = 10000;
      else if (word === 'b') state.bold = value !== 0;
      else if (word === 'i') state.italic = value !== 0;
      else if (word === 'plain') Object.assign(state, { bold: false, italic: false });
      else if (word === 'uc') state.skip = value ?? 1;
      else if (word === 'u') {
        // Half of a pair is put back together as text is joined.
        add(String.fromCharCode(value < 0 ? value + 65536 : value));
        passing = state.skip;
      } else if (word === 'bin') return pieces;
      else add(RTF_CHARACTERS[word] || '');
    }
  }
  flush();
  return pieces;
}

/** Styled stretches of text as the script would be written. */
export function markdown(pieces) {
  return pieces
    .map(({ text, bold, italic }) => {
      if (!bold && !italic) return text;
      const open = (bold ? '*' : '') + (italic ? '_' : '');
      const close = [...open].reverse().join('');
      // Markers go around the words of each line, not the space around them.
      return text.split('\n').map((line) => line.replace(/^(\s*)(.*\S)/, `$1${open}$2${close}`)).join('\n');
    })
    .join('');
}
