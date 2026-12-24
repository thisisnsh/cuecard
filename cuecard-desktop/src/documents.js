/**
 * The words in a PDF or a Word document, as a script. The files are read here
 * in the window and go nowhere else.
 */

/** The largest document imported. Its pictures count, though they aren't kept. */
export const MAX_DOCUMENT_BYTES = 100 * 1024 * 1024;

/** What went wrong, in `reason`: `empty`, as a scan is, `locked`, `large` or `unreadable`. */
export class DocumentError extends Error {
  constructor(reason) {
    super(reason);
    this.reason = reason;
  }
}

/** `pdf` or `word`, by the file's name, or null for anything else. */
export function documentKind(name) {
  if (/\.pdf$/i.test(name)) return 'pdf';
  if (/\.docx$/i.test(name)) return 'word';
  return null;
}

/** The words of a document, given its bytes. Throws a `DocumentError`. */
export async function readDocument(bytes, kind) {
  if (bytes.length > MAX_DOCUMENT_BYTES) throw new DocumentError('large');
  let text;
  try {
    text = kind === 'pdf' ? await readPdf(bytes) : await readWord(bytes);
  } catch (error) {
    if (error instanceof DocumentError) throw error;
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

/** One file out of a ZIP, held to the largest size a document can be. */
export async function unzip(bytes, path) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  // The list of files is at the end, before a comment of up to 64 KB.
  let end = bytes.length - 22;
  while (end >= 0 && end > bytes.length - 65_558 && view.getUint32(end, true) !== 0x06054b50) end -= 1;
  if (end < 0 || view.getUint32(end, true) !== 0x06054b50) throw new DocumentError('unreadable');

  const count = view.getUint16(end + 10, true);
  let at = view.getUint32(end + 16, true);
  for (let i = 0; i < count; i += 1) {
    if (view.getUint32(at, true) !== 0x02014b50) break;
    const method = view.getUint16(at + 10, true);
    const size = view.getUint32(at + 20, true);
    const nameLength = view.getUint16(at + 28, true);
    const name = new TextDecoder().decode(bytes.subarray(at + 46, at + 46 + nameLength));
    if (name === path) {
      const header = view.getUint32(at + 42, true);
      const start = header + 30 + view.getUint16(header + 26, true) + view.getUint16(header + 28, true);
      const data = bytes.subarray(start, start + size);
      if (method === 0) return data;
      if (method !== 8) break;
      return inflate(data);
    }
    at += 46 + nameLength + view.getUint16(at + 30, true) + view.getUint16(at + 32, true);
  }
  throw new DocumentError('unreadable');
}

async function inflate(data) {
  const reader = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  const pieces = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    // A ZIP can hold far more than its size.
    if (total > MAX_DOCUMENT_BYTES) {
      void reader.cancel();
      throw new DocumentError('large');
    }
    pieces.push(value);
  }
  const whole = new Uint8Array(total);
  let at = 0;
  for (const piece of pieces) {
    whole.set(piece, at);
    at += piece.length;
  }
  return whole;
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
