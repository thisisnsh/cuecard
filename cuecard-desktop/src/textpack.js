/**
 * Scripts with images, to and from TextBundle (textbundle.org), as the phone
 * app writes them: a folder with the script as Markdown in `text.md` and its
 * images in `assets/`, each shown with `![](assets/name.jpg)`. Bear, Ulysses
 * and other Markdown apps read and write them. A TextPack is the folder zipped
 * into a single file, which is how a script with images is shared.
 *
 * Cues, card separators and emphasis stay as the script writes them.
 */

import { imageMatches, imageTag, normalizingTags } from './parser.js';
import { MAX_FILE_BYTES, unzip, zip, zipEntries } from './zip.js';

/** `textpack` or `textbundle`, by the file's name, or null for anything else. */
export function packageKind(name) {
  return /\.(textpack|textbundle)[\\/]?$/i.exec(name)?.[1].toLowerCase() || null;
}

/** A script and its images as a TextPack's bytes. `imageBytes` finds an image
 *  by name; one that's missing keeps its tag, so it's at least still marked. */
export async function writeTextPack(name, content, imageBytes) {
  const bundle = `${name}.textbundle/`;
  const encode = (text) => new TextEncoder().encode(text);
  const info = { creatorIdentifier: 'com.thisisnsh.cuecard', transient: false, type: 'net.daringfireball.markdown', version: 2 };

  let markdown = normalizingTags(content);
  const assets = new Map();
  for (const match of imageMatches(markdown).reverse()) {
    const data = assets.get(match.name) || (await imageBytes(match.name));
    if (!data) continue;
    assets.set(match.name, data);
    markdown = `${markdown.slice(0, match.index)}![](assets/${match.name})${markdown.slice(match.index + match.length)}`;
  }

  const files = [
    { path: bundle },
    { path: `${bundle}info.json`, data: encode(JSON.stringify(info)) },
    { path: `${bundle}text.md`, data: encode(markdown) },
  ];
  if (assets.size) {
    files.push({ path: `${bundle}assets/` });
    for (const asset of [...assets.keys()].sort()) files.push({ path: `${bundle}assets/${asset}`, data: assets.get(asset) });
  }
  return zip(files);
}

/** A TextPack's files, by their paths, as `readPackage` takes them. */
export function packFiles(bytes) {
  const entries = zipEntries(bytes);
  return { paths: [...entries.keys()], read: (path) => unzip(bytes, path, entries) };
}

/** `![description](path "title")`, the path in group 1. A path with a space in
 *  it is written `<like this>`. */
const MARKDOWN_IMAGE = /!\[[^\]\n]*\]\(\s*(?:<([^>\n]+)>|([^)\s>]+))(?:\s+"[^"\n]*")?\s*\)/g;

/** A path written in the Markdown, as one within the bundle. Null for a link
 *  elsewhere, or a path that climbs out of the bundle. */
function bundlePath(written) {
  let path = written;
  try {
    path = decodeURIComponent(written);
  } catch {
    // Not percent-encoded after all.
  }
  if (path.includes(':') || path.startsWith('/')) return null;
  const parts = path.split('/').filter((part) => part && part !== '.');
  return parts.length && !parts.includes('..') ? parts.join('/') : null;
}

/** The script's Markdown: `text.md` or the like, at the top or in the one
 *  folder the bundle was zipped as. */
function textPath(paths) {
  const depth = (path) => path.split('/').length;
  return paths
    .filter((path) => depth(path) <= 2 && !path.startsWith('__MACOSX/') && /(^|\/)text\.(md|markdown|txt|text)$/i.test(path))
    .sort((a, b) => depth(a) - depth(b))[0];
}

/**
 * The script in a package, given its files: `{ paths, read(path) }`. Its
 * images are kept with `keepImage`, which gives each its name in the store,
 * and placed with `[image …]` tags; one that can't be found or read is left as
 * the Markdown wrote it. Null if there's no script in it.
 */
export async function readPackage({ paths, read }, keepImage) {
  const path = textPath(paths);
  if (!path) return null;
  const markdown = decodeText(await read(path));
  // Images are found from the folder the text is in.
  const root = path.slice(0, path.lastIndexOf('/') + 1);

  const kept = new Map();
  let script = '';
  let at = 0;
  for (const match of markdown.matchAll(MARKDOWN_IMAGE)) {
    const relative = bundlePath(match[1] ?? match[2]);
    if (!relative || !paths.includes(root + relative)) continue;
    if (!kept.has(relative)) {
      const data = await read(root + relative).catch(() => null);
      kept.set(relative, data && data.length <= MAX_FILE_BYTES ? await keepImage(data, relative) : null);
    }
    const name = kept.get(relative);
    if (!name) continue;
    script += markdown.slice(at, match.index) + imageTag(name);
    at = match.index + match[0].length;
  }
  return script + markdown.slice(at);
}

/** Text as UTF-8, or as the UTF-16 it says it is. */
export function decodeText(bytes) {
  if (bytes[0] === 0xff && bytes[1] === 0xfe) return new TextDecoder('utf-16le').decode(bytes);
  if (bytes[0] === 0xfe && bytes[1] === 0xff) return new TextDecoder('utf-16be').decode(bytes);
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  } catch {
    if (bytes.includes(0)) throw new Error("This isn't text");
    // Older files from Windows.
    return new TextDecoder('windows-1252').decode(bytes);
  }
}
