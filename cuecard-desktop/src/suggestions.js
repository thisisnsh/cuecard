/**
 * Suggestions AI: Apple Intelligence reads the script on this Mac and
 * suggests fixes, cues, line breaks and emphasis, as on the iPhone. The
 * suggestions are marked in the script and listed beside it, each accepted
 * or rejected; editing the script by hand puts them away, since they were
 * found for the words as they were.
 */

import { t } from './i18n.js';
import { findSuggestions } from './native.js';
import { escapeHtml } from './ui.js';
import { icon } from './icons.js';
import { track, trackClick } from './tauri.js';
import { CARD_CHARACTER_LIMIT, SEPARATOR_TAG } from './parser.js';
import { recordProblem } from './support.js';

const KIND_NAMES = {
  spelling: t('Spelling'),
  missing_words: t('Missing Words'),
  rewrite: t('Rewrite'),
  cue: t('Add Cue'),
  anchor: t('Add Anchor'),
  line_break: t('Line Break'),
  bold: t('Bold'),
  italic: t('Italic'),
};

/** Text as the list shows it: a new line or card said in words. */
function shown(text) {
  const visible = String(text)
    .replaceAll(SEPARATOR_TAG, ` ⏎ ${t('New Card')} `)
    .replace(/\n/g, ' ⏎ ')
    .replace(/\s+/g, ' ')
    .trim();
  return visible.length > 160 ? `${visible.slice(0, 157)}…` : visible;
}

/**
 * @param host Where the status and the list go: over the editor.
 * @param getMode `teleprompter` or `cards`.
 * @param getScript The script as it is now.
 * @param applyEdit Replace `[start, end)` with `replacement` in the script.
 * @param setMarks Mark the suggestions in the editor: `[{ start, end, id, focused }]`.
 * @param onFocus Show a suggestion's place in the editor.
 * @param onFinished Called with a review's numbers once it's seen through.
 */
export function createSuggestionsReview({ host, getMode, getScript, applyEdit, setMarks, onFocus, onFinished, onChange }) {
  const status = document.createElement('div');
  status.className = 'ai-status';
  status.hidden = true;
  const panel = document.createElement('div');
  panel.className = 'suggestions-panel';
  panel.hidden = true;
  host.append(status, panel);

  const review = {
    active: false,
    running: false,
    script: '',
    suggestions: [],
    edits: [],
    metrics: null,
    focusedId: null,
    handle: null,
    hasSuggested: false,
    nextId: 0,
  };

  function start() {
    end();
    const mode = getMode();
    review.active = true;
    review.running = true;
    review.script = getScript();
    review.metrics = { isDeck: mode === 'cards', found: 0, accepted: 0, rejected: 0 };
    review.hasSuggested = false;
    track('suggestions_started', { mode });
    review.handle = findSuggestions(review.script, {
      cardLimit: mode === 'cards' ? CARD_CHARACTER_LIMIT : null,
      onFound: add,
    });
    review.handle.promise.then(
      (scriptLanguage) => {
        review.running = false;
        review.handle = null;
        // Only for a report, not for analytics.
        review.metrics.scriptLanguage = scriptLanguage;
        trackClick('suggestions_finished', 'home', { found: review.hasSuggested ? 1 : 0 });
        finishIfDone();
        render();
      },
      (error) => {
        review.running = false;
        review.handle = null;
        recordProblem('Suggestions AI', error);
        const message = String(error?.message || t("Suggestions couldn't be made right now."));
        end();
        showError(message);
      }
    );
    render();
  }

  /** Close the review, dropping whatever hasn't been decided. */
  function end() {
    review.handle?.cancel();
    review.handle = null;
    review.active = false;
    review.running = false;
    review.suggestions = [];
    review.edits = [];
    review.focusedId = null;
    review.metrics = null;
    errorText = '';
    render();
  }

  /** A review seen through: if it suggested anything, there's something to rate. */
  function finish() {
    const metrics = review.metrics;
    end();
    if (metrics) {
      track(metrics.isDeck ? 'suggestions_cards_review' : 'suggestions_teleprompter_review', {
        found: metrics.found,
        accepted: metrics.accepted,
        rejected: metrics.rejected,
      });
    }
    if (metrics?.found > 0) onFinished?.(metrics);
  }

  /** Found against the script as it was handed over: moved past whatever has
   *  been accepted since, and kept only if its words are still there. */
  function add(found) {
    const text = review.script;
    for (const item of found) {
      let location = item.location;
      for (const edit of review.edits) if (edit.location <= location) location += edit.delta;
      const end = location + item.length;
      if (end > text.length || text.slice(location, end) !== item.original) continue;
      const overlaps = review.suggestions.some((s) => {
        const sEnd = s.location + s.length;
        return Math.min(sEnd, end) - Math.max(s.location, location) > 0;
      });
      if (overlaps) continue;
      review.suggestions.push({ ...item, location, id: `s${(review.nextId += 1)}` });
      review.metrics.found += 1;
      review.hasSuggested = true;
    }
    review.suggestions.sort((a, b) => a.location - b.location);
    render();
  }

  function accept(id) {
    const index = review.suggestions.findIndex((s) => s.id === id);
    if (index < 0) return;
    const [suggestion] = review.suggestions.splice(index, 1);
    review.metrics.accepted += 1;
    const end = suggestion.location + suggestion.length;
    const delta = suggestion.replacement.length - suggestion.length;
    review.script = review.script.slice(0, suggestion.location) + suggestion.replacement + review.script.slice(end);
    review.edits.push({ location: suggestion.location, delta });
    for (const s of review.suggestions) if (s.location >= end) s.location += delta;
    trackClick('suggestion_accept', 'home', { kind: suggestion.kind });
    applyEdit(suggestion.location, end, suggestion.replacement, review.script);
    removed(suggestion);
  }

  function reject(id) {
    const index = review.suggestions.findIndex((s) => s.id === id);
    if (index < 0) return;
    const [suggestion] = review.suggestions.splice(index, 1);
    review.metrics.rejected += 1;
    trackClick('suggestion_reject', 'home', { kind: suggestion.kind });
    removed(suggestion);
  }

  function removed(suggestion) {
    if (review.focusedId === suggestion.id) review.focusedId = null;
    finishIfDone();
    render();
  }

  /** Everything suggested has been decided on, so the review closes. With
   *  nothing found at all, it stays open to say so. */
  function finishIfDone() {
    if (review.running || review.suggestions.length || !review.hasSuggested) return;
    finish();
  }

  let errorText = '';
  function showError(message) {
    errorText = message;
    render();
    setTimeout(() => {
      if (errorText === message) {
        errorText = '';
        render();
      }
    }, 5000);
  }

  // ---------------------------------------------------------------------------
  // DRAWING
  // ---------------------------------------------------------------------------

  function render() {
    const { active, running, suggestions } = review;
    status.hidden = !active && !errorText;
    if (errorText) {
      status.innerHTML = `<span class="ai-icon">${icon('warning', 14)}</span><span>${escapeHtml(errorText)}</span>`;
    } else if (active) {
      const text = running ? t('Suggesting changes') : suggestions.length ? t('Click a suggestion to accept or reject it') : t('No suggestions');
      const symbol = running ? 'sparkles' : suggestions.length ? 'sparkles' : 'check';
      status.innerHTML = `<span class="ai-icon${running ? ' is-live' : ''}">${icon(symbol, 14)}</span><span>${escapeHtml(text)}</span>
        <button class="ai-status-close" aria-label="${t('Close Suggestions')}" title="${t('Close Suggestions')}">${icon('xmark', 10, 2.4)}</button>`;
      status.querySelector('.ai-status-close').addEventListener('click', () => {
        trackClick('suggestions_close', 'home');
        if (review.hasSuggested) finish();
        else end();
      });
    }

    panel.hidden = !active || !suggestions.length;
    if (!panel.hidden) {
      panel.innerHTML = `
        <header class="suggestions-head">
          <span class="suggestions-count">${t('%lld Suggestions', suggestions.length)}</span>
          <button class="text-btn" data-role="reject-all">${t('Reject All')}</button>
          <button class="text-btn is-strong" data-role="accept-all">${t('Accept All')}</button>
        </header>
        <div class="suggestions-list">
          ${suggestions.map((s) => `
            <div class="suggestion${s.id === review.focusedId ? ' is-focused' : ''}" data-id="${s.id}">
              <button class="suggestion-body" data-role="focus">
                <span class="suggestion-kind">${escapeHtml(KIND_NAMES[s.kind] || t('Change'))}</span>
                ${s.original ? `<span class="suggestion-original">${escapeHtml(shown(s.original))}</span>` : ''}
                <span class="suggestion-replacement">${escapeHtml(shown(s.replacement) || t('Remove'))}</span>
              </button>
              <div class="suggestion-actions">
                <button class="icon-btn is-small" data-role="reject" aria-label="${t('Reject')}" title="${t('Reject')}">${icon('xmark', 13, 2.2)}</button>
                <button class="icon-btn is-small is-accept" data-role="accept" aria-label="${t('Accept')}" title="${t('Accept')}">${icon('check', 13, 2.4)}</button>
              </div>
            </div>`).join('')}
        </div>`;
      panel.querySelector('[data-role="accept-all"]').addEventListener('click', () => {
        trackClick('suggestions_accept_all', 'home', { count: review.suggestions.length });
        // From the end back, so the places of those before don't move.
        [...review.suggestions].reverse().forEach((s) => accept(s.id));
      });
      panel.querySelector('[data-role="reject-all"]').addEventListener('click', () => {
        trackClick('suggestions_reject_all', 'home', { count: review.suggestions.length });
        [...review.suggestions].forEach((s) => reject(s.id));
      });
      panel.querySelectorAll('.suggestion').forEach((row) => {
        const id = row.dataset.id;
        row.querySelector('[data-role="accept"]').addEventListener('click', () => accept(id));
        row.querySelector('[data-role="reject"]').addEventListener('click', () => reject(id));
        row.querySelector('[data-role="focus"]').addEventListener('click', () => focus(id));
      });
    }

    setMarks(
      active
        ? suggestions.map((s) => ({ start: s.location, end: s.location + s.length, id: s.id, focused: s.id === review.focusedId }))
        : []
    );
    onChange?.();
  }

  function focus(id) {
    review.focusedId = id;
    const suggestion = review.suggestions.find((s) => s.id === id);
    render();
    if (suggestion) onFocus?.(suggestion.location, suggestion.location + suggestion.length);
  }

  return {
    start,
    end,
    isActive: () => review.active,
    toggle() {
      if (review.active) {
        trackClick('suggestions_close', 'home');
        if (review.hasSuggested) finish();
        else end();
      } else {
        trackClick('suggestions', 'home', { mode: getMode() });
        start();
      }
    },
    /** The script changed. Unless it's to what accepting gave it, the
     *  suggestions no longer line up with it. */
    scriptChanged(text) {
      if (!review.active || text === review.script) return;
      end();
    },
    /** A suggestion's mark in the editor was clicked. */
    focus,
  };
}
