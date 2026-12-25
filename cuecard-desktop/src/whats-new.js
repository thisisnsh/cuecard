/**
 * What's new in this version, on a card over whatever is on screen: once after
 * an update, and again from Help.
 *
 * Entries are keyed by version, so a release that forgets to add its own shows
 * nothing rather than the last release's. The Mac and Windows apps have
 * version numbers of their own. Only this version's entries are kept.
 */

import { t } from './i18n.js';
import { appVersion, getStored, setStored, track, trackClick } from './tauri.js';
import { escapeHtml } from './ui.js';
import { icon } from './icons.js';

const RELEASES = {
  // Mac
  '1.21.0': [
    t('Record video or audio while you read, and play back your takes.'),
    t('Voice Control moves your script as you read it aloud.'),
    t('Suggestions AI finds fixes, cues and line breaks for your script.'),
    t('Import scripts from PDF, Word, rich text and TextPack files.'),
    t('Share your scripts and takes with other apps.'),
    t('Use CueCard in Spanish, French, Portuguese or Russian.'),
  ],
  // Windows
  '1.7.0': [
    t('Record video or audio while you read, and play back your takes.'),
    t('Voice Control moves your script as you read it aloud.'),
    t('Import scripts from PDF, Word, rich text and TextPack files.'),
    t('Share your scripts and takes with other apps.'),
    t('Use CueCard in Spanish, French, Portuguese or Russian.'),
  ],
};

let version = '';

/** Find out which version this is. Before anything else here. */
export async function loadWhatsNew() {
  version = await appVersion();
}

export const hasWhatsNew = () => Boolean(RELEASES[version]);

/** Show this version's features if they haven't been seen. A fresh install has
 *  only just met the app, so it skips them. Counted as seen once shown.
 *  True if they're shown. */
export async function showWhatsNewIfUnseen({ isNewInstall, onClose }) {
  const key = `new-features-${version}`;
  if (!hasWhatsNew() || (await getStored(key))) return false;
  await setStored(key, true);
  if (isNewInstall) return false;
  track('whats_new_shown', { version });
  showWhatsNew({ onClose });
  return true;
}

export function showWhatsNew({ onClose } = {}) {
  const features = RELEASES[version];
  if (!features || document.querySelector('.whats-new-layer')) return;
  const layer = document.createElement('div');
  layer.className = 'overlay whats-new-layer';
  layer.innerHTML = `
    <div class="whats-new" role="dialog" aria-modal="true" aria-labelledby="whats-new-title">
      <button class="glass-btn whats-new-close" aria-label="${escapeHtml(t('Close'))}" title="${escapeHtml(t('Close'))}">${icon('xmark', 14)}</button>
      <div class="whats-new-scroll">
        <h2 class="whats-new-title" id="whats-new-title">${escapeHtml(t("What's New"))}</h2>
        <img class="whats-new-icon" src="assets/icon.png" alt="">
        <p class="whats-new-app"><strong>CueCard</strong><span>${escapeHtml(t('Version %@', version))}</span></p>
        <ul class="whats-new-list">
          ${features.map((feature) => `<li>${icon('sparkles', 13)}<span>${escapeHtml(feature)}</span></li>`).join('')}
        </ul>
      </div>
    </div>`;
  document.getElementById('overlay-host').append(layer);

  const close = () => {
    document.removeEventListener('keydown', onKey, true);
    layer.classList.remove('is-in');
    setTimeout(() => layer.remove(), 220);
    onClose?.();
  };
  const onKey = (event) => {
    if (event.key !== 'Escape') return;
    event.stopPropagation();
    close();
  };
  layer.querySelector('.whats-new-close').addEventListener('click', () => {
    trackClick('whats_new_close', 'whats_new');
    close();
  });
  document.addEventListener('keydown', onKey, true);
  requestAnimationFrame(() => layer.classList.add('is-in'));
  const card = layer.querySelector('.whats-new');
  card.tabIndex = -1;
  card.focus({ preventScroll: true });
}
