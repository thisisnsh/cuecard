/**
 * Tips, as the phone shows them in place of Help buttons: the first time a
 * screen is shown, a bubble points at each of its features in turn, one tip
 * at a time, with Previous and Next. Each tip is remembered once it's shown,
 * by its screen and feature, so a new feature needs only a tip of its own to
 * be introduced. Tips in Settings shows the screen's tips again.
 *
 * A tip waits while a sheet or an alert covers the window, and carries on
 * where it was once they're gone.
 */

import { language, t } from './i18n.js';
import { getStored, setStored, track, trackClick } from './tauri.js';
import { icon } from './icons.js';
import { escapeHtml } from './ui.js';

const SEEN_KEY = 'walkthrough_seen_tips';

/** Let the screen settle — a sheet closing, a reader opening — before a tip. */
const SETTLE = 650;

const INSET = 12;
const GAP = 13;
const WIDTH = 288;
/** Less room than this beside the control, and the tip goes to the top. */
const LEAST_HEIGHT = 110;

let seen = new Set();
let loaded = false;

async function loadSeen() {
  if (loaded) return;
  loaded = true;
  const stored = await getStored(SEEN_KEY);
  if (Array.isArray(stored)) seen = new Set(stored.filter((key) => typeof key === 'string'));
}

const keyOf = (page, step) => `${page}|${step.spot}|${step.revision || 1}`;

/** Mark a tip shown. True the first time. */
function markShown(page, step) {
  const key = keyOf(page, step);
  if (seen.has(key)) return false;
  seen.add(key);
  void setStored(SEEN_KEY, [...seen].sort());
  return true;
}

/** "Text Size and Margins". */
const listOf = (names) =>
  typeof Intl.ListFormat === 'function' ? new Intl.ListFormat(language, { type: 'conjunction' }).format(names) : names.join(', ');

/**
 * @param host Where the bubble goes, over the screens.
 * @param isCovered Whether a sheet, alert or menu covers the window now.
 */
export function createTips(host, { isCovered = () => false } = {}) {
  const bubble = document.createElement('div');
  bubble.className = 'tip';
  bubble.hidden = true;
  bubble.setAttribute('role', 'dialog');
  host.appendChild(bubble);

  /** What's showing: the screen, its tips, and which one. */
  let queue = null;
  let pending = null;
  let pendingPage = null;
  let following = null;
  /** Screens whose tips were offered on this visit. */
  const offered = new Set();

  function close() {
    queue = null;
    bubble.hidden = true;
    clearTimeout(following);
    following = null;
  }

  /** The control a tip points at, where it can be seen: at most 44 tall for
   *  something as big as the script, so the tip stays near its top. */
  function anchorRect(step) {
    const target = step.target?.();
    if (!target) return null;
    if (target instanceof Element && (!target.isConnected || target.closest('[hidden]'))) return null;
    const rect = target.getBoundingClientRect();
    if (rect.width < 4 || rect.height < 4) return null;
    if (target instanceof Element) {
      const style = getComputedStyle(target);
      if (style.visibility === 'hidden' || Number(style.opacity) < 0.05) return null;
    }
    const box = host.getBoundingClientRect();
    const top = Math.max(rect.top, box.top);
    const bottom = Math.min(rect.bottom, box.bottom);
    if (bottom - top < 4) return null;
    return {
      left: rect.left - box.left,
      right: rect.right - box.left,
      top: top - box.top,
      bottom: (step.isContent ? Math.min(bottom, top + 44) : bottom) - box.top,
    };
  }

  function render() {
    if (!queue) return;
    const { page, steps, index } = queue;
    const step = steps[index];
    const count = steps.length;
    bubble.innerHTML = `
      <span class="tip-arrow"></span>
      <button class="tip-close" data-role="close" aria-label="${t('Dismiss Tip')}" title="${t('Dismiss Tip')}">${icon('xmark', 13, 2.2)}</button>
      <h3 class="tip-title">${escapeHtml(step.title)}</h3>
      <div class="tip-body">
        <p class="tip-detail">${escapeHtml(step.detail)}</p>
        ${step.settings?.length ? `<p class="tip-settings">${escapeHtml(t('In Settings, look for %@.', listOf(step.settings)))}</p>` : ''}
      </div>
      ${count > 1 ? `
        <div class="tip-footer">
          <span class="tip-count" aria-label="${t('Tip %1$lld of %2$lld', index + 1, count)}">${index + 1}/${count}</span>
          <button class="tip-step" data-role="previous" aria-label="${t('Previous Tip')}" ${index > 0 ? '' : 'disabled'}>${icon('chevronLeft', 15, 2.2)}</button>
          <button class="tip-step" data-role="next" aria-label="${t('Next Tip')}" ${index + 1 < count ? '' : 'disabled'}>${icon('chevronRight', 15, 2.2)}</button>
        </div>` : ''}`;
    bubble.setAttribute('aria-label', step.title);
    if (markShown(page, step)) track('walkthrough_tip_shown', { screen_name: page, tip: step.spot });
    place();
  }

  /** Beside its control, on the roomier side, with the arrow at it. */
  function place() {
    if (!queue) return;
    const covered = isCovered();
    bubble.hidden = covered;
    if (covered) return;

    const room = { width: host.clientWidth, height: host.clientHeight };
    const width = Math.max(0, Math.min(WIDTH, room.width - 2 * INSET));
    bubble.style.width = `${width}px`;
    bubble.style.maxHeight = '';
    let anchor = anchorRect(queue.steps[queue.index]);

    const above = anchor ? Math.min(room.height - INSET, anchor.top - GAP) : 0;
    const below = anchor ? Math.max(INSET, anchor.bottom + GAP) : 0;
    const pointsDown = Boolean(anchor) && above > room.height - below;
    const maxHeight = anchor ? Math.max(0, pointsDown ? above - INSET : room.height - below - INSET) : room.height - 2 * INSET;
    if (anchor && maxHeight < LEAST_HEIGHT) anchor = null;

    const limit = anchor ? maxHeight : room.height - 2 * INSET;
    bubble.style.maxHeight = `${limit}px`;
    const height = Math.min(bubble.offsetHeight, limit);
    const left = anchor
      ? Math.min(Math.max(INSET, (anchor.left + anchor.right) / 2 - width / 2), room.width - width - INSET)
      : (room.width - width) / 2;
    const top = anchor ? (pointsDown ? above - height : below) : INSET;
    bubble.style.left = `${left}px`;
    bubble.style.top = `${top}px`;

    const arrow = bubble.querySelector('.tip-arrow');
    bubble.classList.toggle('points-down', Boolean(anchor) && pointsDown);
    bubble.classList.toggle('points-up', Boolean(anchor) && !pointsDown);
    if (arrow) {
      arrow.hidden = !anchor;
      if (anchor) arrow.style.left = `${Math.min(Math.max(18, (anchor.left + anchor.right) / 2 - left), width - 18)}px`;
    }
  }

  /** Follow the control as the screen moves under the tip. */
  function follow() {
    place();
    following = setTimeout(follow, 120);
  }

  function step(by) {
    if (!queue) return;
    const next = queue.index + by;
    if (next < 0 || next >= queue.steps.length) return;
    trackClick(by > 0 ? 'walkthrough_next' : 'walkthrough_previous', queue.page);
    queue.index = next;
    render();
  }

  bubble.addEventListener('click', (event) => {
    const role = event.target.closest('[data-role]')?.dataset.role;
    if (role === 'close') {
      trackClick('walkthrough_close', queue?.page);
      close();
    } else if (role === 'next') step(1);
    else if (role === 'previous') step(-1);
  });

  // Esc dismisses the tip before the screen under it hears the key.
  window.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape' || !queue || bubble.hidden || isCovered()) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    trackClick('walkthrough_close', queue.page);
    close();
  }, true);

  window.addEventListener('resize', () => place());

  /** Show `steps` from the first, once whatever covers the window is gone. */
  function present(page, steps) {
    close();
    if (!steps.length) return;
    queue = { page, steps, index: 0 };
    render();
    follow();
  }

  /**
   * After a moment, wait for the window to be clear and show this screen's
   * tips: the ones not shown before, or every one for a replay.
   */
  function schedule(page, catalog, { replay = false } = {}) {
    clearTimeout(pending);
    pendingPage = page;
    pending = setTimeout(async function attempt() {
      await loadSeen();
      if (isCovered()) {
        pending = setTimeout(attempt, 300);
        return;
      }
      pending = null;
      pendingPage = null;
      const steps = catalog();
      present(page, replay ? steps : steps.filter((s) => !seen.has(keyOf(page, s))));
    }, SETTLE);
  }

  return {
    /** A screen came up: offer its tips not shown before, once a visit. */
    visit(page, catalog) {
      if (offered.has(page)) return;
      offered.add(page);
      schedule(page, catalog);
    },

    /** The screen was left: its tips go, to be offered again next time. */
    leave(page) {
      offered.delete(page);
      if (queue?.page === page) close();
      if (pendingPage === page) {
        clearTimeout(pending);
        pending = null;
        pendingPage = null;
      }
    },

    /** Tips in Settings: every tip of the screen it was opened from. */
    replay(page, catalog) {
      offered.add(page);
      schedule(page, catalog, { replay: true });
    },

    close,
    isShowing: () => Boolean(queue),
    reposition: place,
  };
}
