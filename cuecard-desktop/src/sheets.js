/**
 * The sheets the editor opens: the timer for the mode being written in, a
 * saved script's versions, and help.
 */

import { locale, t } from './i18n.js';
import { icon } from './icons.js';
import * as notes from './notes.js';
import { formatDuration } from './parser.js';
import {
  COUNTDOWN_RANGE,
  currentTheme,
  modeKey,
  onSettingsChange,
  setSetting,
  settings,
  timerDuration,
  timerStageColor,
  timerStyle,
} from './settings.js';
import { openThemeSheet } from './theme-sheet.js';
import { track, trackClick, trackScreen } from './tauri.js';
import * as ui from './ui.js';
import { aiAvailability, aiContextSize, aiReady, askModel } from './native.js';
import { recordProblem } from './support.js';

const esc = ui.escapeHtml;

// =============================================================================
// A WHEEL, AS NEAR AS A WINDOW GETS TO ONE
// =============================================================================

/** Scroll it, click it, or type. `range()` can change as other wheels do. */
export function createWheel(el, { range, get, set, pad = 2, label }) {
  let typed = '';
  let typedAt = 0;
  let wheelDelta = 0;

  el.classList.add('wheel');
  el.tabIndex = 0;
  el.setAttribute('role', 'spinbutton');
  if (label) el.setAttribute('aria-label', label);

  function render() {
    const [min, max] = range();
    const value = Math.min(Math.max(get(), min), max);
    const span = max - min + 1;
    const at = (n) => String(((((n - min) % span) + span) % span) + min).padStart(pad, '0');
    // With only two or three to pick from, wrapping would show the same number
    // above and below, so the ends stop instead.
    const wraps = span > 3;
    const above = wraps || value > min ? at(value - 1) : '';
    const below = wraps || value < max ? at(value + 1) : '';
    el.innerHTML = `
      <div class="wheel-row">${span > 1 ? above : ''}</div>
      <div class="wheel-row is-current">${at(value)}</div>
      <div class="wheel-row">${span > 1 ? below : ''}</div>
      <div class="wheel-band"></div>`;
    el.setAttribute('aria-valuenow', String(value));
    el.setAttribute('aria-valuemin', String(min));
    el.setAttribute('aria-valuemax', String(max));
  }

  // Wraps, because the faded rows above and below say it will.
  const step = (by) => {
    const [min, max] = range();
    const span = max - min + 1;
    set(((((get() - min + by) % span) + span) % span) + min);
    render();
  };

  // One number per notch of a mouse wheel, rather than five.
  el.addEventListener('wheel', (event) => {
    event.preventDefault();
    wheelDelta += event.deltaY;
    if (Math.abs(wheelDelta) < 50) return;
    step(wheelDelta > 0 ? 1 : -1);
    wheelDelta = 0;
  }, { passive: false });

  el.addEventListener('click', (event) => {
    const rows = [...el.querySelectorAll('.wheel-row')];
    const index = rows.indexOf(event.target.closest('.wheel-row'));
    if (index === 0) step(-1);
    if (index === 2) step(1);
    el.focus();
  });

  el.addEventListener('keydown', (event) => {
    if (event.key === 'ArrowUp') {
      event.preventDefault();
      step(-1);
    } else if (event.key === 'ArrowDown') {
      event.preventDefault();
      step(1);
    } else if (/^\d$/.test(event.key)) {
      // Two digits typed together are one number, as on a keypad.
      const now = Date.now();
      typed = now - typedAt < 900 ? (typed + event.key).slice(-2) : event.key;
      typedAt = now;
      const [min, max] = range();
      set(Math.min(Math.max(Number(typed), min), max));
      render();
    }
  });

  render();
  return { render };
}

// =============================================================================
// TIMER
// =============================================================================

/**
 * The timer for the mode being written in: how long it runs, when it warns
 * and the countdown before it. The colors it turns are the theme's.
 */
export function openTimerSheet(mode) {
  const isTeleprompter = mode === 'teleprompter';
  const key = (name) => modeKey(mode, name);
  const style = () => timerStyle(mode);
  const duration = () => timerDuration(mode);
  const setStyle = (changes) => setSetting(key('timerStyle'), { ...style(), ...changes });

  trackScreen('timer');
  const sheet = ui.presentSheet({
    title: isTeleprompter ? t('Teleprompter Timer') : t('Cards Timer'),
    className: 'is-compact',
    onClose: () => {
      unsubscribe();
      trackClick('timer_done', 'timer');
    },
  });

  sheet.body.innerHTML = `
    <div class="sheet-page">
      <section class="group">
        <div class="cells"><div class="timer-preview" data-role="preview"></div></div>
      </section>

      <section class="group">
        <div class="cells">
          <div class="cell timer-row">
            <span class="cell-title">${t('Duration')}</span>
            <span class="time-wheels">
              <span data-wheel="minutes"></span><span class="wheel-unit">${t('min')}</span>
              <span data-wheel="seconds"></span><span class="wheel-unit">${t('sec')}</span>
            </span>
          </div>
          <div class="cell timer-row" data-row="warning">
            <span class="cell-title">${t('Warn in Last')}</span>
            <span class="time-wheels">
              <span data-wheel="warn-minutes"></span><span class="wheel-unit">${t('min')}</span>
              <span data-wheel="warn-seconds"></span><span class="wheel-unit">${t('sec')}</span>
            </span>
          </div>
          ${isTeleprompter ? `
          <div class="cell timer-row">
            <span class="cell-title">${t('Countdown')}</span>
            <span class="time-wheels">
              <span data-wheel="countdown"></span><span class="wheel-unit">${t('sec')}</span>
            </span>
          </div>` : ''}
        </div>
        <p class="group-footer" data-role="footer"></p>
      </section>

      <section class="group">
        <div class="cells">
          <button class="cell is-action" data-role="theme">
            <span class="cell-label">
              <span class="cell-title">${t('Theme')}</span>
              <span class="cell-sub">${t('Light or dark, colors and font.')}</span>
            </span>
            <span class="cell-value" data-role="theme-name"></span>
            <span class="cell-accessory">${icon('chevronRight', 14)}</span>
          </button>
        </div>
        <p class="group-footer">${t("The timer's colors are part of your theme.")}</p>
      </section>
    </div>`;

  const $ = (selector) => sheet.body.querySelector(selector);

  /** The warning is always short of the duration. */
  const latestWarning = () => Math.max(duration() - 1, 0);
  const clampWarning = () => {
    if (style().warningSeconds > latestWarning()) void setStyle({ warningSeconds: latestWarning() });
  };

  const wheels = [
    createWheel($('[data-wheel="minutes"]'), {
      label: t('Duration minutes'),
      range: () => [0, 59],
      get: () => settings[key('timerMinutes')],
      set: (v) => {
        void setSetting(key('timerMinutes'), v);
        clampWarning();
      },
    }),
    createWheel($('[data-wheel="seconds"]'), {
      label: t('Duration seconds'),
      range: () => [0, 59],
      get: () => settings[key('timerSeconds')],
      set: (v) => {
        void setSetting(key('timerSeconds'), v);
        clampWarning();
      },
    }),
    createWheel($('[data-wheel="warn-minutes"]'), {
      label: t('Warn in last minutes'),
      range: () => [0, Math.floor(latestWarning() / 60)],
      get: () => Math.floor(style().warningSeconds / 60),
      set: (v) => void setStyle({ warningSeconds: Math.min(v * 60 + (style().warningSeconds % 60), latestWarning()) }),
    }),
    createWheel($('[data-wheel="warn-seconds"]'), {
      label: t('Warn in last seconds'),
      range: () => {
        const minutes = Math.floor(style().warningSeconds / 60);
        const latest = latestWarning();
        return minutes === Math.floor(latest / 60) ? [0, latest % 60] : [0, 59];
      },
      get: () => style().warningSeconds % 60,
      set: (v) => void setStyle({ warningSeconds: Math.min(Math.floor(style().warningSeconds / 60) * 60 + v, latestWarning()) }),
    }),
  ];
  if (isTeleprompter) {
    wheels.push(createWheel($('[data-wheel="countdown"]'), {
      label: t('Countdown seconds'),
      range: () => COUNTDOWN_RANGE,
      pad: 1,
      get: () => settings.countdownSeconds,
      set: (v) => void setSetting('countdownSeconds', v),
    }));
  }

  function stage(title, seconds, at) {
    return `
      <div class="timer-stage">
        <span class="timer-stage-time" style="color: ${timerStageColor(at)}">${formatDuration(seconds)}</span>
        <span class="timer-stage-label">${title}</span>
      </div>`;
  }

  function render() {
    const d = duration();
    const s = style();

    $('[data-role="preview"]').innerHTML = d === 0
      ? stage(t('Counts Up'), 0, 'normal')
      : [
          stage(t('Start'), d, 'normal'),
          s.warningSeconds > 0 ? stage(t('Warning'), s.warningSeconds, 'warning') : '',
          stage(t('Overtime'), 0, 'overtime'),
        ].join('');

    $('[data-row="warning"]').hidden = d <= 1;

    const footer = [];
    if (d > 0) footer.push(t('0:00 turns off the timer.'));
    if (isTeleprompter) footer.push(t('Countdown is the time before the script starts scrolling.'));
    $('[data-role="footer"]').textContent = footer.join(' ');
    $('[data-role="footer"]').hidden = !footer.length;

    $('[data-role="theme-name"]').textContent = currentTheme().name;

    wheels.forEach((wheel) => wheel.render());
  }

  $('[data-role="theme"]').addEventListener('click', () => openThemeSheet({ from: 'timer' }));

  const unsubscribe = onSettingsChange(render);
  render();
}

// =============================================================================
// VERSIONS
// =============================================================================

/** Lines added and removed going from `before` to `after`, as runs. */
function lineDiff(before, after) {
  const a = before.split('\n');
  const b = after.split('\n');
  const n = a.length;
  const m = b.length;

  // Too long to compare line by line in good time: show it all as changed.
  if (n * m > 4_000_000) {
    return [...a.map((text) => ({ type: 'removed', text })), ...b.map((text) => ({ type: 'added', text }))];
  }

  const lcs = Array.from({ length: n + 1 }, () => new Uint32Array(m + 1));
  for (let i = n - 1; i >= 0; i -= 1) {
    for (let j = m - 1; j >= 0; j -= 1) {
      lcs[i][j] = a[i] === b[j] ? lcs[i + 1][j + 1] + 1 : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
    }
  }

  const lines = [];
  let i = 0;
  let j = 0;
  while (i < n && j < m) {
    if (a[i] === b[j]) {
      lines.push({ type: 'same', text: a[i] });
      i += 1;
      j += 1;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      lines.push({ type: 'removed', text: a[i] });
      i += 1;
    } else {
      lines.push({ type: 'added', text: b[j] });
      j += 1;
    }
  }
  while (i < n) lines.push({ type: 'removed', text: a[i++] });
  while (j < m) lines.push({ type: 'added', text: b[j++] });
  return lines;
}

const changeCount = (lines) => ({
  added: lines.filter((l) => l.type === 'added').length,
  removed: lines.filter((l) => l.type === 'removed').length,
});

/** Unchanged lines kept on show either side of a change. */
const CONTEXT = 2;

function diffHtml(lines) {
  if (!lines.some((l) => l.type !== 'same')) return '<p class="diff-empty">No changes</p>';
  const keep = lines.map((line, index) =>
    line.type !== 'same' ||
    lines.slice(Math.max(index - CONTEXT, 0), index + CONTEXT + 1).some((l) => l.type !== 'same')
  );

  const rows = [];
  let folded = 0;
  const flush = () => {
    if (folded) rows.push(`<div class="diff-fold">${t('⋯ %lld unchanged lines', folded)}</div>`);
    folded = 0;
  };
  lines.forEach((line, index) => {
    if (!keep[index]) {
      folded += 1;
      return;
    }
    flush();
    const mark = line.type === 'added' ? '+' : line.type === 'removed' ? '−' : '';
    rows.push(`<div class="diff-line is-${line.type}"><span class="diff-mark">${mark}</span><span class="diff-text">${esc(line.text) || '&nbsp;'}</span></div>`);
  });
  flush();
  return rows.join('');
}

const versionDate = (iso) =>
  new Date(iso).toLocaleString(locale, { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' });

/**
 * Every version of a saved note, newest first, to compare and restore.
 * @param onRestored Called once a version has been brought back.
 */
export function openVersionsSheet(noteId, { onRestored } = {}) {
  trackScreen('version_history');
  const sheet = ui.presentSheet({ title: t('Version History') });
  let comparison = 'previous';

  const note = () => notes.noteById(noteId);
  /** The versions on file, or the note as it is if it has none yet. */
  const versions = () => {
    const list = notes.versionsOf(noteId);
    const current = note();
    if (list.length || !current) return list;
    return [{ number: 1, content: current.content, createdAt: current.updatedAt, restoredFrom: null }];
  };
  /** The editor's text for this note, if it's open in one. */
  const editorText = () => {
    const current = note();
    if (!current) return null;
    const draft = notes.draft(current.mode);
    return draft.noteId === noteId ? draft.text : null;
  };

  function showList() {
    sheet.setTitle(t('Version History'));
    sheet.setBack(null);
    const list = versions();
    const current = note();
    if (!current) {
      sheet.close();
      return;
    }

    const rows = [...list].reverse().map((version) => {
      const index = list.indexOf(version);
      const before = index > 0 ? list[index - 1].content : '';
      const change = changeCount(lineDiff(before, version.content));
      const isCurrent = index === list.length - 1 && version.content === current.content;
      return `
        <button class="cell is-action version-row" data-number="${version.number}">
          <span class="cell-label">
            <span class="cell-title">${t('Version %lld', version.number)}${isCurrent ? ` <span class="pill-tag">${t('Current')}</span>` : ''}</span>
            <span class="cell-sub">${esc(versionDate(version.createdAt))}${version.restoredFrom ? ` · ${t('Restored from Version %lld', version.restoredFrom)}` : ''}</span>
          </span>
          <span class="version-change">
            ${change.added ? `<span class="is-added">+${change.added}</span>` : ''}
            ${change.removed ? `<span class="is-removed">−${change.removed}</span>` : ''}
          </span>
          <span class="cell-accessory">${icon('chevronRight', 14)}</span>
        </button>`;
    });

    sheet.body.innerHTML = `
      <div class="sheet-page">
        <section class="group">
          <h3 class="group-title">${esc(current.title)}</h3>
          <div class="cells">${rows.join('')}</div>
          <p class="group-footer">${t('Every save is a new version. Restoring one adds it as the newest, so nothing is lost.')}</p>
        </section>
      </div>`;
    sheet.body.scrollTo(0, 0);

    sheet.body.querySelectorAll('.version-row').forEach((row) => {
      row.addEventListener('click', () => {
        trackClick('version_open', 'version_history');
        showVersion(Number(row.dataset.number));
      });
    });
  }

  function showVersion(number) {
    const list = versions();
    const index = list.findIndex((v) => v.number === number);
    const version = list[index];
    const current = note();
    if (!version || !current) return showList();

    const previous = index > 0 ? list[index - 1] : null;
    const draftText = editorText();
    const canCompareEditor = draftText !== null;
    if (comparison === 'editor' && !canCompareEditor) comparison = 'previous';

    const isNewest = index === list.length - 1 && version.content === current.content;
    const lines = comparison === 'editor'
      ? lineDiff(version.content, draftText)
      : lineDiff(previous ? previous.content : '', version.content);

    sheet.setTitle(t('Version %lld', number));
    sheet.setBack(t('Versions'), showList);
    sheet.body.innerHTML = `
      <div class="sheet-page">
        <section class="group">
          <div class="version-head">
            <span class="cell-sub">${esc(versionDate(version.createdAt))}${version.restoredFrom ? ` · ${t('Restored from Version %lld', version.restoredFrom)}` : ''}</span>
            <div class="segmented" role="group" aria-label="${t('Compare with')}">
              <button class="segment${comparison === 'previous' ? ' is-selected' : ''}" data-compare="previous">${previous ? t('Version %lld', previous.number) : t('Nothing Before')}</button>
              ${canCompareEditor ? `<button class="segment${comparison === 'editor' ? ' is-selected' : ''}" data-compare="editor">${t('Current Edit')}</button>` : ''}
            </div>
          </div>
          <h3 class="group-title">${t('Compare Changes')}</h3>
          <div class="cells diff">${diffHtml(lines)}</div>
          <p class="group-footer">${comparison === 'editor'
            ? t("What changes from Version %lld to what's in the editor now.", number)
            : previous ? t('What Version %1$lld changed from Version %2$lld.', number, previous.number) : t('Version %lld is the first.', number)}</p>
        </section>
        ${isNewest ? '' : `
        <section class="group">
          <div class="cells">
            <button class="cell is-action" data-role="restore"><span class="cell-title is-tinted">${t('Restore This Version')}</span></button>
          </div>
        </section>`}
      </div>`;
    sheet.body.scrollTo(0, 0);

    sheet.body.querySelectorAll('[data-compare]').forEach((button) => {
      button.addEventListener('click', () => {
        comparison = button.dataset.compare;
        trackClick(`version_compare_${comparison}`, 'version_history');
        showVersion(number);
      });
    });

    sheet.body.querySelector('[data-role="restore"]')?.addEventListener('click', async () => {
      trackClick('version_restore', 'version_history');
      const draft = notes.draft(current.mode);
      const hasUnsaved = draft.noteId === noteId && draft.text !== current.content;
      if (hasUnsaved) {
        const sure = await ui.confirmAction({
          title: t('Restore Version %lld?', number),
          message: t("The editor has changes that aren't saved. Restoring replaces them with this version."),
          confirmLabel: t('Restore Version %lld', number),
          destructive: true,
        });
        if (!sure) return;
      }
      if (await notes.restoreVersion(noteId, number)) {
        track('version_restored', { version: number });
        ui.showToast(t('Restored Version %lld', number));
        onRestored?.();
        showList();
      } else {
        await ui.showError(t("This version couldn't be restored. Try again."));
      }
    });
  }

  showList();
}

// =============================================================================
// HELP
// =============================================================================

/** `args` go in the detail where it says `%@`. */
const topic = (title, detail, ...args) => ({ id: title, title: t(title), detail: t(detail, ...args) });

/** Help, as the phone app has it, for what this app does. */
export function helpSections({ isMac }) {
  const mod = isMac ? '⌘' : 'Ctrl+';
  const global = isMac ? '⌃⌥' : 'Ctrl+Alt+';
  const movies = isMac ? t('Movies') : t('Videos');
  const privacy = isMac ? t('System Settings › Privacy & Security') : t('Windows Settings › Privacy & security');
  const aiTopics = isMac
    ? [
        topic(t('Voice Control'), 'Click Start Voice Control above Play in the teleprompter, or below your cards, each time they open. In the teleprompter, the script moves as you read it aloud, and the timer starts with your first words. In cards, each card turns once you have read it. Click Stop Voice Control to turn it off. Your voice never leaves this Mac.'),
        topic(t('Suggestions AI'), 'Click the sparkles button beside the timer at the bottom of the editor. Apple Intelligence reads your script and suggests fixes, cues, line breaks and emphasis. Each one is marked in the script and listed beside it: click ✓ to accept it or ✕ to reject it, or Accept All. Editing the script puts them away.'),
        topic(t('Help AI'), 'At the top of Help, ask a question in your own words. Apple Intelligence answers from this help, on this Mac.'),
        topic(t('What AI Features Need'), "Voice Control works on macOS 13 and later. If your script's language isn't on this Mac yet, macOS 26 or later downloads it the first time. Suggestions AI and Help AI need a Mac with Apple Intelligence turned on in System Settings, on macOS 26 or later. Nothing you write or say leaves your Mac."),
      ]
    : [
        topic(t('Voice Control'), 'Click Start Voice Control above Play in the teleprompter, or below your cards, each time they open. In the teleprompter, the script moves as you read it aloud, and the timer starts with your first words. In cards, each card turns once you have read it. Click Stop Voice Control to turn it off.'),
        topic(t('What Voice Control Needs'), 'Voice Control uses Windows speech recognition, in the language set for speech in Windows Settings. Turn on Online speech recognition in Windows Settings › Privacy & security › Speech, and allow the microphone.'),
        topic(t('Suggestions AI and Help AI'), 'Suggestions AI and Help AI use Apple Intelligence, so they are in CueCard for Mac and iPhone.'),
      ];
  return [
    {
      id: 'writing',
      title: t('Writing'),
      summary: t('Modes, cues, formatting, anchors and cards'),
      icon: 'compose',
      topics: [
        topic(t('Pick a Mode'), 'At the top of your library, choose Teleprompter or Cards, then click + to start one. Teleprompter scrolls your whole script. Cards shows it one card at a time.'),
        topic(t('Add Cues'), 'Cues are reminders like [pause], shown in color and not read out. Type [ or click the cue button at the bottom left of the editor.'),
        topic(t('Bold and Italic'), 'Select words and click B or I at the bottom left, or press %@ or %@. Or type *bold* or _italic_.', `${mod}B`, `${mod}I`),
        topic(t('Add Anchors'), 'Anchors mark spots in your script, like [anchor]. Type one or click the anchor button at the bottom left. In the teleprompter, the buttons at the far left and right jump to the anchor before or after.'),
        topic(t('Add Images'), 'Click the photo button at the bottom left of the editor, or paste or drag a picture in. It goes in as [image …] on a line of its own, with the picture beside it, and shows in full in the teleprompter and on cards.'),
        topic(t('Add Cards'), 'Each box in the editor is one card. Click Create New Card at the end to add one after the last. Backspace in an empty card removes it.'),
        topic(t('Split a Card'), "Click the + Card button at the bottom left, or press %@, and what's after the cursor becomes a new card. Typing or pasting [separator] splits a card there too.", `${mod}Return`),
        topic(t('Start a New Card as You Type'), 'Set Start a New Card under Editor in Settings to After New Line or After Blank Line, and pressing Return, or Return twice, starts the next card. Pasted text splits the same way. Cards you already have stay as they are.'),
        topic(t('Reorder Cards'), 'Drag the handle at the top right of a card up or down to move it, or click the handle and press ↑ or ↓. To put it back, open ••• and choose Undo Move.'),
        topic(t('Remove Several Cards'), 'In cards mode, press and hold a card to select it, or open ••• at the top and choose Select Cards. Click the others to remove, or Select All, then click the trash button at the top. In the card you are writing in, a press is for its text.'),
        topic(t('Keep Cards Short'), 'Each card shows how many characters it has. Past 280 the count turns red, as the card is getting long to read at a glance.'),
        ...(isMac ? [topic(t('Get Suggestions'), 'Click the sparkles button beside the timer for Suggestions AI: fixes, cues, line breaks and emphasis for your script, each accepted or rejected.')] : []),
      ],
    },
    {
      id: 'notes',
      title: t('Library & Saving'),
      summary: t('Collections, saving, import, versions and sharing'),
      icon: 'library',
      topics: [
        topic(t('Open a Script'), 'Your library is in the sidebar, with every script and deck you saved. Click one to write in it. Switch between Teleprompter and Cards at the top.'),
        topic(t('Try the Samples'), 'A new library starts with a script and a deck to try: Try the Teleprompter and Try Cue Cards. Read them, change them or delete them like any other.'),
        topic(t('Save Your Work'), "When there are changes to save, the title bar says Unsaved and Save appears at the top. Click it, or press %@. To take back what you just typed, click Undo at the bottom, or press %@. To keep your changes as a separate script, open ••• and choose Duplicate. A new script you haven't saved shows in the library as a draft.", `${mod}S`, `${mod}Z`),
        topic(t('Rename, Duplicate or Delete'), 'In your library, right-click a script, or hover it and click •••. If you delete one by mistake, click Undo right away. In the editor, click the title to rename it, or choose Duplicate under ••• to work on a copy.'),
        topic(t('Organize in Collections'), 'In your library, click + after your collections. Click a collection to show only its scripts, or All to show every one. To add a script to one, right-click it and choose Add to Collection. A script you start or import goes in the collection you are in. Right-click a collection to rename or delete it. Choose Sort By in the library\'s ••• menu to change the order.'),
        topic(t('Search Your Library'), "Type in the search field at the top of the library, or press %@. It looks through every title and script in the mode you are in. The words can be in any order, and punctuation doesn't matter. The best match comes first.", `${mod}F`),
        topic(t('Import a File'), "In your library, click + and choose Import File to add a text file, rich text, a PDF or a Word document as a script. Only the words are taken from a PDF or a Word document, so a scan can't be imported. A TextPack brings its images along. A file with [separator]s in it comes in as a deck."),
        topic(t('Go Back to an Older Version'), 'Every save is a new version. Click the version number in the title bar to compare changes and restore one. It is also under ••• at the top, in Version History.'),
        topic(t('Share a Script'), isMac
          ? 'Right-click a script and choose Share to send it to another app. It goes as text, cues included. A script with images goes as a TextPack, with its images. You can also choose Export to File or Copy Text.'
          : 'Right-click a script and choose Share to send it to another app. It goes as text, cues included. A script with images is saved as a TextPack file for you to send. You can also choose Export to File or Copy Text.'),
        topic(t('Keep Scripts in a Folder'), "Click the gear in your library, then Storage Folder. Each saved script is kept there as a text file, with its images and the collections it's in. Edit a file in another app and the change comes back into CueCard."),
        topic(t('Use With the Phone App'), "Pick a folder in iCloud Drive here, and the same folder in the phone app: on iPhone, open its library's Settings and tap Storage Folder. Scripts saved on either one show up on the other, with their collections and images."),
        topic(t('Stop Using the Folder'), "In your library's Settings, click Storage Folder and choose Stop Using Folder. Your scripts stay in CueCard. Their files stay in the folder too, but CueCard doesn't update them any more. Choose the same folder again to carry on with it."),
        topic(t('Your Privacy'), "There's no account, and CueCard doesn't upload your scripts. They're kept on this computer, and in the storage folder if you choose one."),
      ],
    },
    {
      id: 'settings',
      title: t('Settings & Timer'),
      summary: t('Themes, text size, tips and the timer'),
      icon: 'gear',
      topics: [
        topic(t('Change Text Size'), "Each screen has its own Text Size. Open Settings with the gear in your library to change the editor's, or with the gear in the teleprompter or cards to change the size you read at. Click Show Advanced to type in any size."),
        topic(t('Find a Setting'), "Settings shows what's for the screen you open it from: your library, the teleprompter, cards, the camera or the audio recorder. Click Show All Settings to see the rest."),
        topic(t('Change the Language'), "In your library's Settings, choose a Language under Appearance. System follows your computer. If something reads wrong, click Report a Translation Mistake."),
        topic(t('Pick a Theme'), 'Click Theme in Settings. Choose one of the six themes, and Light, Dark or System for when it is light or dark. A theme sets the font and the colors of the page, the cards, cues and the timer.'),
        topic(t('Make Your Own Theme'), "In Theme, click New Theme. It starts as a copy of the one you're using: name it, pick a font, and set its colors for Light and for Dark. CueCard warns of a color that's hard to read. Click Edit beside a theme of yours to change it, or the trash button to delete it."),
        topic(t('See Tips Again'), 'Each screen shows tips about its buttons the first time you open it. To see them again, open Settings from that screen and click Tips at the top.'),
        topic(t('Set a Timer'), 'Click the timer beside Play at the bottom of the editor to set how long you have and when it warns you. Its colors come from your theme. Teleprompter and Cards each keep their own.'),
        topic(t('Count Down Before Scrolling'), "In the teleprompter's timer, set a Countdown to get a few seconds before the script starts scrolling. Click Start Now to skip the rest of it."),
        topic(t('Hide the Timer'), 'Turn off Show Timer under Editor in Settings to hide the timer while you read, and its button in the editor. Teleprompter and Cards each have their own. Play still shows the countdown.'),
      ],
    },
    {
      id: 'teleprompter',
      title: t('Teleprompter'),
      summary: t('Scrolling, anchors, mirroring and the reading line'),
      icon: 'teleprompter',
      topics: [
        topic(t('Play and Pause'), 'Click Play or press Space. The buttons fade while the script scrolls so they stay out of the way. Move the pointer to show them again. Stop Voice Control stays up. Press R to start over.'),
        topic(t('Scroll by Hand'), 'Scroll the script to go back or skip ahead, or press ↑ and ↓ to move a line. It keeps scrolling from where you leave it.'),
        topic(t('Change Speed'), 'In the teleprompter, click the gear. Scroll Speed sets how many lines pass each minute.'),
        topic(t('Jump Between Anchors'), 'Press ← and →, or click the buttons at the far left and right, to jump to the anchor before or after. The top and the end of the script count as anchors too.'),
        topic(t('Keep Your Place'), 'The pointer at the side of the script marks the line to read. Drag it up or down to read where it suits your eyes, and the script lines up with it. Turn off Reading Guide Line in Settings to hide it.'),
        topic(t('Align the Text'), "In the teleprompter's Settings, set Text Alignment to Left, Center or Right. Images stay centered."),
        topic(t('Fade the Text'), "Text Visibility in the teleprompter's Settings sets how strongly your script shows, down to 10%. The background, the camera and the reading guide stay as they are."),
        topic(t('Set the Margins'), 'In the teleprompter, click the gear and then Margins. Drag the handles on the outline: the top and bottom keep the reading line between them, and the sides move together, so the script stays centered. Click Done when it suits you.'),
        topic(t('Follow Your Voice'), 'Click Start Voice Control above Play. The script moves as you read it aloud, keeping the line you are on at the reading line, and the timer starts with your first words. Click Pause or press Space to stop listening for a moment, and again to carry on. Scroll by hand and it carries on from there. Click Stop Voice Control to turn it off.'),
        topic(t('Mirror'), "In the teleprompter's Settings, turn on Flip Horizontally or Flip Vertically under Mirroring to flip the text for a teleprompter's glass. Both are off by default."),
        topic(t('Know When Time Is Running Out'), "The timer changes color when you are near the end and again once you are over time. The colors are your theme's."),
      ],
    },
    {
      id: 'cards',
      title: t('Cards'),
      summary: t('Turning cards, margins and the timer'),
      icon: 'cards',
      topics: [
        topic(t('Turn Cards'), 'Drag a card left for the next one and right to go back, press → and ←, or swipe sideways with two fingers on the trackpad. The dots below the cards show which card you are on; click one to turn to its card. After the last card, click Start Over to read the deck again.'),
        topic(t('Set the Margins'), 'With a deck open, click the gear and then Margins. Drag the handles on the outline to make the card bigger or smaller, then click Done.'),
        topic(t('Count Up Without a Timer'), 'The time at the top counts down your cards timer. With no timer set, it counts up from when you opened the deck.'),
        topic(t('Turn Cards With Your Voice'), 'Click Start Voice Control below your cards, each time a deck opens, and read them aloud. Each card turns once you have said its last words, or after a pause on the last word or two. Turn a card any time, and Voice Control listens from the card you are on. Click Stop Voice Control to turn it off.'),
      ],
    },
    {
      id: 'camera',
      title: t('Camera & Recording'),
      summary: t('Recording video or audio while you read'),
      icon: 'camera',
      topics: [
        topic(t('Record a Video'), 'Click ••• at the top of the teleprompter or cards and choose Record Video. Your camera shows behind the script; click the red button at the bottom to record and again to stop. Pause and carry on in the same take. When you stop, click Watch to play the video back. The buttons at the top step aside while the camera records.'),
        topic(t('Record Audio Only'), 'Click ••• at the top of the teleprompter or cards and choose Record Audio, then click the red button at the bottom. The time shows above the buttons, and how loud you are beside Stop.'),
        topic(t('Record as You Play'), 'With Sync with Teleprompter on, Play starts the take in the teleprompter and Pause pauses it, and the record button plays the script. Click the gear beside the red button to turn it off.'),
        topic(t('Choose a Camera or Microphone'), 'Click the gear beside the red button. For video, pick the camera, the microphone, the resolution and the frame rate. For audio, pick the microphone and the quality: Standard, High or Lossless. Changes are used right away, or from the next take while you are recording.'),
        topic(t('See Through the Camera'), "Camera Visibility in the camera's settings sets how strongly the picture shows behind the script."),
        topic(t('Allow the Camera'), "If the camera or microphone won't start, allow CueCard in %@.", privacy),
      ],
    },
    {
      id: 'takes',
      title: t('Takes'),
      summary: t('Playing, tagging and finding your recordings'),
      icon: 'takes',
      topics: [
        topic(t('Find Your Takes'), "Click the takes button beside the red button for the script's takes, or All Takes for every one. In your library, a script shows how many takes it has: click the number to see them. They're saved as files in %@.", `${movies} › CueCard`),
        topic(t('Play a Take'), 'Click a take to play it, then give it a heart, tags or a note.'),
        topic(t('Share a Take'), 'Open a take and click Share to send it to another app.'),
        topic(t('Show a Take in Its Folder'), isMac ? 'Open a take and click Show in Finder.' : 'Open a take and click Show in File Explorer.'),
        topic(t('Delete a Take'), 'Open a take and click Delete Take. The file is deleted from your computer.'),
      ],
    },
    {
      id: 'ai',
      title: t('AI Features'),
      summary: isMac ? t('Voice Control, Suggestions AI and Help AI') : t('Voice Control'),
      icon: 'sparkles',
      topics: aiTopics,
    },
    {
      id: 'slides',
      title: t('Google Slides'),
      summary: t('The notes of the slide you are on'),
      icon: 'slides',
      topics: [
        topic(t('Read Your Speaker Notes'), 'Install the CueCard browser extension, choose Slides beside Teleprompter and Cards at the top of your library, and connect Google Slides. As you present, the notes for the slide you are on show up here, and the teleprompter moves on with each slide.'),
        topic(t('Refresh the Notes'), 'Edited the notes while presenting? Click the refresh button above them to read them again.'),
        topic(t('Use Another Presentation App'), 'Keynote, PowerPoint, Deckset and other apps can send their notes to CueCard through the notes API. Copy the token under Other Presentation Apps in Settings, and see the Notes API Guide there for how.'),
      ],
    },
    {
      id: 'window',
      title: t('The Window'),
      summary: t('Staying invisible, opacity and shortcuts'),
      icon: 'eyeOff',
      topics: [
        topic(t('Stay Out of Screen Shares'), 'While Invisible is on in the title bar, CueCard is left out of screen sharing, screenshots and recordings. Everyone else sees what is behind it.'),
        topic(t('See Through the Window'), 'Set Opacity in Settings, or press %@ and %@ from any app. At 5%% the background is all but gone and the words stand out.', `${global}-`, `${global}=`),
        topic(t('See Every Shortcut'), 'Click the keyboard button at the top of the window for every keyboard shortcut, including the ones that work from any app.'),
        topic(t('Control It From Any App'), 'Press %@ to show or hide CueCard, %@ to play or pause, %@ to restart and %@ to move the window, while you are in another app.', `${global}C`, `${global}Space`, `${global}0`, `${global}↑ ↓ ← →`),
      ],
    },
  ];
}

/** The topics with any of the words searched for, best match first. */
function searchHelp(sections, query) {
  const words = [...new Set(query.toLowerCase().split(/\s+/).filter(Boolean))];
  const fold = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
  const results = [];
  let order = 0;
  for (const section of sections) {
    for (const item of section.topics) {
      const haystack = fold(`${item.title} ${item.detail}`);
      const count = words.filter((w) => haystack.includes(fold(w))).length;
      if (count) results.push({ section, topic: item, count, order });
      order += 1;
    }
  }
  return results.sort((a, b) => b.count - a.count || a.order - b.order);
}

// =============================================================================
// HELP AI
// =============================================================================

/** Room kept in the model's context for the answer, past the help and the question. */
const ANSWER_ROOM = 600;

const notFound = () =>
  t("I couldn't find that in Help. To ask for it, click Ask for a Feature in Help, or Report a Problem if something isn't working.");

const helpText = (sections) =>
  sections.map((s) => `# ${s.title}\n${s.topics.map((item) => `## ${item.title}\n${item.detail}`).join('\n')}`).join('\n\n');

function helpInstructions(sections, isMac) {
  return `You answer questions about CueCard, a ${isMac ? 'Mac' : 'Windows'} app for reading a script from a teleprompter \
or from cards while speaking, presenting or recording. Answer from CueCard's help, below, even when the \
question words things differently than the help does. Never name a button, setting or feature that isn't in \
the help. Answer in one to three sentences of plain text, without Markdown, naming the buttons and settings to \
click and where they are. If the question is too vague to answer, ask in one sentence what the user is trying to \
do. If the help doesn't answer the question, or it isn't about CueCard, reply only with: "${notFound()}" \
Always answer in the language of the question.

CueCard's help:
${helpText(sections)}`;
}

/** A guess at the tokens text takes: at least three characters each. */
const tokens = (text) => Math.ceil(text.length / 3) + 1;

/**
 * The help to answer from: all of it where it fits in the model's context
 * with the question and room for an answer, else the sections most like
 * the question, as many as fit.
 */
function helpFor(question, sections, isMac, limit = aiContextSize()) {
  const fits = (list) => tokens(helpInstructions(list, isMac)) + tokens(question) + ANSWER_ROOM <= limit;
  if (fits(sections)) return sections;
  const ranked = sections
    .map((section, order) => ({ section, order, score: searchHelp([section], question).reduce((n, r) => n + r.count, 0) }))
    .sort((a, b) => b.score - a.score || a.order - b.order)
    .map((r) => r.section);
  const chosen = [];
  for (const section of ranked) {
    if (fits([...chosen, section])) chosen.push(section);
  }
  return chosen.length ? chosen : ranked.slice(0, 1);
}

/** What Help AI was asked while Help was open, for asking how it went. */
function helpMetrics() {
  return { questions: 0, answered: 0, failed: 0 };
}

export function openHelpSheet({ isMac, page = 'home', onWhatsNew = null, onSupport, onFeature, onHelpAIFinished } = {}) {
  track('screen_view', { screen_name: 'help', page });
  const sections = helpSections({ isMac });
  const metrics = helpMetrics();
  /** The last question and its answer. Only for a report the user sends, never
   *  for analytics. */
  const last = { lastQuestion: '', lastAnswer: '' };
  /** Questions and answers, in order: `{ question, answer, answering, failed }`. */
  const chat = [];
  let asking = null;
  const sheet = ui.presentSheet({
    title: t('Help'),
    onClose: () => {
      asking?.cancel();
      if (metrics.questions > 0) {
        track('help_ai_session', { ...metrics });
        onHelpAIFinished?.({ ...metrics, ...last });
      }
    },
  });
  let query = '';

  const helpAIShown = () => aiAvailability().status !== 'unsupported';

  function chatHtml() {
    if (!helpAIShown()) return '';
    const availability = aiAvailability();
    const ready = aiReady();
    return `
      <section class="group help-ai">
        <div class="cells">
          <form class="cell help-ai-ask" data-role="ask">
            <span class="ai-icon">${icon('sparkles', 15)}</span>
            <input type="text" data-role="question" placeholder="${ready ? t('Ask Help AI a question') : t("Help AI isn't ready")}" ${ready ? '' : 'disabled'} spellcheck="true" autocomplete="off">
            <button class="icon-btn is-small" type="submit" aria-label="${t('Ask')}" title="${t('Ask')}" ${ready ? '' : 'disabled'}>${icon('send', 14)}</button>
          </form>
          ${!ready && availability.reason ? `<p class="cell help-ai-note">${esc(t(availability.reason))}</p>` : ''}
          ${chat.map((exchange, index) => `
            <div class="cell help-ai-exchange" data-exchange="${index}">
              <p class="help-ai-question">${esc(exchange.question)}</p>
              <p class="help-ai-answer${exchange.failed ? ' is-failed' : ''}">${exchange.answer ? esc(exchange.answer) : `<span class="help-ai-thinking">${t('Thinking…')}</span>`}</p>
            </div>`).join('')}
        </div>
      </section>`;
  }

  function wireChat(content) {
    const form = content.querySelector('[data-role="ask"]');
    if (!form) return;
    form.addEventListener('submit', (event) => {
      event.preventDefault();
      const input = form.querySelector('[data-role="question"]');
      const question = input.value.trim();
      if (!question || asking) return;
      input.value = '';
      void ask(question);
    });
  }

  function renderChat() {
    const host = sheet.body.querySelector('[data-role="chat"]');
    if (!host) return;
    const focused = document.activeElement?.dataset?.role === 'question';
    host.innerHTML = chatHtml();
    wireChat(host);
    if (focused) host.querySelector('[data-role="question"]')?.focus();
  }

  async function ask(question) {
    trackClick('help_ai_ask', 'help');
    metrics.questions += 1;
    const exchange = { question, answer: '', failed: false };
    Object.assign(last, { lastQuestion: question, lastAnswer: '' });
    chat.push(exchange);
    renderChat();

    // A help too big for the model is cut down a section at a time.
    let chosen = helpFor(question, sections, isMac);
    for (let attempt = 0; attempt < 4; attempt += 1) {
      asking = askModel(helpInstructions(chosen, isMac), question, {
        onText: (text) => {
          exchange.answer = text;
          renderChat();
        },
      });
      try {
        const result = await asking.promise;
        if (result.tooLong && chosen.length > 1) {
          chosen = chosen.slice(0, -1);
          continue;
        }
        if (result.tooLong) throw new Error(t('That question is too long to answer. Try asking it in fewer words.'));
        exchange.answer = result.text || notFound();
        metrics.answered += 1;
        break;
      } catch (error) {
        exchange.answer = String(error?.message || t('No answer could be found right now. Try again in a little while.'));
        exchange.failed = true;
        metrics.failed += 1;
        recordProblem('Help AI', error);
        break;
      }
    }
    asking = null;
    last.lastAnswer = exchange.answer;
    renderChat();
  }

  function topicRow(item, sectionTitle = '') {
    return `
      <details class="help-topic" data-topic="${esc(item.id)}">
        <summary class="cell is-action">
          <span class="cell-label">
            <span class="cell-title">${esc(item.title)}</span>
            ${sectionTitle ? `<span class="cell-sub">${esc(sectionTitle)}</span>` : ''}
          </span>
          <span class="cell-accessory">${icon('chevronDown', 14)}</span>
        </summary>
        <p class="help-detail">${esc(item.detail)}</p>
      </details>`;
  }

  function showFront() {
    sheet.setTitle(t('Help'));
    sheet.setBack(null);
    sheet.body.innerHTML = `
      <div class="sheet-page">
        <label class="search-field is-sheet">
          ${icon('search', 14)}
          <input type="search" placeholder="${t('Search Help')}" value="${ui.escapeAttribute(query)}" spellcheck="false">
        </label>
        <div data-role="chat"></div>
        <div class="sheet-page" data-role="content"></div>
      </div>`;
    renderChat();
    const input = sheet.body.querySelector('input[type="search"]');
    input.addEventListener('input', () => {
      query = input.value;
      renderContent();
    });
    renderContent();
    requestAnimationFrame(() => input.focus());
  }

  function renderContent() {
    const content = sheet.body.querySelector('[data-role="content"]');
    const trimmed = query.trim();
    if (trimmed) {
      const results = searchHelp(sections, trimmed);
      content.innerHTML = results.length
        ? `<section class="group"><div class="cells">${results.map((r) => topicRow(r.topic, r.section.title)).join('')}</div></section>`
        : `<div class="help-empty"><h3 class="empty-title">${t('No Results')}</h3><p class="empty-text">${t('Nothing in Help matches “%@”.', esc(trimmed))}</p></div>`;
      if (results.length === 1) content.querySelector('details').open = true;
      return;
    }

    content.innerHTML = `
      <section class="group">
        <div class="cells">
          ${sections.map((section) => `
            <button class="cell is-action help-section" data-section="${section.id}">
              <span class="help-section-icon">${icon(section.icon, 16)}</span>
              <span class="cell-label">
                <span class="cell-title">${esc(section.title)}</span>
                <span class="cell-sub">${esc(section.summary)}</span>
              </span>
              <span class="cell-accessory">${icon('chevronRight', 14)}</span>
            </button>`).join('')}
        </div>
      </section>
      <section class="group">
        <div class="cells">
          <button class="cell is-action" data-role="support"><span class="cell-title">${t('Report a Problem')}</span><span class="cell-accessory">${icon('arrowUpRight', 13)}</span></button>
          <button class="cell is-action" data-role="feature"><span class="cell-title">${t('Ask for a Feature')}</span><span class="cell-accessory">${icon('arrowUpRight', 13)}</span></button>
          ${onWhatsNew ? `<button class="cell is-action" data-role="whats-new"><span class="cell-title">${t("What's New")}</span><span class="cell-accessory">${icon('chevronRight', 14)}</span></button>` : ''}
        </div>
      </section>`;

    content.querySelectorAll('.help-section').forEach((button) => {
      button.addEventListener('click', () => {
        trackClick(`help_section_${button.dataset.section}`, 'help');
        showSection(sections.find((s) => s.id === button.dataset.section));
      });
    });
    content.querySelector('[data-role="support"]')?.addEventListener('click', () => {
      trackClick('help_report_issue', 'help');
      onSupport?.();
    });
    content.querySelector('[data-role="feature"]')?.addEventListener('click', () => {
      trackClick('help_request_feature', 'help');
      onFeature?.();
    });
    content.querySelector('[data-role="whats-new"]')?.addEventListener('click', () => onWhatsNew?.());
  }

  function showSection(section) {
    sheet.setTitle(section.title);
    sheet.setBack(t('Help'), showFront);
    sheet.body.innerHTML = `
      <div class="sheet-page">
        <section class="group">
          <div class="cells">${section.topics.map((item) => topicRow(item)).join('')}</div>
        </section>
      </div>`;
    sheet.body.scrollTo(0, 0);
  }

  sheet.body.addEventListener('toggle', (event) => {
    if (event.target.open) trackClick('help_topic', 'help', { topic: event.target.dataset.topic });
  }, true);

  showFront();
}
