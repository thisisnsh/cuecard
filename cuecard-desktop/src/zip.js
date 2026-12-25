/**
 * Just enough of ZIP for the files CueCard reads and makes: a Word document
 * or a TextPack stored or deflated, as other apps write them, and TextPacks of
 * its own, whose files are stored as they are — the pictures in one are
 * compressed already.
 */

/** The most any one file is unpacked to: a ZIP can hold far more than its size. */
export const MAX_FILE_BYTES = 100 * 1024 * 1024;

export class ZipError extends Error {
  /** @param reason `unreadable`, or `large` for a file over the most allowed. */
  constructor(reason) {
    super(reason);
    this.reason = reason;
  }
}

/** The files in a ZIP, read from the list at its end: name → where it is.
 *  Folders and encrypted files are left out. */
export function zipEntries(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  // The list of files is at the end, before a comment of up to 64 KB.
  let end = bytes.length - 22;
  while (end >= 0 && end > bytes.length - 65_558 && view.getUint32(end, true) !== 0x06054b50) end -= 1;
  if (end < 0 || view.getUint32(end, true) !== 0x06054b50) throw new ZipError('unreadable');

  const entries = new Map();
  const count = view.getUint16(end + 10, true);
  let at = view.getUint32(end + 16, true);
  for (let i = 0; i < count; i += 1) {
    if (at + 46 > bytes.length || view.getUint32(at, true) !== 0x02014b50) break;
    const isEncrypted = view.getUint16(at + 8, true) & 1;
    const nameLength = view.getUint16(at + 28, true);
    const name = new TextDecoder().decode(bytes.subarray(at + 46, at + 46 + nameLength));
    if (!isEncrypted && !name.endsWith('/') && !entries.has(name)) {
      entries.set(name, {
        method: view.getUint16(at + 10, true),
        size: view.getUint32(at + 20, true),
        header: view.getUint32(at + 42, true),
      });
    }
    at += 46 + nameLength + view.getUint16(at + 30, true) + view.getUint16(at + 32, true);
  }
  return entries;
}

/** One file out of a ZIP, unpacked. */
export async function unzip(bytes, path, entries = zipEntries(bytes)) {
  const entry = entries.get(path);
  if (!entry) throw new ZipError('unreadable');
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (entry.header + 30 > bytes.length || view.getUint32(entry.header, true) !== 0x04034b50) throw new ZipError('unreadable');
  const start = entry.header + 30 + view.getUint16(entry.header + 26, true) + view.getUint16(entry.header + 28, true);
  const data = bytes.subarray(start, start + entry.size);
  if (data.length !== entry.size) throw new ZipError('unreadable');
  if (entry.method === 0) return data;
  if (entry.method === 8) return inflate(data);
  throw new ZipError('unreadable');
}

async function inflate(data) {
  const reader = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  const pieces = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > MAX_FILE_BYTES) {
      void reader.cancel();
      throw new ZipError('large');
    }
    pieces.push(value);
  }
  return joined(pieces);
}

function joined(pieces) {
  const whole = new Uint8Array(pieces.reduce((n, piece) => n + piece.length, 0));
  let at = 0;
  for (const piece of pieces) {
    whole.set(piece, at);
    at += piece.length;
  }
  return whole;
}

// =============================================================================
// WRITING
// =============================================================================

const CRC_TABLE = Uint32Array.from({ length: 256 }, (_, index) => {
  let crc = index;
  for (let bit = 0; bit < 8; bit += 1) crc = crc & 1 ? 0xedb88320 ^ (crc >>> 1) : crc >>> 1;
  return crc >>> 0;
});

export function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) crc = CRC_TABLE[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}

/** Little-endian fields, as `[size, value]` pairs. */
function fields(...list) {
  const out = new DataView(new ArrayBuffer(list.reduce((n, [size]) => n + size, 0)));
  let at = 0;
  for (const [size, value] of list) {
    if (size === 2) out.setUint16(at, value, true);
    else out.setUint32(at, value, true);
    at += size;
  }
  return new Uint8Array(out.buffer);
}

/** A ZIP of `files`, each `{ path, data }`. A folder's path ends with `/`, and
 *  it has no data. */
export function zip(files, date = new Date()) {
  const time = (date.getHours() << 11) | (date.getMinutes() << 5) | (date.getSeconds() >> 1);
  const day = (Math.max(date.getFullYear() - 1980, 0) << 9) | ((date.getMonth() + 1) << 5) | date.getDate();
  const body = [];
  const directory = [];
  let offset = 0;
  for (const { path, data } of files) {
    const name = new TextEncoder().encode(path);
    const contents = data || new Uint8Array();
    // Version 2.0, a UTF-8 name, stored, then when, its checksum and sizes.
    const common = [[2, 20], [2, 0x0800], [2, 0], [2, time], [2, day], [4, crc32(contents)], [4, contents.length], [4, contents.length], [2, name.length], [2, 0]];
    const header = fields([4, 0x04034b50], ...common);
    body.push(header, name, contents);
    // No comment, first disk, no attributes but whether it's a folder.
    directory.push(fields([4, 0x02014b50], [2, 20], ...common, [2, 0], [2, 0], [2, 0], [4, data ? 0 : 0x10], [4, offset]), name);
    offset += header.length + name.length + contents.length;
  }
  const list = joined(directory);
  const end = fields([4, 0x06054b50], [2, 0], [2, 0], [2, files.length], [2, files.length], [4, list.length], [4, offset], [2, 0]);
  return joined([...body, list, end]);
}
