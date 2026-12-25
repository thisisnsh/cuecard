/**
 * When to ask for an App Store review of the Mac app, as the phone app does:
 * after the 6th time the teleprompter is used, and every 20th one after. macOS
 * shows the prompt at most a few times a year and ignores the rest. The
 * Windows app isn't in a store, so it never asks.
 */

import { getStored, isMac, requestReview, setStored, track } from './tauri.js';

const KEY = 'review_session_count';
const INTERVAL = 20;

/** The teleprompter was closed. Asks once the window is calm. */
export async function readerClosed() {
  if (!isMac) return;
  const count = ((await getStored(KEY)) || 0) + 1;
  await setStored(KEY, count);
  if (count % INTERVAL !== 6) return;
  setTimeout(() => {
    track('review_prompt_requested', { session_count: count });
    void requestReview();
  }, 800);
}
