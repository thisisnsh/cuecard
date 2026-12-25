/**
 * The row at the top of the teleprompter and of cards, the same in both, as on
 * the phone: Close and the timer on the left, and on the right Recording
 * Options, the shortcuts and Settings. What's being read is named in
 * the middle.
 *
 * Everything but the timer fades while the script is read, or the camera
 * records. The timer moves to the middle meanwhile.
 */

import { t } from './i18n.js';
import { icon } from './icons.js';

export const readerBarHtml = () => `
  <div class="prompter-bar" data-tauri-drag-region>
    <div class="prompter-bar-side bar-fades" data-tauri-drag-region>
      <button class="glass-btn" data-role="close" aria-label="${t('Close')}" title="${t('Close')} (Esc)">${icon('xmark', 16)}</button>
    </div>
    <div class="prompter-heading bar-fades" data-tauri-drag-region>
      <span class="prompter-title" data-tauri-drag-region></span>
      <span class="prompter-subtitle" data-tauri-drag-region></span>
    </div>
    <div class="prompter-bar-side is-trailing bar-fades" data-tauri-drag-region>
      <button class="glass-btn" data-role="shortcuts" aria-label="${t('Keyboard Shortcuts')}" title="${t('Keyboard Shortcuts')}">${icon('keyboard', 16)}</button>
      <button class="glass-btn" data-role="settings" aria-label="${t('Settings')}" title="${t('Settings')}">${icon('gear', 16)}</button>
    </div>
    <span class="prompter-timer" data-tauri-drag-region>00:00</span>
  </div>`;

/** The bar's pieces, and what both readers do with them. */
export function readerBar(root) {
  const bar = root.querySelector('.prompter-bar');
  const heading = bar.querySelector('.prompter-heading');
  const title = bar.querySelector('.prompter-title');
  const subtitle = bar.querySelector('.prompter-subtitle');
  return {
    bar,
    timer: bar.querySelector('.prompter-timer'),
    trailing: bar.querySelector('.prompter-bar-side.is-trailing'),
    close: bar.querySelector('[data-role="close"]'),
    shortcuts: bar.querySelector('[data-role="shortcuts"]'),
    settings: bar.querySelector('[data-role="settings"]'),

    setHeading(text, detail) {
      title.textContent = text || '';
      title.hidden = !text;
      subtitle.textContent = detail || '';
      subtitle.hidden = !detail;
      heading.hidden = !text && !detail;
    },
  };
}
