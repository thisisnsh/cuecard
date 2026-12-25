/**
 * CueCard for desktop.
 *
 * The phone app opens on a library, writes scripts and decks in two modes, and
 * presents them as a scrolling teleprompter or one card at a time. This has
 * the same, with the room a window gives used for what a phone has nowhere to
 * put: the library in a sidebar next to the script being written, and a live
 * Google Slides deck as a third choice beside Teleprompter and Cards.
 */

import { LANGUAGES, chooseLanguage, chosenLanguage, language, t, translateDocument } from './i18n.js';
import { icon, hydrateIcons } from './icons.js';
import * as T from './tauri.js';
import {
  EDITOR_SIZE_PRESETS,
  EDITOR_SIZE_RANGE,
  LPM_RANGE,
  OPACITY_RANGE,
  VIEWER_SIZE_PRESETS,
  VIEWER_SIZE_RANGE,
  AUDIO_QUALITIES,
  VIDEO_CODECS,
  VIDEO_FRAME_RATES,
  VIDEO_RESOLUTIONS,
  CARD_SPLITS,
  CARD_SPLIT_NAMES,
  canResetSettings,
  currentTheme,
  showsTimer,
  clamp,
  hadStoredTimer,
  loadSettings,
  onSettingsChange,
  resetSettings,
  setSetting,
  settings,
  timerDuration,
  watchSystemTheme,
} from './settings.js';
import * as notes from './notes.js';
import { createEditor } from './editor.js';
import { createCardEditor } from './card-editor.js';
import { createPrompter } from './prompter.js';
import { createCardsViewer } from './cards.js';
import { createLibrary } from './library.js';
import { documentKind, readDocument } from './documents.js';
import { decodeText, packFiles, packageKind, readPackage, writeTextPack } from './textpack.js';
import { openHelpSheet, openTimerSheet, openVersionsSheet } from './sheets.js';
import { openThemeSheet } from './theme-sheet.js';
import { createTips } from './tips.js';
import * as ui from './ui.js';
import * as notices from './notifications.js';
import { addImage, imageBytes, removeUnusedImages, retryMissing, setImageFallback } from './images.js';
import * as folder from './folder.js';
import * as native from './native.js';
import { createSuggestionsReview } from './suggestions.js';
import { askForAIFeedback } from './ai-feedback.js';
import { emailSupport, recordProblem } from './support.js';
import { draftTakesId, openTakesSheet, takesLabel } from './takes.js';
import { CODEC_NAMES, QUALITY_DETAILS, QUALITY_NAMES, RESOLUTION_NAMES, liveCamera, mediaDevices, offeredCodecs } from './recording.js';
import { readerClosed } from './review.js';
import { shareFile, shareText } from './share.js';
import { welcomeNewInstall } from './welcome.js';
import { hasWhatsNew, loadWhatsNew, showWhatsNew, showWhatsNewIfUnseen } from './whats-new.js';
import {
  cards as cardsOf,
  formatDuration,
  imageNames,
  limitedTitle,
  normalizingTags,
  plainText,
  suggestedFileName,
  titleForFileName,
} from './parser.js';

const $ = (id) => document.getElementById(id);

const LINKS = {
  site: 'https://cuecard.dev',
  extension: 'https://cuecard.dev/#download',
  apiGuide: 'https://github.com/ThisIsNSH/CueCard/blob/main/cuecard-desktop/API.md',
  source: 'https://github.com/ThisIsNSH/CueCard',
  // The Mac app is on the App Store with the iPhone's, as one app.
  appStore: 'https://apps.apple.com/app/id6757321325',
  review: 'macappstore://apps.apple.com/app/id6757321325?action=write-review',
};

const PLACEHOLDERS = {
  teleprompter:
    t('Write your script here…\n\nType [ to add a cue — a note to yourself like “[smile and pause]” that you read but never say out loud. Write *bold* or _italic_ for emphasis.'),
  cards: t('Your first thought, short enough to read at a glance.\n\nPut reminders in brackets, like [pause].'),
};

const app = {
  /** Which script the detail pane is showing: your own, or the live deck. */
  source: 'script',
  slides: { connected: false, slide: null, notes: '' },
  update: null,
  sidebarOpen: true,
  overlay: false,
  overlaySidebar: false,
  /** "Saved", for a moment after saving. */
  justSaved: false,
  /** The storage folder: whether there is one, its name, where, and whether it
   *  could be reached on the last look. */
  folder: { chosen: false, name: null, icloud: false, reachable: true, tooLarge: [] },
  /** How many takes each script has. */
  takeCounts: {},
  /** The script just deleted has takes, which stay. */
  deletedHasTakes: false,
};

let editor;
let cardEditor;
let prompter;
let cardsViewer;
let library;
let suggestions;
let tips;

/** Cards moved in the deck being written, last at the end, each with the
 *  deck's script before and after, for Undo Move. */
let cardMoves = [];

/** The screen Settings was opened from, whose tips Tips replays and whose
 *  margins Margins sets. */
let settingsOrigin = 'home';

const mode = () => notes.state.mode;

// =============================================================================
// START-UP
// =============================================================================

async function boot() {
  document.documentElement.classList.add(`platform-${T.platformInfo().platform}`);
  translateDocument();
  hydrateIcons();

  await T.initStore();
  await T.initAnalytics();

  await loadSettings();
  await native.loadCapabilities();
  watchSystemTheme();
  await notes.loadNotes({ seedTimer: seedTimerFromTimeTags });
  await folder.loadFolder();
  // Whether it can be reached is found out on the first sync.
  app.folder.chosen = folder.isChosen();
  app.folder.name = folder.folderName();
  setImageFallback((name) => folder.folderImage(name));
  installFolderHooks();

  editor = createEditor($('editor'), {
    onChange: (text) => {
      notes.setDraft(text, { mode: 'teleprompter' });
      suggestions?.scriptChanged(text);
    },
    onImages: insertImages,
    onMarkClick: (id) => suggestions?.focus(id),
  });
  editor.setPlaceholder(PLACEHOLDERS.teleprompter);

  cardEditor = createCardEditor($('card-editor'), {
    onChange: (script) => {
      notes.setDraft(script, { mode: 'cards' });
      suggestions?.scriptChanged(script);
    },
    onImages: insertImages,
    onMarkClick: (id) => suggestions?.focus(id),
    split: () => settings.cardsSplit,
    onSelectionChange: renderCardSelection,
    // Something to pick, and nothing else going on.
    canSelect: () => notes.hasScript() && !suggestions?.isActive(),
    onLongPress: () => T.trackClick('select_cards_long_press', 'home'),
    canReorder: () => !suggestions?.isActive(),
    onMoveStart: () => T.trackClick('move_card', 'home'),
    onMove: (before, after) => {
      cardMoves.push({ before, after });
      renderControls();
    },
  });
  cardEditor.setPlaceholder(PLACEHOLDERS.cards);

  syncEditors();

  suggestions = createSuggestionsReview({
    host: document.querySelector('.detail-body'),
    getMode: mode,
    getScript: () => (mode() === 'cards' ? cardEditor.getText() : editor.getText()),
    applyEdit: (start, end, replacement, script) => {
      if (mode() === 'cards') {
        cardEditor.setText(script);
        notes.setDraft(script, { mode: 'cards' });
      } else {
        editor.replaceRange(start, end, replacement);
      }
    },
    setMarks: (marks) => {
      editor.setMarks(mode() === 'teleprompter' ? marks : []);
      cardEditor.setMarks(mode() === 'cards' ? marks : []);
    },
    onFocus: (start, end) => (mode() === 'cards' ? cardEditor : editor).select(start, end),
    onFinished: (metrics) => askForAIFeedback({ kind: 'suggestions', metrics }),
    onChange: () => {
      cardEditor.renderReorder();
      renderControls();
    },
  });

  prompter = createPrompter($('screen-prompter'), {
    onClose: () => {
      void readerClosed();
      onViewerClosed();
    },
    onShortcuts: openShortcuts,
    onSettings: openSettingsAt,
    scriptId: () => openTakesId('teleprompter'),
    onVoiceSession: (metrics) => askForAIFeedback({ kind: 'voice', metrics }),
    onRulerChange: (open) => onRulerChange('teleprompter', open),
  });
  cardsViewer = createCardsViewer($('screen-cards'), {
    onClose: onViewerClosed,
    onShortcuts: openShortcuts,
    onSettings: openSettingsAt,
    scriptId: () => openTakesId('cards'),
    onVoiceSession: (metrics) => askForAIFeedback({ kind: 'voice', metrics }),
    onRulerChange: (open) => onRulerChange('cards', open),
  });

  tips = createTips($('app'), {
    isCovered: () => Boolean(document.querySelector('.sheet-layer, .alert-layer, .menu-layer, .welcome, .whats-new-layer'))
      || prompter.isRulerOpen() || cardsViewer.isRulerOpen(),
  });

  library = createLibrary(
    {
      modeSwitch: $('mode-switch'),
      search: $('library-search'),
      sectionTitle: $('library-title'),
      chips: $('library-chips'),
      list: $('library-list'),
      empty: $('library-empty'),
      footer: $('library-footer'),
      more: $('btn-library-menu'),
      add: $('btn-new-script'),
      warning: $('library-warning'),
      undo: $('library-undo'),
    },
    libraryHandlers()
  );
  await library.load();

  wireHome();
  wireSettingsSheet();
  wireKeyboard();

  app.sidebarOpen = (await T.getStored('ui_sidebar_open')) ?? true;
  updateLayout();
  window.addEventListener('resize', updateLayout);

  onSettingsChange(onSettingChanged);
  notes.onNotesChange(scheduleRender);
  notices.onNotificationsChange(renderNotices);
  await notices.loadNotifications();

  const isNewInstall = await T.trackFirstLaunch();
  T.track('app_open');
  T.track('start_session');
  T.trackScreen('home');

  renderAll();
  editor.reset();
  void greet(isNewInstall);

  void refreshTakeCounts();
  await initSlides();
  listenToBackend();
  void startUpdateChecks();

  // The storage folder: now, every little while, and whenever the window is
  // come back to, as the phone may have changed it meanwhile.
  void runFolderSync();
  setInterval(() => void runFolderSync(), 15 * 1000);
  window.addEventListener('focus', () => void runFolderSync());
  // Apple Intelligence may have been turned on, or finished getting ready.
  window.addEventListener('focus', () => {
    void native.refreshAIAvailability().then(renderControls);
  });
  document.addEventListener('visibilitychange', () => document.hidden || void runFolderSync());

  // Pictures no script places any more go, once everything's had a chance to load.
  setTimeout(() => void removeUnusedImages(placedImages()), 30 * 1000);

  // Anything the worker wants people to see. It throttles itself, so asking on
  // every launch and every few minutes costs nothing.
  void notices.refreshNotifications();
  setInterval(() => notices.refreshNotifications(), 5 * 60 * 1000);
}

/** A new install's welcome, or what's new after an update, then the tips. */
async function greet(isNewInstall) {
  const showTips = () => tips.visit(currentScreen(), currentTips());
  await loadWhatsNew();
  await welcomeNewInstall(isNewInstall);
  if (!(await showWhatsNewIfUnseen({ isNewInstall, onClose: showTips }))) showTips();
}

/** Scripts that carried `[time]` tags set the timer, once, on the way past. */
function seedTimerFromTimeTags(seconds) {
  if (hadStoredTimer) return;
  void setSetting('timerMinutes', Math.min(Math.floor(seconds / 60), 59), { track: false, force: true });
  void setSetting('timerSeconds', seconds % 60, { track: false, force: true });
}

/** Put each mode's draft in its editor, after it changed from outside them.
 *  Moves made in another deck can't be undone in this one. */
function syncEditors() {
  editor.setText(notes.draft('teleprompter').text);
  if (cardEditor.getText() !== notes.draft('cards').text) cardMoves = [];
  cardEditor.setText(notes.draft('cards').text);
}

/** Undo Move: the last card moved goes back, while nothing has been written
 *  since. */
const undoableMove = () => {
  const move = cardMoves[cardMoves.length - 1];
  return move && move.after === notes.draft('cards').text ? move : null;
};

function undoMove() {
  const move = undoableMove();
  if (!move) return;
  T.trackClick('undo_move_card', 'home');
  cardMoves.pop();
  notes.setDraft(move.before, { mode: 'cards', immediate: true });
  cardEditor.setText(move.before);
}

/** The editor the format buttons work in: the script's, or the card being written. */
const activeEditor = () => (mode() === 'cards' ? cardEditor.activeEditor() : editor);

// =============================================================================
// THE SCRIPT BEING WRITTEN
// =============================================================================

let savedTimer = null;
function flashSaved() {
  app.justSaved = true;
  clearTimeout(savedTimer);
  savedTimer = setTimeout(() => {
    app.justSaved = false;
    renderToolbar();
  }, 1400);
}

async function saveScript(from = 'save_note') {
  if (!notes.hasScript()) return;
  if (!notes.currentNote()) return saveDraft();
  if (!notes.hasUnsavedChanges()) return;
  await notes.saveCurrent();
  flashSaved();
  renderAll();
  T.trackClick(from, 'home');
}

/** Save a script that hasn't been saved yet, under a name. */
async function saveDraft() {
  if (!notes.hasScript()) return;
  const title = await ui.promptForText({
    title: mode() === 'cards' ? t('Save Deck') : t('Save Script'),
    message: mode() === 'cards' ? t('Give this deck a name.') : t('Give this script a name.'),
    value: limitedTitle(suggestedFileName(null, plainText(notes.draft().text))),
    placeholder: t('Title'),
    confirmLabel: t('Save'),
  });
  if (!title) return;
  await keepDraft(title);
  flashSaved();
  renderAll();
  T.trackClick('save_note', 'home');
}

/** The draft as a saved script. Takes recorded before it had a name go with it. */
async function keepDraft(title, m = mode()) {
  const saved = await notes.saveAsNew(title, m);
  if (saved) {
    await T.takes.move(draftTakesId(m), saved.id);
    void refreshTakeCounts();
  }
  return saved;
}

/** Carry on in a copy of the open script, with what's been written. The script
 *  itself stays as it was last saved. */
async function duplicateOpenScript() {
  const note = notes.currentNote();
  if (!note) return saveDraft();
  T.trackClick('duplicate_note_menu', 'home');
  const copy = await notes.saveAsNew(t('%@ Copy', note.title));
  if (!copy) return ui.showError(t("The script couldn't be duplicated. Try again."));
  renderAll();
  ui.showToast(t('Duplicated'));
  return undefined;
}

/** A draft that's let go of without being saved leaves its takes in All Takes,
 *  rather than passing them on to the next draft. */
function releaseDraftTakes(m = mode()) {
  if (notes.draft(m).noteId) return;
  void T.takes.move(draftTakesId(m), `unsaved-${Date.now()}`).then(refreshTakeCounts);
}

/**
 * Before dropping a script with changes in it, ask — a window makes switching
 * scripts easy enough that losing one to a stray click would be too easy too.
 * Closing the window is not one of these: the draft is kept on the way out.
 * Returns false if the reader decided to stay.
 */
async function confirmLeavingScript(m = mode()) {
  if (!notes.hasUnsavedChanges(m) || notes.isDraftUntouchedSample(m)) return true;

  const note = notes.currentNote(m);
  const result = await ui.showAlert({
    title: t('Unsaved Changes'),
    message: note
      ? t("“%@” has changes that aren't saved. If you open something else in its place, they're lost.", note.title)
      : m === 'cards'
        ? t("The new deck you started isn't saved. If you open another in its place, it's lost.")
        : t("The new script you started isn't saved. If you open another in its place, it's lost."),
    actions: [
      { id: 'discard', label: t("Don't Save"), style: 'destructive' },
      { id: 'cancel', label: t('Cancel'), style: 'cancel' },
      { id: 'save', label: t('Save and Continue'), style: 'preferred' },
    ],
  });

  if (!result) {
    T.trackClick('unsaved_cancel', 'home');
    return false;
  }
  T.trackClick(result.action === 'save' ? 'unsaved_save_continue' : 'unsaved_discard', 'home');
  if (result.action === 'save') {
    if (note) await notes.saveCurrent(m);
    // Named by its first words, so nothing more is asked.
    else if (!(await keepDraft(notes.titleFrom(notes.draft(m).text, m), m))) return false;
  }
  return true;
}

/** Leaving is worth asking about. What you were writing is not: it is waiting
 *  here, exactly as you left it, the next time the window opens. */
async function closeApp() {
  const leaving = await ui.confirmAction({
    title: t('Exit CueCard?'),
    message: t('The window closes and the prompter stops.'),
    confirmLabel: t('Yes'),
    cancelLabel: t('No'),
    destructive: true,
  });
  if (!leaving) return;
  await notes.flushDraft();
  await notes.finishDeleting({ andSync: false });
  // Not for long: a folder in the cloud can take its time.
  await Promise.race([folder.settled(), new Promise((resolve) => setTimeout(resolve, 2000))]);
  await T.closeWindow();
}

async function newScript() {
  T.trackClick(mode() === 'cards' ? 'new_deck' : 'new_script', 'library');
  if (!(await confirmLeavingScript())) return;
  suggestions.end();
  releaseDraftTakes();
  await notes.newScript(mode(), library.collection());
  syncEditors();
  selectSource('script');
  focusEditor();
}

async function openScript(id) {
  const note = notes.noteById(id);
  if (!note) return;
  T.trackClick('load_note', 'library', { note_id: id });

  // Already open in its mode: just show it.
  if (notes.draft(note.mode).noteId === id) {
    await notes.setMode(note.mode);
    selectSource('script');
    return;
  }
  if (!(await confirmLeavingScript(note.mode))) return;
  suggestions.end();
  releaseDraftTakes(note.mode);
  await notes.openNote(id);
  syncEditors();
  editor.reset();
  cardEditor.scrollToTop();
  selectSource('script');
}

async function openDraft() {
  T.trackClick('open_draft', 'library');
  selectSource('script');
  focusEditor();
}

async function discardDraft() {
  const sure = await ui.confirmAction({
    title: mode() === 'cards' ? t('Discard This Deck?') : t('Discard This Script?'),
    message: t("It was never saved, so it can't be brought back."),
    confirmLabel: t('Discard'),
    destructive: true,
  });
  T.trackClick(sure ? 'discard_draft' : 'discard_draft_cancel', 'library');
  if (!sure) return;
  suggestions.end();
  releaseDraftTakes();
  await notes.discardDraft();
  syncEditors();
}

/** Throw away what changed since the open script was last saved. */
async function revertScript() {
  const note = notes.currentNote();
  if (!note || !notes.hasUnsavedChanges()) return;
  const sure = await ui.confirmAction({
    title: t('Discard Changes?'),
    message: t('“%@” goes back to how it was last saved.', note.title),
    confirmLabel: t('Discard Changes'),
    destructive: true,
  });
  if (!sure) return;
  T.trackClick('discard_changes', 'home');
  await notes.discardDraft();
  syncEditors();
}

async function renameScript(id) {
  const note = notes.noteById(id);
  if (!note) return;
  T.trackClick('rename_note', 'library', { note_id: id });
  const title = await ui.promptForText({
    title: t('Rename'),
    message: note.mode === 'cards' ? t('Give this deck a new name.') : t('Give this script a new name.'),
    value: note.title,
    placeholder: t('Title'),
    confirmLabel: t('Rename'),
  });
  if (title) await notes.renameNote(id, title);
}

/** The title in the bar: rename what's saved, or name what isn't. */
function onTitleClick() {
  const note = notes.currentNote();
  if (note) return renameScript(note.id);
  if (notes.hasScript()) return saveDraft();
  return undefined;
}

async function duplicateScript(id) {
  T.trackClick('duplicate_note', 'library');
  const copy = await notes.duplicateNote(id);
  if (copy) ui.showToast(t('Duplicated'));
}

async function deleteScript(id) {
  const note = notes.noteById(id);
  if (!note) return;
  T.trackClick('delete_note_menu', 'library', { note_id: id });
  T.trackClick('delete_note', 'library');
  const counts = await T.takes.counts();
  if (notes.currentNote()?.id === id) suggestions.end();
  const deleting = notes.deleteNote(id);
  app.deletedHasTakes = counts[id] > 0;
  await deleting;
  syncEditors();
}

/** Undo: the script just deleted comes back as it was. */
async function undoDelete() {
  T.trackClick('delete_note_undo', 'library');
  suggestions.end();
  await notes.undoDelete();
  syncEditors();
}

async function deleteAllScripts() {
  T.trackClick('delete_all_notes', 'library');
  const sure = await ui.confirmAction({
    title: t('Delete All Scripts?'),
    message: t("Every saved script and deck will be deleted, with their versions. This can't be undone."),
    confirmLabel: t('Delete All'),
    destructive: true,
  });
  if (!sure) return;
  T.trackClick('delete_all_notes_confirm', 'library');
  await notes.deleteAll();
  syncEditors();
}

/** Teleprompter, Cards, or the live deck's notes. */
async function switchMode(m) {
  suggestions?.end();
  if (cardEditor?.isSelecting()) cardEditor.setSelecting(false);
  if (m === 'slides') return selectSource('slides');
  await notes.setMode(m);
  selectSource('script');
  // Cards has tips of its own: its handles and Create New Card.
  tips.leave('home');
  tips.visit('home', homeTips);
  return undefined;
}

function openVersions(id = notes.currentNote()?.id) {
  if (!id) return;
  T.trackClick('version_history', 'home');
  openVersionsSheet(id, { onRestored: syncEditors });
}

// =============================================================================
// THE STORAGE FOLDER
// =============================================================================

/** Keep the folder in step as scripts are saved, renamed, filed and deleted. */
function installFolderHooks() {
  if (!folder.isChosen()) {
    notes.setFolderHooks(null);
    return;
  }
  notes.setFolderHooks({
    write: (note) => folder.write({ ...note }),
    arrange: () => folder.arrange(notes.state.saved.map((n) => ({ ...n })), [...notes.state.collections]),
    remove: (ids) => folder.remove(ids),
    sync: () => runFolderSync(),
  });
}

async function refreshFolderInfo() {
  const chosen = folder.isChosen();
  app.folder.chosen = chosen;
  app.folder.name = folder.folderName();
  app.folder.reachable = chosen ? await folder.isReachable() : true;
  app.folder.icloud = chosen ? await folder.isInICloud() : false;
}

let syncing = null;
let syncAgain = false;

/** Take in what changed in the folder outside the app, and write out what it's
 *  missing. One at a time; asked for again while one runs, it runs once more. */
async function runFolderSync() {
  // Until a deletion can't be undone, the folder still has its file.
  if (!folder.isChosen() || notes.deletedNote()) return null;
  if (syncing) {
    syncAgain = true;
    return syncing;
  }
  syncing = (async () => {
    let changes = null;
    do {
      syncAgain = false;
      await refreshFolderInfo();
      if (!app.folder.reachable || notes.deletedNote()) break;
      changes = await folder.sync(notes.state.saved.map((n) => ({ ...n })), [...notes.state.collections]);
      if (!changes) break;
      app.folder.tooLarge = changes.tooLarge;
      if (await notes.applyFolderChanges(changes)) {
        retryMissing();
        syncEditors();
      }
    } while (syncAgain);
    scheduleRender();
    return changes;
  })();
  try {
    return await syncing;
  } finally {
    syncing = null;
  }
}

async function chooseFolder() {
  T.trackClick('choose_notes_folder', 'library');
  const path = await T.pickFolder();
  if (!path) return;
  if (!(await T.folder.check(path))) {
    await ui.showError(t("That folder can't be used. Pick another one."), t("Couldn't Use Folder"));
    return;
  }
  await finishDeletingFiles();
  await folder.choose(path);
  installFolderHooks();
  const changes = await runFolderSync();
  if (!changes) {
    await ui.showError(t("The folder couldn't be read. Check that CueCard can open it."), t("Couldn't Use Folder"));
    return;
  }
  T.track('notes_folder_chosen', { icloud: app.folder.icloud });
  ui.showToast(t('Scripts are kept in “%@”', folder.folderName()));
}

/** The file of a script just deleted goes before its folder's changed. */
async function finishDeletingFiles() {
  await notes.finishDeleting({ andSync: false });
  await folder.settled();
}

async function stopUsingFolder() {
  T.trackClick('stop_notes_folder', 'library');
  const sure = await ui.confirmAction({
    title: t('Stop Using “%@”?', folder.folderName()),
    message: t("Your script files stay in the “%@” folder, but CueCard won't update them any more. New scripts and changes are only kept in CueCard.", folder.folderName()),
    confirmLabel: t('Stop Using Folder'),
    destructive: true,
  });
  if (!sure) return;
  T.trackClick('stop_notes_folder_confirm', 'library');
  await finishDeletingFiles();
  await folder.forget();
  installFolderHooks();
  await refreshFolderInfo();
  await library.expandWarning();
  renderAll();
}

// =============================================================================
// IMAGES
// =============================================================================

/** Every picture something still places: a draft, a saved script, or any of
 *  their versions. */
function placedImages() {
  const names = new Set();
  const take = (text) => imageNames(text).forEach((name) => names.add(name));
  notes.MODES.forEach((m) => take(notes.draft(m).text));
  notes.state.saved.forEach((note) => take(note.content));
  notes.deletedTexts().forEach(take);
  Object.values(notes.state.versions).forEach((list) => list.forEach((version) => take(version.content)));
  return names;
}

/** Keep the pictures given and put them in where the caret is. */
async function insertImages(files) {
  if (app.source !== 'script' || !files.length) return;
  const target = activeEditor();
  T.trackClick('insert_image', 'home', { count: files.length });
  if (files.length > 1 || files[0].size > 2_000_000) ui.showToast(t('Adding…'));
  const names = [];
  for (const file of files) {
    const name = await addImage(file);
    if (name) names.push(name);
  }
  if (names.length) target?.insertImages(names);
  if (names.length < files.length) {
    await ui.showError(
      names.length ? t("Some of the pictures couldn't be added.") : t("That picture couldn't be added."),
      t("Couldn't Add Image")
    );
  }
}

async function pickImages() {
  if (app.source !== 'script') return;
  try {
    const files = await T.pickImageFiles();
    await insertImages(files);
  } catch (error) {
    console.error(error);
    await ui.showError(t("That picture couldn't be read."), t("Couldn't Add Image"));
  }
}

// =============================================================================
// COLLECTIONS
// =============================================================================

const promptCollectionName = (value = '', { title = t('New Collection'), confirmLabel = t('Create') } = {}) =>
  ui.promptForText({
    title,
    message: t('Scripts and decks can be kept together in it.'),
    value,
    placeholder: t('Name'),
    confirmLabel,
  });

async function newCollection() {
  T.trackClick('new_collection', 'library');
  const name = await promptCollectionName();
  if (!name) return;
  const made = await notes.createCollection(name);
  if (!made) return;
  library.showCollection(made);
  renderAll();
}

async function renameCollection(name) {
  T.trackClick('rename_collection', 'library');
  const next = await promptCollectionName(name, { title: t('Rename Collection'), confirmLabel: t('Rename') });
  if (!next || next === name) return;
  const renamed = await notes.renameCollection(name, next);
  if (!renamed) return ui.showError(t("There's already a collection called “%@”.", next), t("Couldn't Rename"));
  if (library.collection() === null) library.showCollection(renamed);
  renderAll();
  return undefined;
}

async function deleteCollection(name) {
  T.trackClick('delete_collection', 'library');
  const sure = await ui.confirmAction({
    title: t('Delete “%@”?', name),
    message: t("The scripts in it aren't deleted. They stay in All."),
    confirmLabel: t('Delete Collection'),
    destructive: true,
  });
  if (!sure) return;
  await notes.deleteCollection(name);
}

// =============================================================================
// FILES AND SHARING
// =============================================================================

/** Why a document couldn't be imported, by a `DocumentError`'s reason. */
const DOCUMENT_ERRORS = {
  empty: t('There are no words to import in that file. It may be a scan or a picture.'),
  locked: t('That file has a password. Save a copy without one, then import that.'),
  large: t("That file is larger than 100 MB, so it can't be imported."),
};

let importing = false;

async function importScript() {
  if (importing) return undefined;
  T.trackClick('import_file', 'library');
  if (!T.filesAvailable()) return ui.showError(t('File access is not available in this build.'));

  importing = true;
  try {
    const picked = await T.pickScriptFile();
    if (!picked) return undefined;
    const kind = documentKind(picked.path);
    const pack = packageKind(picked.path);
    if (kind || pack) {
      // A long PDF, or a script's pictures, take a moment.
      library.setImporting(true);
      ui.showToast(t('Importing…'));
    }
    let text;
    if (pack) {
      const files = picked.bytes ? packFiles(picked.bytes) : await T.textBundle(picked.path);
      text = await readPackage(files, (bytes) => addImage(new Blob([bytes])).catch(() => null));
      if (text === null) throw new Error('No script in the package');
    } else {
      text = kind ? await readDocument(picked.bytes, kind) : decodeText(picked.bytes);
    }
    library.setImporting(false);
    if (!text.trim()) return ui.showError(t('That file is empty.'));
    if (text.length > 10 * 1024 * 1024) return ui.showError(t('That file is too large to be a script.'));

    // Whatever spelling the file was written in, it arrives as [...].
    const content = normalizingTags(text.replace(/\r\n?/g, '\n'));
    const target = content.match(/\[separator\]/i) ? 'cards' : 'teleprompter';
    if (!(await confirmLeavingScript(target))) return undefined;
    suggestions.end();
    releaseDraftTakes(target);
    await notes.importScript(titleForFileName(picked.path), content, library.collection());
    syncEditors();
    editor.reset();
    selectSource('script');
    ui.showToast(t('Imported'));
  } catch (error) {
    library.setImporting(false);
    recordProblem('Importing a file', error);
    await ui.showError(DOCUMENT_ERRORS[error?.reason] || t("This file couldn't be read as text."));
    console.error(error);
  } finally {
    importing = false;
    library.setImporting(false);
  }
  return undefined;
}

/** What a script is called as a file, without its extension. */
const fileName = (title, content) => suggestedFileName(title, plainText(content));

async function exportText(title, content) {
  if (!T.filesAvailable()) return ui.showError(t('File access is not available in this build.'));
  if (!plainText(content).trim()) return undefined;

  try {
    const name = fileName(title, content);
    // With pictures to take along, a TextPack.
    const saved = imageNames(content).size
      ? await T.saveTextPack(`${name}.textpack`, await writeTextPack(name, content, imageBytes))
      : await T.saveTextFile(`${name}.txt`, normalizingTags(content));
    if (saved) {
      ui.showToast(t('Exported'));
      T.trackClick('export_file', 'home');
    }
  } catch (error) {
    recordProblem('Exporting a script', error);
    await ui.showError(String(error?.message || error));
  }
  return undefined;
}

/** Send a script to another app, from the control `anchor`: as text, or as a
 *  TextPack when it has pictures. One that can't be shared is saved instead. */
async function shareScript(title, content, anchor, from) {
  if (!plainText(content).trim()) return;
  T.trackClick('share_note', from);
  try {
    if (!imageNames(content).size) {
      await shareText(normalizingTags(content), anchor);
      return;
    }
    const name = fileName(title, content);
    const bytes = await writeTextPack(name, content, imageBytes);
    if (!(await shareFile(`${name}.textpack`, bytes, 'application/zip', anchor))) await exportText(title, content);
  } catch (error) {
    recordProblem('Sharing a script', error);
    await ui.showError(t("The script couldn't be shared. Try again."));
  }
}

const exportScript = () => exportText(notes.currentNote()?.title, notes.draft().text);

function exportNote(id) {
  const note = notes.noteById(id);
  if (note) void exportText(note.title, note.content);
}

function shareNote(id, anchor) {
  const note = notes.noteById(id);
  if (note) void shareScript(note.title, note.content, anchor, 'library');
}

async function writeClipboard(text) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    const area = document.createElement('textarea');
    area.value = text;
    area.style.position = 'fixed';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.select();
    document.execCommand('copy');
    area.remove();
  }
}

/** The script as text, cues included, on the clipboard. */
async function copyText(content) {
  await writeClipboard(normalizingTags(content));
  ui.showToast(t('Copied'));
  T.trackClick('copy_text', 'home');
}

function libraryHandlers() {
  return {
    onChange: renderAll,
    onMode: switchMode,
    onOpen: openScript,
    onOpenDraft: openDraft,
    onDiscardDraft: discardDraft,
    onNew: newScript,
    onRename: renameScript,
    onDuplicate: duplicateScript,
    onDelete: deleteScript,
    onUndoDelete: undoDelete,
    deletedTakesPlace: () => (app.deletedHasTakes ? `${T.isMac ? t('Movies') : t('Videos')} › CueCard` : ''),
    onDeleteAll: deleteAllScripts,
    onExport: exportNote,
    onShare: shareNote,
    onTakes: (id) => openTakes(id),
    onAllTakes: () => openTakes(null),
    takesCount: (id) => app.takeCounts[id] || 0,
    onCopy: (id) => copyText(notes.noteById(id)?.content || ''),
    onVersions: openVersions,
    onImport: importScript,
    onNewCollection: newCollection,
    onRenameCollection: renameCollection,
    onDeleteCollection: deleteCollection,
    promptCollectionName: () => promptCollectionName(),
    onChooseFolder: chooseFolder,
    onStopFolder: stopUsingFolder,
    folderInfo: () => app.folder,
  };
}

// =============================================================================
// GOOGLE SLIDES
// =============================================================================

async function initSlides() {
  app.slides.connected = await T.hasSlidesScope();
  const current = await T.currentSlide();
  if (current) {
    app.slides.slide = current.slide;
    app.slides.notes = current.notes;
  }
  renderAll();
}

function connectSlides() {
  T.trackClick('connect_slides', 'home');
  T.track('slides_sync');
  void T.connectSlides();
}

async function refreshSlides() {
  const button = $('btn-refresh-slides');
  button.disabled = true;
  try {
    await T.refreshSlideNotes();
  } catch (error) {
    console.error('Error refreshing notes:', error);
  } finally {
    button.disabled = false;
  }
}

function onSlideUpdate(payload) {
  const slide = payload?.slide_data;
  if (!slide) return;

  const isNew =
    !app.slides.slide ||
    app.slides.slide.slideId !== slide.slideId ||
    app.slides.slide.presentationId !== slide.presentationId;

  app.slides.slide = slide;
  app.slides.notes = payload.notes || '';
  // Only Google's notes say anything about the Google sign-in.
  if (!slide.source) app.slides.connected = true;
  if (isNew) T.track('slide_update');

  // Everything the deck touches, not just the notes: the title bar, the sidebar
  // row, and the play button, which has something to play the moment a slide
  // with notes on it arrives.
  renderAll();

  // A deck that is already being presented from carries straight on: the new
  // slide starts at its first line, and the talk's clock keeps running.
  if (prompter.isOpen() && prompter.source() === 'slides') {
    prompter.setText(app.slides.notes, {
      fromSlide: isNew,
      title: slide.title || liveSourceName(),
      subtitle: slideLabel(),
    });
  }
}

/** How the apps that send notes through the notes API are named on screen. */
const SOURCE_NAMES = {
  keynote: 'Keynote',
  powerpoint: 'PowerPoint',
  deckset: 'Deckset',
  marp: 'Marp',
  slidev: 'Slidev',
  libreoffice: 'LibreOffice Impress',
  impress: 'LibreOffice Impress',
  pdfpc: 'pdfpc',
  presenterm: 'presenterm',
};

/** The app the live notes come from: Google Slides, unless another app sent them. */
const liveSourceName = () => {
  const source = app.slides.slide?.source;
  if (!source) return t('Google Slides');
  return SOURCE_NAMES[source.toLowerCase()] || source;
};

/** A slide on screen, from Google with the sign-in to read it, or from another
 *  app, which needs none. */
const hasLiveSlide = () => Boolean(app.slides.slide) && (app.slides.connected || Boolean(app.slides.slide.source));

/** Notes another app sent have nothing for CueCard to read again. */
const canRefreshSlides = () => Boolean(app.slides.slide) && !app.slides.slide.source;

async function copyApiToken() {
  const token = await T.apiToken().catch(() => null);
  if (!token) return ui.showToast(t('No Token Yet'));
  await writeClipboard(token);
  ui.showToast(t('Copied'));
  T.trackClick('copy_api_token', 'settings');
}

/** Which slide of the deck this is, empty until something knows. */
const slideLabel = () => {
  const number = app.slides.slide?.slideNumber ?? 0;
  const count = app.slides.slide?.slideCount ?? 0;
  if (number <= 0) return '';
  return count > 0 ? t('Slide %1$lld of %2$lld', number, count) : t('Slide %lld', number);
};

/** Another app's presentation ended. A teleprompter already open with its
 *  notes stays up, since the talk may not be over. */
function onSlideClear() {
  app.slides.slide = null;
  app.slides.notes = '';
  renderAll();
}

/** The deck and the place in it, as one line: "Introducing CueCard · Slide 1". */
const deckLabel = () =>
  [app.slides.slide?.title || t('Presentation'), slideLabel()].filter(Boolean).join(' · ');

// =============================================================================
// PRESENTING
// =============================================================================

const draftTitle = (m = mode()) => notes.currentNote(m)?.title || (m === 'cards' ? t('New Deck') : t('New Script'));

function hasSomethingToPlay() {
  if (app.source === 'slides') return Boolean(plainText(app.slides.notes).trim());
  if (mode() === 'cards') return cardsOf(notes.draft('cards').text).length > 0;
  return notes.hasScript('teleprompter');
}

/** Present what's showing: the deck's notes, the script, or the cards. */
function start({ play = false } = {}) {
  if (!hasSomethingToPlay()) return;
  ui.closeMenu();

  if (app.source === 'slides') {
    return openPrompter({
      source: 'slides',
      text: app.slides.notes,
      title: app.slides.slide?.title || liveSourceName(),
      subtitle: slideLabel(),
    }, play);
  }

  if (mode() === 'cards') {
    T.trackClick('start_cards', 'home');
    if (!cardsViewer.open({ text: notes.draft('cards').text })) return undefined;
    $('screen-home').hidden = true;
    T.trackScreen('cards');
    tips.leave('home');
    tips.visit('cards', cardsTips);
    return undefined;
  }

  return openPrompter({ source: 'script', text: notes.draft('teleprompter').text }, play);
}

function openPrompter(script, play) {
  $('screen-home').hidden = true;
  prompter.open(script);
  T.trackScreen('teleprompter');
  T.track('timer_action', { action: 'open' });
  tips.leave('home');
  // Not while it's already scrolling: there's a talk on.
  if (play) prompter.togglePlay();
  else tips.visit('teleprompter', teleprompterTips);
}

function onViewerClosed() {
  tips.leave('teleprompter');
  tips.leave('cards');
  $('screen-home').hidden = false;
  void refreshTakeCounts();
  T.trackScreen('home');
  renderAll();
  tips.visit('home', homeTips);
}

/** The ruler over a reader came up or went: tips wait for it. */
function onRulerChange(reader, open) {
  if (open) tips.close();
}

// =============================================================================
// TIPS
// =============================================================================

/** The last tip on every screen. */
const REPLAY_TIP = {
  spot: 'replayTips',
  title: t('Replay Tips'),
  detail: t("Open Settings and click Tips to see this screen's tips again."),
  target: () => null,
};

/** The tips of a screen, or of the one showing. */
const currentTips = (screen = currentScreen()) => ({ home: homeTips, teleprompter: teleprompterTips, cards: cardsTips }[screen]);

/** Shown where it can be seen: the sidebar may be closed. */
const shown = (id) => {
  const el = $(id);
  return el && !el.hidden && el.offsetParent ? el : null;
};

/** The library and the editor beside it, for the mode chosen. Each tip is
 *  for something on screen now; the rest wait for a visit they're there. */
function homeTips() {
  const isCards = mode() === 'cards';
  const isScript = app.source === 'script';
  const hasText = notes.hasScript();
  const steps = [
    {
      spot: 'modeMenu',
      title: t('Teleprompter, Cards or Slides'),
      detail: t('Choose what to write and read. Teleprompter scrolls your whole script. Cards shows it one card at a time. Slides reads your presentation\'s notes.'),
      target: () => shown('mode-switch'),
    },
  ];
  if (notes.state.saved.length) {
    steps.push({
      spot: 'scripts',
      title: t('Your Scripts'),
      detail: t('Click one to write or read it. Right-click it to share, rename, duplicate or delete it, or to add it to a collection.'),
      target: () => shown('library-list'),
      isContent: true,
    });
  }
  steps.push(
    { spot: 'search', title: t('Find a Script'), detail: t('Finds scripts by their title, or by any words in them, in any order. The best match comes first.'), target: () => shown('library-search') },
    {
      spot: 'newScript',
      title: t('Start Writing'),
      detail: t('Click + to start a new script, or a new deck when Cards is chosen. You can also import a file, like a PDF or a Word document.'),
      target: () => shown('btn-new-script'),
    },
  );
  if (!isScript) return [...steps, REPLAY_TIP];

  if (isCards) {
    steps.push({
      spot: 'card',
      title: t('Write Your Cards'),
      detail: t("Each box is one card. Keep one thought on each, so it's easy to read at a glance."),
      settings: [t('Text Size')],
      target: () => cardEditor.firstCard(),
      isContent: true,
    });
    if (cardEditor.cardCount() > 1 && !suggestions?.isActive()) {
      steps.push({
        spot: 'cardHandle',
        title: t('Reorder Cards'),
        detail: t('Drag this handle to move a card. To put it back, click ••• and then Undo Move.'),
        target: () => cardEditor.firstHandle(),
      });
    }
    steps.push({
      spot: 'newCard',
      title: t('Create New Card'),
      detail: t('Adds a card after the last one. A new line can start one as you type, too.'),
      settings: [t('Start a New Card')],
      target: () => cardEditor.addButton(),
    });
  } else {
    steps.push({
      spot: 'script',
      title: t('Write Your Script'),
      detail: t("Click to write, or paste your words in. Anything in brackets, like [pause], is a cue: a reminder in color that you don't read out."),
      settings: [t('Text Size')],
      target: () => $('editor'),
      isContent: true,
    });
  }
  steps.push({
    spot: 'cueButton',
    title: t('Writing Tools'),
    detail: isCards
      ? t('Add a cue, split a card where you\'re writing, make words bold or italic, or add a picture.')
      : t('Add a cue, an anchor to jump to while you read, make words bold or italic, or add a picture.'),
    target: () => shown('format-bar'),
  });
  if (shown('btn-suggest')) {
    steps.push({
      spot: 'suggestions',
      title: t('Suggestions AI'),
      detail: t('Suggests fixes, cues and line breaks right in your words. Click one to accept or reject it.'),
      target: () => shown('btn-suggest'),
    });
  }
  if (hasText) {
    steps.push(
      {
        spot: 'timer',
        title: t('Timer'),
        detail: isCards
          ? t('Set how long you have and when it warns you. With no time set, it counts up.')
          : t('Set how long you have, when it warns you, and a countdown before the script starts.'),
        settings: [t('Show Timer')],
        target: () => shown('btn-set-timer'),
      },
      {
        spot: 'play',
        title: t('Start Reading'),
        detail: isCards
          ? t('Opens your cards, one at a time. Press the arrow keys to turn them, or let your voice do it.')
          : t('Opens the teleprompter, where your script scrolls as you read. You can record yourself there.'),
        target: () => shown('btn-play'),
      },
    );
  } else {
    steps.push({
      spot: 'sampleText',
      title: t('Add Sample Text'),
      detail: t('Puts in an example to try. Once there are words here, the buttons to time and read them take its place.'),
      target: () => shown('btn-sample'),
    });
  }
  steps.push(
    {
      spot: 'status',
      title: t('Title and Saving'),
      detail: t('Click Save to keep your changes as a version. Click the title to rename it, or the version to go back.'),
      target: () => shown('title-main'),
    },
    {
      spot: 'options',
      title: t('More Options'),
      detail: isCards
        ? t('Save your deck, or duplicate it to work on a copy. Select Cards lets you pick several to remove together. Your takes are here too.')
        : t('Save your script, or duplicate it to work on a copy. Older versions and your takes are here too.'),
      target: () => shown('btn-menu'),
    },
    {
      spot: 'settings',
      title: t('Settings'),
      detail: isCards
        ? t('Your storage folder, theme, language, text size, and when a new card starts. The window is here too.')
        : t('Your storage folder, theme, language, text size and the timer. The window is here too.'),
      target: () => shown('btn-settings'),
    },
    REPLAY_TIP,
  );
  return steps;
}

function teleprompterTips() {
  const spots = prompter.spots();
  const steps = [
    {
      spot: 'readingArea',
      title: t('Your Script'),
      detail: t('Scroll it to go back or skip ahead. Click it to hide the buttons, or to bring them back.'),
      settings: [t('Text Size'), t('Margins')],
      target: () => prompter.spots().readingArea,
      isContent: true,
    },
  ];
  if (spots.readingGuide) {
    steps.push({
      spot: 'readingGuide',
      title: t('Reading Guide'),
      detail: t('Read at this line. Drag its pointer up or down to where it suits your eyes.'),
      settings: [t('Reading Guide Line')],
      target: () => prompter.spots().readingGuide,
    });
  }
  steps.push({
    spot: 'playback',
    title: t('Play and Start Over'),
    detail: t('Starts the script scrolling. The arrow beside it starts over from the top. The buttons fade while you read, and moving the mouse brings them back.'),
    settings: [t('Scroll Speed')],
    target: () => prompter.spots().playback,
  });
  if (spots.anchors) {
    steps.push({
      spot: 'anchors',
      title: t('Jump Between Anchors'),
      detail: t('The buttons at either side go to the next anchor in your script, or back to the one before.'),
      target: () => prompter.spots().anchors,
    });
  }
  if (spots.voiceControl) {
    steps.push({
      spot: 'voiceControl',
      title: t('Voice Control'),
      detail: t('The script follows your voice, so it keeps your pace and waits when you stop. Your voice never leaves this computer.'),
      target: () => prompter.spots().voiceControl,
    });
  }
  steps.push(
    {
      spot: 'options',
      title: t('Recording Options'),
      detail: t('Record video with the camera behind your words, or just your voice.'),
      target: () => prompter.spots().options,
    },
    {
      spot: 'settings',
      title: t('Settings'),
      detail: t('Scroll speed, text size, alignment, the reading guide, margins and theme. Flip your script for teleprompter glass.'),
      target: () => prompter.spots().settings,
    },
    REPLAY_TIP,
  );
  return steps;
}

function cardsTips() {
  const steps = [
    {
      spot: 'topCard',
      title: t('Turn Cards'),
      detail: t('Press → for the next card and ← to go back, or swipe with two fingers. The dots show where you are.'),
      settings: [t('Text Size'), t('Margins')],
      target: () => cardsViewer.spots().topCard,
      isContent: true,
    },
  ];
  if (cardsViewer.spots().voiceControl) {
    steps.push({
      spot: 'voiceControl',
      title: t('Voice Control'),
      detail: t("Each card turns once you've read it aloud. Your voice never leaves this computer."),
      target: () => cardsViewer.spots().voiceControl,
    });
  }
  steps.push(
    {
      spot: 'options',
      title: t('Recording Options'),
      detail: t('Record video with the camera behind your words, or just your voice.'),
      target: () => cardsViewer.spots().options,
    },
    {
      spot: 'settings',
      title: t('Settings'),
      detail: t('Text size, theme, margins and the window.'),
      target: () => cardsViewer.spots().settings,
    },
    REPLAY_TIP,
  );
  return steps;
}

// =============================================================================
// RENDERING
// =============================================================================

/**
 * A notice from the worker, drawn where it asked to be drawn: a card over the
 * script, or a quiet row at the top of Settings.
 */
function renderNotices() {
  renderNotice('homeBanner', $('home-notice'), { row: false });
  const group = $('settings-notice');
  renderNotice('settingsRow', $('settings-notice-cell'), { row: true, group });
}

function renderNotice(surface, host, { row, group }) {
  if (!host) return;
  const notice = notices.notificationFor(surface);

  if (!notice) {
    host.innerHTML = '';
    (group || host).hidden = true;
    return;
  }

  // A settings row has space for one thing to do, and dismissal has its own
  // control, so the X is the action skipped there.
  const actions = row ? notice.actions.filter((a) => a.kind !== 'dismiss').slice(0, 1) : notice.actions;

  host.innerHTML = `
    <div class="notice is-${notice.severity}${row ? ' is-row' : ''}">
      <span class="notice-text">
        <span class="notice-title">${ui.escapeHtml(notice.title)}</span>
        ${notice.body ? `<span class="notice-body">${ui.escapeHtml(notice.body)}</span>` : ''}
        ${actions.length ? `<span class="notice-actions">${actions
          .map((action, index) => `<button class="notice-action" data-action="${index}">${ui.escapeHtml(action.label)}</button>`)
          .join('')}</span>` : ''}
      </span>
      ${notice.dismissible ? `<button class="icon-btn is-small" data-dismiss aria-label="${t('Dismiss')}">${icon('xmark', 13)}</button>` : ''}
    </div>`;
  (group || host).hidden = false;

  host.querySelector('[data-dismiss]')?.addEventListener('click', () => notices.dismissNotification(notice));
  host.querySelectorAll('.notice-action').forEach((button) => {
    button.addEventListener('click', () => {
      const action = actions[Number(button.dataset.action)];
      notices.logAction(action, notice);
      if (action.kind === 'dismiss') void notices.dismissNotification(notice);
      // The Windows app isn't in a store, so there it's the download page.
      else if (action.kind === 'appStore') void T.openUrl(T.isMac ? LINKS.appStore : LINKS.site);
      else void T.openUrl(action.url);
    });
  });

  notices.logImpression(notice);
}

let renderFrame = null;
/** Typing changes the draft on every key, so drawing waits for the next frame. */
function scheduleRender() {
  if (renderFrame !== null) return;
  renderFrame = requestAnimationFrame(() => {
    renderFrame = null;
    renderAll();
  });
}

function renderAll() {
  renderNotices();
  renderPanes();
  renderToolbar();
  renderSidebar();
  renderSlides();
  renderControls();
}

function renderPanes() {
  const isSlides = app.source === 'slides';
  $('pane-script').hidden = isSlides || mode() !== 'teleprompter';
  $('pane-cards').hidden = isSlides || mode() !== 'cards';
  $('pane-slides').hidden = !isSlides;
}

function renderToolbar() {
  const title = $('title-main');
  const sub = $('title-sub');
  const save = $('btn-save');

  if (app.source === 'slides') {
    title.textContent = liveSourceName();
    title.disabled = true;
    title.removeAttribute('title');
    sub.textContent = app.slides.slide?.title || (app.slides.connected ? t('Waiting for a deck') : t('Not connected'));
    sub.hidden = false;
    sub.disabled = true;
    save.hidden = true;
    $('btn-remove-cards').hidden = true;
    return;
  }

  const note = notes.currentNote();
  const unsaved = notes.hasUnsavedChanges();
  title.textContent = note ? note.title : notes.hasScript() ? draftTitle() : 'CueCard';
  title.disabled = !note && !notes.hasScript();
  title.title = note ? t('Rename') : notes.hasScript() ? mode() === 'cards' ? t('Save Deck') : t('Save Script') : '';

  const details = [
    unsaved ? t('Unsaved') : app.justSaved ? t('Saved') : null,
    note ? t('Version %lld', notes.versionCount(note.id)) : null,
  ].filter(Boolean);
  sub.textContent = details.join(' · ');
  sub.hidden = !details.length;
  sub.disabled = !note;
  sub.title = note ? t('Version History') : '';
  sub.classList.toggle('is-unsaved', unsaved);

  // Picking cards, the button to remove them takes its place.
  const selecting = cardEditor.isSelecting();
  save.hidden = !unsaved || selecting;
  $('btn-remove-cards').hidden = !selecting;
}

function renderSidebar() {
  // The Slides choice beside Teleprompter and Cards: a dot while a deck is live.
  $('slides-dot').hidden = !app.slides.slide;
  const status = hasLiveSlide() ? deckLabel() : app.slides.connected ? t('Waiting for a deck') : t('Not connected');
  $('mode-slides').title = `${liveSourceName()}: ${status} (${ui.formatShortcut('mod+3')})`;

  library.render({ source: app.source, selectedId: notes.draft().noteId });
}

function renderSlides() {
  if (app.source !== 'slides') return;

  const { connected, notes: slideNotes } = app.slides;
  const empty = $('slides-empty');

  if (!hasLiveSlide()) {
    $('slides-head').hidden = true;
    $('slides-notes').innerHTML = '';
    empty.hidden = false;
    $('slides-empty-title').textContent = connected ? t('Waiting for your deck') : t('Connect Google Slides');
    $('slides-empty-text').textContent = connected
      ? t('Open a presentation in Google Slides with the CueCard extension installed. The notes for the slide you are on show up here.')
      : t('See the speaker notes for the slide you are on, as you present.');
    $('btn-connect-slides').hidden = connected;
    return;
  }

  empty.hidden = true;
  $('slides-head').hidden = false;
  $('slides-title').textContent = deckLabel();
  $('btn-refresh-slides').hidden = !canRefreshSlides();
  // Notes that are nothing but tags this version doesn't show leave an empty
  // script, which is the same as having none.
  $('slides-notes').innerHTML =
    ui.scriptHtml(slideNotes, { anchors: false }) || '<p class="empty-text">This slide has no speaker notes.</p>';
}

function renderControls() {
  const isScript = app.source === 'script';
  const isCards = mode() === 'cards';

  $('btn-play').disabled = !hasSomethingToPlay();
  const playLabel = app.source === 'slides' ? t('Start Teleprompter') : isCards ? t('Open Cards') : t('Start Teleprompter');
  $('btn-play').setAttribute('aria-label', playLabel);
  $('btn-play').title = `${playLabel} (${ui.formatShortcut('mod+enter')})`;

  // The format buttons are for writing. Anchors are for jumping through the
  // teleprompter; a deck splits a card at the caret instead.
  $('format-bar').hidden = !isScript;
  $('format-bar').querySelector('[data-format="anchor"]').hidden = isCards;
  $('format-bar').querySelector('[data-format="card"]').hidden = !isCards;

  // Nothing written yet means nothing to time, so the pill offers the one thing
  // that helps: something to read.
  const offerSample = isScript && !notes.hasScript();
  const timerMode = app.source === 'slides' ? 'teleprompter' : mode();
  // With everything just erased, that's Undo rather than a sample.
  const canUndo = isScript && Boolean(activeEditor()?.canUndo());
  const undo = $('format-bar').querySelector('[data-format="undo"]');
  undo.disabled = !canUndo;
  undo.hidden = offerSample && !canUndo;
  $('btn-sample').hidden = !offerSample || canUndo;
  $('btn-set-timer').hidden = offerSample || !showsTimer(timerMode);

  // Suggestions AI: where Apple Intelligence is.
  const suggest = $('btn-suggest');
  suggest.hidden = !isScript || !native.aiSupported();
  suggest.disabled = !notes.hasScript() || cardEditor.isSelecting();
  suggest.classList.toggle('is-on', suggestions.isActive());
  suggest.setAttribute('aria-label', suggestions.isActive() ? t('Turn Off Suggestions AI') : t('Suggestions AI'));
  suggest.title = suggestions.isActive() ? t('Turn Off Suggestions AI') : t('Suggestions AI: fixes, cues, line breaks and emphasis');
  const duration = timerDuration(timerMode);
  $('timer-label').textContent = duration > 0 ? formatDuration(duration) : t('Set Timer');
  $('btn-set-timer').setAttribute('aria-label', duration > 0 ? t('Timer, %@', formatDuration(duration)) : t('Timer, not set'));

  $('btn-invisible').setAttribute('aria-pressed', String(settings.invisible));
  $('btn-invisible').querySelector('.invisible-label').textContent = settings.invisible ? t('Invisible') : t('Visible');
  const iconSlot = $('btn-invisible').querySelector('.invisible-icon');
  iconSlot.innerHTML = icon(settings.invisible ? 'eyeOff' : 'eye', 16);
  $('btn-invisible').title = settings.invisible
    ? t('Hidden from screen sharing, screenshots and recordings')
    : t('Visible to screen sharing');
}

function selectSource(source) {
  app.source = source;
  if (source === 'slides') T.trackScreen('slides');
  if (app.overlay && app.overlaySidebar) {
    app.overlaySidebar = false;
    updateLayout();
  }
  renderAll();
  if (source === 'script') focusEditor();
}

function focusEditor() {
  requestAnimationFrame(() => (mode() === 'cards' ? cardEditor.focus() : editor.focus()));
}

// =============================================================================
// LAYOUT
// =============================================================================

function updateLayout() {
  const home = $('screen-home');
  app.overlay = window.innerWidth < 720;
  home.classList.toggle('is-overlay', app.overlay);

  const open = app.overlay ? app.overlaySidebar : app.sidebarOpen;
  home.classList.toggle('is-sidebar-collapsed', !open);
  $('sidebar-scrim').hidden = !(app.overlay && open);

  // Languages with longer words have room for the words or the icons.
  const modes = $('mode-switch');
  modes.classList.remove('is-tight');
  modes.classList.toggle('is-tight', modes.scrollWidth > modes.clientWidth);
}

function toggleSidebar(force) {
  const isOpen = app.overlay ? app.overlaySidebar : app.sidebarOpen;
  const opening = typeof force === 'boolean' ? force : !isOpen;
  if (opening === isOpen) return;
  if (opening) T.trackClick('saved_notes', 'home');
  if (app.overlay) app.overlaySidebar = opening;
  else {
    app.sidebarOpen = opening;
    void T.setStored('ui_sidebar_open', app.sidebarOpen);
  }
  updateLayout();
}

// =============================================================================
// MENU
// =============================================================================

function openHelp(page = 'home') {
  T.trackClick('help', page);
  void native.refreshAIAvailability();
  openHelpSheet({
    isMac: T.isMac,
    page,
    onWhatsNew: hasWhatsNew() ? () => {
      T.trackClick('whats_new', 'help');
      showWhatsNew();
    } : null,
    onSupport: () => void emailSupport('CueCard Desktop: a problem', { withProblem: true, withPermissions: true }),
    onFeature: () => void emailSupport('CueCard Desktop: a feature request'),
    onHelpAIFinished: (metrics) => askForAIFeedback({ kind: 'help', metrics }),
  });
}

// =============================================================================
// SUGGESTIONS AI AND CARDS TO REMOVE
// =============================================================================

async function toggleSuggestions() {
  if (app.source !== 'script' || !notes.hasScript()) return;
  if (!suggestions.isActive()) {
    const availability = await native.refreshAIAvailability();
    if (availability.status !== 'available') {
      T.trackClick('suggestions_unavailable', 'home');
      await ui.showAlert({
        title: t('Suggestions AI'),
        message: availability.reason ? t(availability.reason) : t('Suggestions AI needs a Mac with Apple Intelligence, on macOS 26 or later.'),
        actions: [{ id: 'ok', label: 'OK', style: 'preferred' }],
      });
      renderControls();
      return;
    }
    // A deck's script as its cards have it, so the places line up.
    if (mode() === 'cards') {
      const script = cardEditor.getText();
      if (script !== notes.draft('cards').text) notes.setDraft(script, { mode: 'cards' });
    }
  }
  suggestions.toggle();
  renderControls();
}

function startSelectingCards() {
  T.trackClick('select_cards', 'home');
  suggestions.end();
  cardEditor.setSelecting(true);
}

/** Select Cards' bar: Select All, how many, and Done. Remove is in the title
 *  bar, beside the menu. */
function renderCardSelection({ selecting, count, total }) {
  const bar = $('select-bar');
  bar.hidden = !selecting;
  $('format-bar').classList.toggle('is-disabled', selecting);
  renderToolbar();
  if (!selecting) {
    renderControls();
    return;
  }
  $('select-count').textContent = count ? t('%lld Selected', count) : t('Select Cards');
  $('btn-select-all').textContent = count === total && total > 0 ? t('Deselect All') : t('Select All');
  $('btn-remove-cards').disabled = count === 0;
  renderControls();
}

async function removeSelectedCards() {
  const count = cardEditor.pickedCount();
  if (!count) return;
  const sure = await ui.confirmAction({
    title: t('Remove %lld Cards?', count),
    message: t("They're taken out of the deck. Save the deck to keep the change."),
    confirmLabel: t('Remove'),
    destructive: true,
  });
  T.trackClick(sure ? 'remove_cards' : 'remove_cards_cancel', 'home', { count });
  if (sure) cardEditor.removePicked();
}

function openMenu() {
  T.trackClick('editor_menu', 'home');
  const note = notes.currentNote();
  const items = [];

  if (app.source === 'script') {
    const isCards = mode() === 'cards';
    items.push(
      { label: t('Save'), icon: 'save', shortcut: 'mod+s', disabled: !notes.hasUnsavedChanges(), onSelect: () => saveScript('save_note_menu') },
      { label: t('Duplicate'), icon: 'duplicate', shortcut: 'mod+shift+s', disabled: !note || !notes.hasScript(), onSelect: duplicateOpenScript },
      { label: t('Version History'), icon: 'history', disabled: !note || notes.versionCount(note.id) < 2, onSelect: () => openVersions() },
      { divider: true },
      { label: isCards ? t('New Deck') : t('New Script'), icon: 'compose', shortcut: 'mod+n', onSelect: newScript },
      { label: t('Rename…'), icon: 'pencil', disabled: !note, onSelect: () => note && renameScript(note.id) },
      { label: isCards ? t('Create New Card') : t('Add Anchor'), icon: isCards ? 'plus' : 'anchor', onSelect: () => (isCards ? cardEditor.addCard() : insertFormat('anchor')) },
      ...(isCards ? [{ label: t('Select Cards'), icon: 'checklist', disabled: !notes.hasScript(), onSelect: startSelectingCards }] : []),
      ...(isCards && undoableMove() && !suggestions.isActive() && !cardEditor.isSelecting()
        ? [{ label: t('Undo Move'), icon: 'undo', onSelect: undoMove }]
        : []),
      { label: t('Add Image…'), icon: 'photo', onSelect: pickImages },
      { label: takesLabel(app.takeCounts[openTakesId()] || 0), icon: 'takes', onSelect: () => openTakes(openTakesId()) },
      { divider: true },
      { label: t('Import File…'), icon: 'docDown', onSelect: importScript },
      { label: t('Share…'), icon: 'share', disabled: !notes.hasScript(), onSelect: () => void shareScript(notes.currentNote()?.title, notes.draft().text, $('btn-menu'), 'home') },
      { label: t('Export to File…'), icon: 'docUp', disabled: !notes.hasScript(), onSelect: exportScript },
      { label: t('Copy Text'), icon: 'copy', disabled: !notes.hasScript(), onSelect: () => copyText(notes.draft().text) }
    );
    if (note && notes.hasUnsavedChanges()) {
      items.push({ divider: true }, { label: t('Discard Changes'), icon: 'restart', destructive: true, onSelect: revertScript });
    }
  } else {
    items.push(
      { label: t('Refresh Notes'), icon: 'refresh', disabled: !canRefreshSlides(), onSelect: refreshSlides },
      { label: t('Get the Extension'), icon: 'puzzle', onSelect: () => T.openUrl(LINKS.extension) }
    );
  }

  items.push({ divider: true });
  if (app.update) {
    items.push({ label: t('Update to %@', app.update.version), icon: 'update', onSelect: runUpdate });
  }
  items.push(
    { label: t('Keyboard Shortcuts'), icon: 'keyboard', onSelect: () => openShortcuts() },
    { divider: true },
    { label: t('Visit Website'), icon: 'globe', onSelect: () => T.openUrl(LINKS.site) },
    { label: t('Contact Support'), icon: 'mail', onSelect: () => void emailSupport('CueCard Desktop', { withProblem: true, withPermissions: true }) }
  );

  ui.showMenu($('btn-menu'), items);
}

/** Whose takes the open script's are: its own, or the draft's. */
const openTakesId = (m = mode()) => notes.draft(m).noteId || draftTakesId(m);

/** A script's takes, or every one's when `id` is null. */
function openTakes(id) {
  openTakesSheet({ scriptId: id, onClose: () => void refreshTakeCounts() });
}

/** How many takes each script has, for the library and the editor's menu. */
async function refreshTakeCounts() {
  app.takeCounts = await T.takes.counts();
  scheduleRender();
}

/** What the format buttons and their shortcuts do, in whichever editor is in use. */
function insertFormat(kind) {
  if (app.source !== 'script') return;
  const target = activeEditor();
  if (!target) return;
  if (kind === 'card') {
    if (mode() !== 'cards') return;
    T.trackClick('split_card', 'home');
    cardEditor.splitCard();
    return;
  }
  if (kind === 'undo') {
    T.trackClick('undo_typing', 'home');
    target.undo();
    return;
  }
  if (kind !== 'image') T.trackClick(kind === 'cue' ? 'insert_cue' : kind === 'anchor' ? 'insert_anchor' : `format_${kind}`, 'home');
  if (kind === 'image') {
    void pickImages();
    return;
  }
  if (kind === 'cue') target.insertCue();
  else if (kind === 'anchor') {
    if (mode() === 'cards') return;
    target.insertAnchor();
  } else target.toggleEmphasis(kind);
}

// =============================================================================
// SETTINGS
// =============================================================================

let closeSettingsSheet = null;

/** The groups of settings, in the order Show All Settings lists them. */
const SETTINGS_GROUPS = [
  'storage', 'appearance', 'teleprompter-editor', 'cards-editor', 'teleprompter-reading', 'mirroring',
  'cards-reading', 'camera', 'audio', 'window', 'slides', 'apps',
];

/** Each screen's own groups, which are all it shows until Show All Settings.
 *  The camera's and the recorder's, from their own gear, are only theirs. */
const ownSettingsGroups = (page) => ({
  home: ['storage', 'appearance', `${mode()}-editor`, 'window', 'slides', 'apps'],
  teleprompter: ['teleprompter-reading', 'mirroring', 'window'],
  cards: ['cards-reading', 'window'],
  camera: ['camera'],
  audio: ['audio'],
}[page] || []);

/** The page of settings showing: a screen's, the camera's or the recorder's. */
let settingsPage = 'home';
/** Every screen's settings are shown. Not kept: Settings opens with only its
 *  own screen's each time. */
let showsAllSettings = false;

/** Settings for `page`, as the readers and the recorder's gear open them. */
const openSettingsAt = (page, onClose) => openSettings(page, onClose);

/** The screen showing under Settings. */
const currentScreen = () => (prompter.isOpen() ? 'teleprompter' : cardsViewer.isOpen() ? 'cards' : 'home');

function openSettings(page = currentScreen(), onClose = null) {
  settingsOrigin = currentScreen();
  if (page !== 'shortcuts') settingsPage = page;
  showsAllSettings = false;
  arrangeSettings();
  syncSettings();
  void fillDeviceChoices();
  renderNotices();
  showSettingsPage(page);
  if (!closeSettingsSheet) {
    closeSettingsSheet = ui.openSheet($('sheet-settings'), {
      onClose: () => {
        closeSettingsSheet = null;
        onClose?.();
      },
    });
  }
  T.trackScreen(page === 'home' || page === 'shortcuts' ? 'settings' : `${page}_settings`);
}

/** From the title bar, or from the teleprompter or cards as they're read. */
function openShortcuts(screen = 'home', onClose = null) {
  T.trackClick('keyboard_shortcuts', screen);
  openSettings('shortcuts', onClose);
}

function showSettingsPage(page) {
  const isShortcuts = page === 'shortcuts';
  $('page-settings').hidden = isShortcuts;
  $('page-shortcuts').hidden = !isShortcuts;
  $('sheet-title').textContent = isShortcuts ? t('Keyboard Shortcuts') : t('Settings');
  $('btn-tips').hidden = isShortcuts;
  $('btn-help').hidden = isShortcuts;
  // Only ever the sheet's own scroller. `scrollIntoView` would scroll the whole
  // window too while the sheet is still below it, and take the camera with it.
  $('sheet-settings').querySelector('.sheet-body').scrollTop = 0;
}

/** Put the page's own groups first, then what every page has, then the rest,
 *  as the phone app does. A group away from its screen is named for it. */
function arrangeSettings() {
  const page = $('page-settings');
  const own = ownSettingsGroups(settingsPage);
  const isRecorder = settingsPage === 'camera' || settingsPage === 'audio';
  const others = SETTINGS_GROUPS.filter((group) => !own.includes(group));
  const section = (group) => $(`settings-${group}`);

  // The theme is under Appearance in the library, and on a reader's own page
  // comes after its first group.
  const themeHost = settingsPage === 'home' ? section('appearance') : section('theme');
  themeHost.querySelector('.cells').prepend($('btn-theme'));
  section('theme').hidden = settingsPage === 'home' || isRecorder;

  const order = [$('settings-notice'), $('row-update')];
  own.forEach((group, index) => {
    order.push(section(group));
    if (index === 0) order.push(section('theme'));
  });
  order.push(section('about'), section('show-all'), ...others.map(section), section('reset'), $('settings-version'));
  order.forEach((el) => page.append(el));

  own.forEach((group) => (section(group).hidden = false));
  others.forEach((group) => (section(group).hidden = !showsAllSettings));
  section('about').hidden = isRecorder;
  section('show-all').hidden = isRecorder;
  section('reset').hidden = isRecorder;
  $('settings-version').hidden = isRecorder;
  $('show-all-label').textContent = showsAllSettings ? t('Hide All Settings') : t('Show All Settings');

  page.querySelectorAll('[data-own-title]').forEach((title) => {
    const isOwn = own.some((group) => section(group).contains(title));
    title.textContent = t(isOwn ? title.dataset.ownTitle : title.dataset.allTitle);
  });
  // Play and pause only do anything for the camera in the teleprompter.
  $('row-camera-sync').hidden = settingsOrigin === 'cards';
}

/** The groups whose exact figures are shown. */
const shownAdvanced = new Set();

function toggleAdvanced(group) {
  const showing = !shownAdvanced.has(group);
  T.trackClick(showing ? 'show_advanced' : 'hide_advanced', 'settings', { group });
  // Leave the field being typed in first, so its figure is committed.
  document.activeElement?.blur?.();
  if (showing) shownAdvanced.add(group);
  else shownAdvanced.delete(group);
  void T.setStored('settings_advanced_groups', [...shownAdvanced]);
  syncSettings();
}

/** The Storage Folder row: choose one, or a menu for the one there is. */
function onStorageRow() {
  if (!app.folder.chosen) {
    void chooseFolder().then(syncSettings);
    return;
  }
  ui.showMenu($('btn-storage'), [
    { label: t('Change Folder'), icon: 'folder', onSelect: () => void chooseFolder().then(syncSettings) },
    { label: t('Stop Using Folder'), icon: 'folderMinus', onSelect: () => void stopUsingFolder().then(syncSettings) },
  ]);
}

/** Share a link to CueCard. */
function shareApp() {
  T.trackClick('share_app', 'settings');
  void shareText(t('Check out %@', T.isMac ? LINKS.appStore : LINKS.site), $('btn-share-app'));
}

/** The Mac app's reviews are on the App Store. The Windows app isn't in a
 *  store, so there it's the project's page. */
function rateApp() {
  T.trackClick('rate_app', 'settings');
  void T.openUrl(T.isMac ? LINKS.review : LINKS.source);
}

/** Shares set by dragging, logged once the slider is let go of. */
const PERCENT_SLIDERS = [['text-visibility', 'textVisibility'], ['camera-visibility', 'cameraVisibility']];

function buildSettingsControls() {
  document.querySelectorAll('[data-size]').forEach((host) => {
    const key = host.dataset.size;
    const presets = key.toLowerCase().includes('editor') ? EDITOR_SIZE_PRESETS : VIEWER_SIZE_PRESETS;
    host.innerHTML = presets
      .map((preset) => `<button class="segment" data-value="${preset.value}" title="${preset.value} pt">${preset.label}</button>`)
      .join('');
    host.addEventListener('click', (event) => {
      const segment = event.target.closest('.segment');
      if (segment) void setSetting(key, Number(segment.dataset.value));
    });
  });

  document.querySelectorAll('[data-toggle]').forEach((input) => {
    input.addEventListener('change', () => setSetting(input.dataset.toggle, input.checked));
  });

  // The keys that change a setting, after its line on what it does.
  document.querySelectorAll('[data-keys]').forEach((host) => {
    host.innerHTML = host.dataset.keys
      .split(',')
      .map((spec) => `<kbd>${ui.escapeHtml(ui.formatShortcut(spec))}</kbd>`)
      .join('');
  });

  document.querySelectorAll('[data-number]').forEach((input) => {
    const key = input.dataset.number;
    const range = key.toLowerCase().includes('editor') ? EDITOR_SIZE_RANGE : VIEWER_SIZE_RANGE;
    input.addEventListener('blur', () => commitNumberField(input, key, range));
    input.addEventListener('keydown', (e) => e.key === 'Enter' && input.blur());
  });

  // Recording: the devices are filled in as Settings opens.
  const segments = (id, key, options, parse = String) => {
    $(id).innerHTML = options.map(([value, label]) => `<button class="segment" data-value="${value}">${ui.escapeHtml(label)}</button>`).join('');
    $(id).addEventListener('click', (event) => {
      const segment = event.target.closest('.segment');
      if (segment) void setSetting(key, parse(segment.dataset.value));
    });
  };
  segments('seg-resolution', 'videoResolution', VIDEO_RESOLUTIONS.map((r) => [r, RESOLUTION_NAMES[r].replace(' HD', '')]), Number);
  segments('seg-audio-quality', 'audioQuality', AUDIO_QUALITIES.map((q) => [q, QUALITY_NAMES[q]]));
  segments('seg-codec', 'videoCodec', VIDEO_CODECS.map((c) => [c, CODEC_NAMES[c]]));
  $('row-codec').hidden = offeredCodecs().length < 2;
  $('select-frame-rate').addEventListener('change', (e) => setSetting('videoFrameRate', Number(e.target.value)));
  $('select-camera').addEventListener('change', (e) => setSetting('cameraId', e.target.value));
  document.querySelectorAll('[data-device="microphone"]').forEach((select) => {
    select.addEventListener('change', () => setSetting('microphoneId', select.value));
  });
  for (const [id, key] of PERCENT_SLIDERS) {
    const slider = $(`slider-${id}`);
    slider.addEventListener('input', () => {
      $(`${id}-value`).textContent = `${slider.value}%`;
      void setSetting(key, Number(slider.value) / 100, { track: false });
    });
    slider.addEventListener('change', () => T.trackSetting(key, slider.value));
  }
  $('btn-all-takes').addEventListener('click', () => {
    T.trackClick('all_takes', 'settings');
    openTakes(null);
  });

  const split = $('select-card-split');
  split.innerHTML = CARD_SPLITS.map((value) => `<option value="${value}">${CARD_SPLIT_NAMES[value]}</option>`).join('');
  split.addEventListener('change', () => setSetting('cardsSplit', split.value));

  $('btn-theme').addEventListener('click', () => openThemeSheet({ from: 'settings' }));

  const languages = $('select-language');
  languages.innerHTML = [{ id: '', name: t('System') }, ...LANGUAGES]
    .map((l) => `<option value="${l.id}">${ui.escapeHtml(l.name)}</option>`).join('');
  languages.value = chosenLanguage;
  languages.addEventListener('change', async () => {
    T.trackSetting('language', languages.value || 'system');
    // The window starts again, with what's being written kept.
    await notes.flushDraft();
    chooseLanguage(languages.value);
  });
  $('btn-report-translation').hidden = language === 'en';
  $('btn-report-translation').addEventListener('click', () => {
    T.trackClick('report_translation', 'settings');
    void emailSupport(`CueCard Translation Mistake (${language})`, {
      body: t('Where in the app:\n\nWhat it says:\n\nWhat it should say:\n'),
    });
  });

  $('btn-storage').addEventListener('click', onStorageRow);
  $('btn-share-app').addEventListener('click', shareApp);
  $('btn-rate').addEventListener('click', rateApp);
  if (!T.isMac) $('btn-rate').querySelector('.cell-title').textContent = t('Star on GitHub');
  $('btn-show-all').addEventListener('click', () => {
    T.trackClick(showsAllSettings ? 'settings_hide_all' : 'settings_show_all', 'settings');
    showsAllSettings = !showsAllSettings;
    arrangeSettings();
    syncSettings();
  });
  document.querySelectorAll('[data-advanced-toggle]').forEach((button) => {
    button.addEventListener('click', () => toggleAdvanced(button.dataset.advancedToggle));
  });

  // Margins are set over the reader itself. Away from it there's nothing to
  // measure, so the row says where to go instead.
  document.querySelectorAll('[data-margins]').forEach((row) => {
    row.addEventListener('click', () => {
      const reader = row.dataset.margins;
      if (settingsOrigin !== reader) return;
      T.trackClick(reader === 'cards' ? 'settings_cards_margins' : 'settings_margins', 'settings');
      closeSettingsSheet?.();
      requestAnimationFrame(() => (reader === 'cards' ? cardsViewer : prompter).openRuler());
    });
  });
}

/** The Margins rows: a way to the ruler from the reader they're for. */
function syncMarginRows() {
  document.querySelectorAll('[data-margins]').forEach((row) => {
    const isCards = row.dataset.margins === 'cards';
    const here = settingsOrigin === row.dataset.margins;
    row.disabled = !here;
    row.classList.toggle('is-action', here);
    row.querySelector('.cell-accessory').hidden = !here;
    row.querySelector('[data-role="margins-detail"]').textContent = here
      ? isCards ? t('Set how much of the window cards use.') : t('Set how much of the window the script uses.')
      : isCards
        ? t('Open a deck, then its settings, to set how much of the window cards use.')
        : t('Open the teleprompter, then its settings, to set how much of the window it uses.');
  });
}

/** The cameras and microphones to choose from, by name once they've been allowed. */
async function fillDeviceChoices() {
  const { cameras, microphones } = await mediaDevices();
  const fill = (kind, devices, chosen) => document.querySelectorAll(`[data-device="${kind}"]`).forEach((select) => {
    const options = [{ id: '', name: t('System Default') }, ...devices];
    // One chosen before but not plugged in now stays chosen, by its old place.
    if (chosen && !devices.some((d) => d.id === chosen)) options.push({ id: chosen, name: t('Not Connected') });
    select.innerHTML = options.map((d) => `<option value="${ui.escapeAttribute(d.id)}">${ui.escapeHtml(d.name)}</option>`).join('');
    select.value = chosen;
  });
  fill('camera', cameras, settings.cameraId);
  fill('microphone', microphones, settings.microphoneId);
}

/** What the camera that's on is giving, and the frame rates to choose from:
 *  those it can do, or the usual ones while it's off. */
function syncCameraRows() {
  const live = liveCamera();
  const line = $('camera-live');
  line.hidden = !live;
  if (live) line.textContent = [live.height >= 2160 ? '4K' : `${live.height}p`, t('%lld fps', live.frameRate)].join(' · ');

  const rates = VIDEO_FRAME_RATES.filter((rate) => rate <= (live?.maxFrameRate || 60) || rate === settings.videoFrameRate);
  $('select-frame-rate').innerHTML = rates.map((rate) => `<option value="${rate}">${t('%lld fps', rate)}</option>`).join('');
  $('select-frame-rate').value = String(settings.videoFrameRate);
}

function syncSettings() {
  $('field-speed').value = String(settings.linesPerMinute);
  $('slider-opacity').value = String(settings.opacity);
  $('opacity-value').textContent = `${settings.opacity}%`;
  $('toggle-invisible').checked = settings.invisible;

  document.querySelectorAll('[data-size]').forEach((host) => {
    host.querySelectorAll('.segment').forEach((el) => {
      el.classList.toggle('is-selected', Number(el.dataset.value) === settings[host.dataset.size]);
    });
    host.title = host.querySelector('.is-selected') ? '' : t('Custom (%@)', settings[host.dataset.size]);
  });
  document.querySelectorAll('[data-toggle]').forEach((input) => {
    input.checked = Boolean(settings[input.dataset.toggle]);
  });
  document.querySelectorAll('[data-number]').forEach((input) => {
    if (document.activeElement !== input) input.value = String(settings[input.dataset.number]);
  });
  $('theme-name').textContent = currentTheme().name;
  $('select-card-split').value = settings.cardsSplit;
  syncMarginRows();
  selectSegment('seg-alignment', settings.textAlignment);
  selectSegment('seg-resolution', String(settings.videoResolution));
  selectSegment('seg-audio-quality', settings.audioQuality);
  for (const [id, key] of PERCENT_SLIDERS) {
    const percent = Math.round(settings[key] * 100);
    $(`slider-${id}`).value = String(percent);
    $(`${id}-value`).textContent = `${percent}%`;
  }
  selectSegment('seg-codec', settings.videoCodec);
  $('audio-quality-detail').textContent = QUALITY_DETAILS[settings.audioQuality];
  document.querySelectorAll('[data-device]').forEach((select) => {
    if (select.options.length) select.value = settings[select.dataset.device === 'camera' ? 'cameraId' : 'microphoneId'];
  });
  syncCameraRows();

  $('storage-value').textContent = !app.folder.chosen ? t('None') : app.folder.reachable ? app.folder.name : t("Can't Be Reached");
  document.querySelectorAll('[data-advanced]').forEach((fields) => {
    fields.hidden = !shownAdvanced.has(fields.dataset.advanced);
  });
  document.querySelectorAll('[data-advanced-toggle]').forEach((button) => {
    button.firstElementChild.textContent = shownAdvanced.has(button.dataset.advancedToggle) ? t('Hide Advanced') : t('Show Advanced');
  });
  $('btn-reset').disabled = !canResetSettings();

  $('slides-settings-status').textContent = app.slides.connected
    ? t("Connected. The notes for the slide you're on.")
    : t("The notes for the slide you're on.");
  $('btn-slides-connect').hidden = app.slides.connected;

  void T.appVersion().then((version) => {
    $('settings-version').textContent = `CueCard ${version}`;
  });
  syncUpdateRow();
}

function selectSegment(id, value) {
  $(id).querySelectorAll('.segment').forEach((el) => {
    el.classList.toggle('is-selected', el.dataset.value === value);
  });
}

/** The theme's font changes how long each line is. */
const THEME_KEYS = ['theme', 'themeId', 'customThemes'];
const PROMPTER_KEYS = new Set([
  'fontSize', 'textAlignment', 'mirrorsText', 'flipsTextVertically', 'showsReadingGuide',
  'timerStyle', 'timerMinutes', 'timerSeconds', 'showsTimer', 'scriptMargin', 'scriptTopMargin', 'scriptBottomMargin',
  'textVisibility', 'cameraVisibility', ...THEME_KEYS, '*',
]);
const CARDS_KEYS = new Set([
  'cardsFontSize', 'cardsTimerStyle', 'cardsTimerMinutes', 'cardsTimerSeconds', 'cardsShowsTimer',
  'cardsMargin', 'cardsTopMargin', 'cardsBottomMargin', 'cameraVisibility', ...THEME_KEYS, '*',
]);

function onSettingChanged(key) {
  // A ruler keeps the reader as it is while its edges are dragged.
  if (PROMPTER_KEYS.has(key) && !prompter.isRulerOpen()) prompter.restyle();
  if (CARDS_KEYS.has(key) && !cardsViewer.isRulerOpen()) cardsViewer.restyle();
  // The script editor's lines are set in the theme's font.
  if (THEME_KEYS.includes(key)) {
    editor.repaint();
    cardEditor.repaint();
  }
  renderControls();
  if (!$('sheet-settings').hidden) syncSettings();
}

function toggleInvisible() {
  void setSetting('invisible', !settings.invisible);
  ui.showToast(settings.invisible ? t('Hidden from screen sharing') : t('Visible to screen sharing'));
}

/** Take what was typed, holding it to what the setting allows. */
function commitNumberField(input, key, range) {
  const typed = parseInt(input.value.replace(/\D/g, ''), 10);
  if (!Number.isNaN(typed)) void setSetting(key, clamp(typed, range));
  input.value = String(settings[key]);
}

const SHORTCUTS_LOCAL = [
  [t('Save'), 'mod+s'],
  [t('Duplicate'), 'mod+shift+s'],
  [t('New script or deck'), 'mod+n'],
  [t('Bold'), 'mod+b'],
  [t('Italic'), 'mod+i'],
  [t('New card at the caret'), 'mod+enter', t('In a card')],
  [t('Teleprompter, Cards or Slides'), ['mod+1', 'mod+2', 'mod+3']],
  [t('Search the library'), 'mod+f'],
  [t('Start'), 'mod+enter'],
  [t('Settings'), 'mod+comma'],
];

const SHORTCUTS_READING = [
  [t('Play or pause'), [t('Space')], 'teleprompter'],
  [t('Restart'), ['R'], 'teleprompter'],
  [t('Move a line'), ['↑', '↓'], 'teleprompter'],
  [t('Anchor before or after'), ['←', '→'], 'teleprompter'],
  [t('Next card'), ['→', t('Space')], 'cards'],
  [t('Previous card'), ['←'], 'cards'],
  [t('Close'), [t('Esc')]],
];

const SHORTCUTS_GLOBAL = [
  [t('Show or hide CueCard'), ['C']],
  [t('Play or pause, or next card'), [t('Space')]],
  [t('Restart'), ['0']],
  [t('Less or more opacity'), ['-', '=']],
  [t('Move the window'), ['←', '→', '↑', '↓']],
];

function buildShortcutLists() {
  const keys = (list) => `<span class="shortcut-keys">${list.map((k) => `<kbd>${ui.escapeHtml(k)}</kbd>`).join('')}</span>`;
  const cell = (label, inner, sub = '') =>
    `<div class="cell"><span class="cell-label"><span class="cell-title">${label}</span>${sub ? `<span class="cell-sub">${sub}</span>` : ''}</span>${inner}</div>`;
  const base = T.isMac ? ['⌃', '⌥'] : ['Ctrl', 'Alt'];

  $('shortcut-list-local').innerHTML = SHORTCUTS_LOCAL.map(([label, spec, sub]) =>
    cell(label, keys((Array.isArray(spec) ? spec : [spec]).map(ui.formatShortcut)), sub)
  ).join('');

  $('shortcut-list-reading').innerHTML = SHORTCUTS_READING.map(([label, list, where]) =>
    cell(label, keys(list), where ? where === 'cards' ? t('In cards') : t('In the teleprompter') : '')
  ).join('');

  $('shortcut-list-global').innerHTML = SHORTCUTS_GLOBAL.map(([label, list]) =>
    cell(label, keys([...base, ...list]))
  ).join('');
}

// =============================================================================
// UPDATES
// =============================================================================

async function startUpdateChecks() {
  await checkForUpdate();
  setInterval(checkForUpdate, 30 * 60 * 1000);
}

async function checkForUpdate() {
  app.update = await T.findUpdate();
  $('menu-badge').hidden = !app.update;
  syncUpdateRow();
}

function syncUpdateRow() {
  $('row-update').hidden = !app.update;
  if (app.update) $('update-version').textContent = t('Version %@', app.update.version);
}

async function runUpdate() {
  if (!app.update) return;
  const button = $('btn-update');
  button.disabled = true;
  button.textContent = t('Downloading…');
  ui.showToast(t('Downloading update…'));
  try {
    await T.installUpdate(app.update, (progress) => {
      button.textContent = `${Math.round(progress * 100)}%`;
    });
  } catch (error) {
    button.disabled = false;
    button.textContent = t('Update');
    recordProblem('Installing an update', error);
    await ui.showError(t('The update could not be installed.'));
    console.error(error);
  }
}

// =============================================================================
// WIRING
// =============================================================================

function wireHome() {
  $('btn-sidebar').addEventListener('click', () => toggleSidebar());
  $('sidebar-scrim').addEventListener('click', () => toggleSidebar(false));
  $('btn-connect-slides').addEventListener('click', connectSlides);
  $('btn-slides-connect').addEventListener('click', connectSlides);
  $('btn-refresh-slides').addEventListener('click', refreshSlides);
  $('link-extension').addEventListener('click', (e) => {
    e.preventDefault();
    void T.openUrl(LINKS.extension);
  });
  $('link-extension-2').addEventListener('click', () => T.openUrl(LINKS.extension));
  $('btn-copy-api-token').addEventListener('click', copyApiToken);
  $('link-api-guide').addEventListener('click', () => T.openUrl(LINKS.apiGuide));

  $('title-main').addEventListener('click', () => {
    T.trackClick('rename_note', 'home');
    void onTitleClick();
  });
  $('title-sub').addEventListener('click', () => {
    T.trackClick('version_history_footer', 'home');
    openVersions();
  });
  $('btn-save').addEventListener('click', () => saveScript('save_note_top'));

  $('btn-invisible').addEventListener('click', toggleInvisible);
  $('btn-menu').addEventListener('click', openMenu);
  $('btn-shortcuts').addEventListener('click', () => openShortcuts('home'));
  $('mode-switch').querySelector('[data-value="teleprompter"]').title = `${t('Teleprompter')} (${ui.formatShortcut('mod+1')})`;
  $('mode-switch').querySelector('[data-value="cards"]').title = `${t('Cards')} (${ui.formatShortcut('mod+2')})`;
  $('btn-settings').title = `${t('Settings')} (${ui.formatShortcut('mod+comma')})`;
  $('btn-settings').addEventListener('click', () => {
    T.trackClick('settings', 'home');
    openSettings();
  });
  $('btn-close').addEventListener('click', closeApp);

  $('btn-play').addEventListener('click', () => start());
  $('btn-suggest').addEventListener('click', () => void toggleSuggestions());
  $('btn-select-all').addEventListener('click', () => {
    T.trackClick('select_all_cards', 'home');
    cardEditor.selectAll();
  });
  $('btn-remove-cards').addEventListener('click', () => void removeSelectedCards());
  $('btn-select-done').addEventListener('click', () => {
    T.trackClick('select_cards_done', 'home');
    cardEditor.setSelecting(false);
  });
  $('btn-sample').addEventListener('click', () => {
    notes.addSampleText();
    syncEditors();
    editor.reset();
    T.trackClick('add_sample_text', 'home');
  });

  $('btn-set-timer').addEventListener('click', () => {
    T.trackClick('set_timer', 'home');
    openTimerSheet(app.source === 'slides' ? 'teleprompter' : mode());
  });

  // The format buttons keep the editor's selection: a mousedown would take
  // focus from it first.
  $('format-bar').addEventListener('mousedown', (event) => event.preventDefault());
  $('format-bar').addEventListener('click', (event) => {
    const button = event.target.closest('[data-format]');
    if (button) insertFormat(button.dataset.format);
  });
  $('format-bar').querySelector('[data-format="bold"]').title = `${t('Bold')} (${ui.formatShortcut('mod+b')})`;
  $('format-bar').querySelector('[data-format="card"]').title = `${t('Add Card')} (${ui.formatShortcut('mod+enter')})`;
  $('format-bar').querySelector('[data-format="italic"]').title = `${t('Italic')} (${ui.formatShortcut('mod+i')})`;
  $('format-bar').querySelector('[data-format="undo"]').title = `${t('Undo Typing')} (${ui.formatShortcut('mod+z')})`;
}

function wireSettingsSheet() {
  buildShortcutLists();
  buildSettingsControls();

  $('btn-sheet-done').addEventListener('click', () => {
    T.trackClick('done', 'settings');
    closeSettingsSheet?.();
  });

  const speed = $('field-speed');
  speed.addEventListener('blur', () => commitNumberField(speed, 'linesPerMinute', LPM_RANGE));
  speed.addEventListener('keydown', (e) => e.key === 'Enter' && speed.blur());

  $('seg-alignment').addEventListener('click', (event) => {
    const segment = event.target.closest('.segment');
    if (segment) void setSetting('textAlignment', segment.dataset.value);
  });

  $('toggle-invisible').addEventListener('change', (e) => setSetting('invisible', e.target.checked));

  const opacity = $('slider-opacity');
  opacity.addEventListener('input', () => {
    $('opacity-value').textContent = `${opacity.value}%`;
    void setSetting('opacity', Number(opacity.value), { track: false });
  });
  opacity.addEventListener('change', () => T.trackSetting('opacity', opacity.value));

  $('btn-update').addEventListener('click', runUpdate);
  $('btn-help').addEventListener('click', () => openHelp(settingsOrigin === 'home' ? 'settings' : settingsOrigin));
  // Tips shows the tips of the screen whose gear opened Settings, and only
  // that screen's: each screen keeps its own.
  $('btn-tips').addEventListener('click', () => {
    T.trackClick('settings_tips', 'settings');
    const origin = settingsOrigin;
    closeSettingsSheet?.();
    tips.replay(origin, currentTips(origin));
  });
  void T.getStored('settings_advanced_groups').then((groups) => {
    if (Array.isArray(groups)) groups.forEach((group) => shownAdvanced.add(group));
  });
  $('btn-reset').addEventListener('click', async () => {
    T.trackClick('reset_to_defaults', 'settings');
    const sure = await ui.confirmAction({
      title: t('Reset to Defaults'),
      message: t('Every setting goes back to what it ships as. Your scripts are left alone.'),
      confirmLabel: t('Reset'),
      destructive: true,
    });
    if (!sure) return;
    await resetSettings();
    syncSettings();
    renderControls();
  });
}

/** Whether a key press belongs to a field other than the script, like search. */
const isTypingElsewhere = (event) => {
  const target = event.target;
  if (!(target instanceof HTMLElement)) return false;
  if (target.closest('.editor')) return false;
  return target.matches('input, textarea, [contenteditable="true"]');
};

function wireKeyboard() {
  window.addEventListener('keydown', (event) => {
    if (event.defaultPrevented) return;
    if (prompter.isOpen() || cardsViewer.isOpen()) return;
    if (document.querySelector('.alert-layer, .menu-layer, .welcome, .whats-new-layer')) return;

    const on = (spec) => ui.matchesShortcut(event, spec);
    const sheetOpen = ui.isSheetOpen();

    if (on('mod+comma')) {
      event.preventDefault();
      if (!sheetOpen) openSettings();
      return;
    }
    if (sheetOpen) return;

    if (on('mod+shift+s')) {
      event.preventDefault();
      if (app.source === 'script') void duplicateOpenScript();
    } else if (on('mod+s')) {
      event.preventDefault();
      void saveScript();
    } else if (on('mod+n')) {
      event.preventDefault();
      void newScript();
    } else if (on('mod+f')) {
      event.preventDefault();
      toggleSidebar(true);
      library.focusSearch();
    } else if (on('mod+1') || on('mod+2') || on('mod+3')) {
      event.preventDefault();
      void switchMode(on('mod+1') ? 'teleprompter' : on('mod+2') ? 'cards' : 'slides');
    } else if (on('mod+enter')) {
      event.preventDefault();
      start();
    } else if ((on('mod+b') || on('mod+i')) && !isTypingElsewhere(event)) {
      event.preventDefault();
      insertFormat(on('mod+b') ? 'bold' : 'italic');
    }
  });
}

function listenToBackend() {
  if (!T.listen) return;

  void T.listen('slide-update', (event) => onSlideUpdate(event.payload));
  void T.listen('slide-clear', onSlideClear);

  // The one sign-in the app has: read access to the deck.
  void T.listen('slides-authorized', () => {
    app.slides.connected = true;
    selectSource('slides');
    if (!$('sheet-settings').hidden) syncSettings();
  });

  void T.listen('shortcut-triggered', (event) => onGlobalShortcut(event.payload));
}

async function onGlobalShortcut(action) {
  const win = T.currentWindow();
  if (!win) return;

  switch (action) {
    case 'toggle-visibility':
      (await win.isVisible()) ? await win.hide() : await win.show();
      break;
    case 'opacity-down':
      void setSetting('opacity', clamp(settings.opacity - 10, OPACITY_RANGE));
      break;
    case 'opacity-up':
      void setSetting('opacity', clamp(settings.opacity + 10, OPACITY_RANGE));
      break;
    case 'timer-toggle':
      if (prompter.isOpen()) prompter.togglePlay();
      else if (cardsViewer.isOpen()) cardsViewer.next();
      else start({ play: true });
      break;
    case 'timer-reset':
      if (prompter.isOpen()) prompter.restart();
      else if (cardsViewer.isOpen()) cardsViewer.restart();
      break;
    case 'move-left':
    case 'move-right':
    case 'move-up':
    case 'move-down': {
      const position = await win.outerPosition();
      const dx = action === 'move-left' ? -50 : action === 'move-right' ? 50 : 0;
      const dy = action === 'move-up' ? -50 : action === 'move-down' ? 50 : 0;
      await win.setPosition({ x: position.x + dx, y: position.y + dy, type: 'Physical' });
      break;
    }
    default:
      break;
  }
}

window.addEventListener('DOMContentLoaded', boot);
