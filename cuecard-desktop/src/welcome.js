/**
 * The first thing a new install opens on, as on the phone. Clicking through
 * is remembered, so it's seen once.
 */

import { t } from './i18n.js';
import { getStored, openUrl, setStored, trackClick, trackScreen } from './tauri.js';
import { escapeHtml } from './ui.js';
import { icon } from './icons.js';

const PENDING = 'welcome_pending';
const PRIVACY_POLICY = 'https://cuecard.dev/privacy/';

/** Show the welcome to a new install, or to one that closed the app on it.
 *  Resolves once it's been clicked through, or right away for anyone else. */
export async function welcomeNewInstall(isNewInstall) {
  if (isNewInstall) await setStored(PENDING, true);
  else if (!(await getStored(PENDING))) return;

  trackScreen('welcome');
  const screen = document.createElement('div');
  screen.className = 'overlay welcome';
  screen.setAttribute('role', 'dialog');
  screen.setAttribute('aria-modal', 'true');
  screen.setAttribute('aria-label', 'CueCard');
  screen.setAttribute('data-tauri-drag-region', '');
  screen.innerHTML = `
    <div class="welcome-about" data-tauri-drag-region>
      <img class="welcome-icon" src="assets/icon.png" alt="" data-tauri-drag-region>
      <h1 class="welcome-title" data-tauri-drag-region>CueCard</h1>
      <p class="welcome-tagline" data-tauri-drag-region>${escapeHtml(t('Floating Teleprompter'))}</p>
    </div>
    <div class="welcome-start">
      <p class="welcome-note">${escapeHtml(t('No account needed. Scripts stay on this device.'))}</p>
      <button class="filled-btn welcome-btn" data-role="start">${escapeHtml(t('Get Started'))}</button>
      <button class="welcome-link" data-role="privacy">${escapeHtml(t('Privacy policy'))} ${icon('arrowUpRight', 10)}</button>
    </div>`;
  document.getElementById('overlay-host').append(screen);
  const start = screen.querySelector('[data-role="start"]');
  // Return starts, without a ring on the button before any key is pressed.
  screen.tabIndex = -1;
  screen.focus({ preventScroll: true });
  screen.addEventListener('keydown', (event) => {
    if (event.key === 'Enter' && event.target === screen) start.click();
  });

  screen.querySelector('[data-role="privacy"]').addEventListener('click', () => {
    trackClick('privacy_policy', 'welcome');
    void openUrl(PRIVACY_POLICY);
  });
  await new Promise((resolve) => start.addEventListener('click', resolve, { once: true }));
  trackClick('get_started', 'welcome');
  await setStored(PENDING, false);
  screen.classList.add('is-leaving');
  setTimeout(() => screen.remove(), 260);
}
