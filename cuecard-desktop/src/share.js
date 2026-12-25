/**
 * Sharing with other apps: the Mac's own Share menu, and on Windows the one
 * the web view opens. Where a file can't be shared that way, `false` says so,
 * for whoever asked to save it instead.
 */

import { t } from './i18n.js';
import { fileSource, shareItems, shareFileSave } from './tauri.js';
import { showToast } from './ui.js';

/** Windows shares from memory, so a long video is better sent from its folder. */
const MAX_SHARED_BYTES = 500 * 1024 * 1024;

const rectOf = (el) => {
  const { x, y, width, height } = el.getBoundingClientRect();
  return { x, y, width, height };
};

/** The web view's own Share. True if it opened, even if nothing was then chosen. */
async function webShare(data) {
  if (!navigator.share || (data.files && !navigator.canShare?.(data))) return false;
  try {
    await navigator.share(data);
    return true;
  } catch (error) {
    return error?.name === 'AbortError';
  }
}

/** Share some text, beside the control `anchor`. Copied if it can't be. */
export async function shareText(text, anchor) {
  if (await shareItems({ text, rect: rectOf(anchor) })) return;
  if (await webShare({ text })) return;
  await navigator.clipboard?.writeText(text).catch(() => {});
  showToast(t('Copied'));
}

/** Share a file made for it, by its name and bytes. False if it can't be. */
export async function shareFile(name, bytes, type, anchor) {
  const rect = rectOf(anchor);
  if (await shareFileSave(name, bytes)) {
    if (await shareItems({ file: name, rect })) return true;
  }
  return webShare({ files: [new File([bytes], name, { type })] });
}

/** Share a take's own file. False if it can't be. */
export async function shareTake(take, anchor) {
  if (await shareItems({ take: take.id, rect: rectOf(anchor) })) return true;
  if (!navigator.share || take.size > MAX_SHARED_BYTES) return false;
  try {
    const blob = await (await fetch(fileSource(take.path))).blob();
    const name = take.path.split(/[\\/]/).pop();
    return await webShare({ files: [new File([blob], name, { type: blob.type })] });
  } catch {
    return false;
  }
}
