/**
 * The library, in the sidebar: every script or deck of the mode chosen at the
 * top, filed in collections, searched, sorted, and in sections by when they
 * were edited — as the phone app's library lists them.
 */

import { locale, t } from './i18n.js';
import { icon } from './icons.js';
import { compareRanks, createSearch, createSearchIndex, snippet, splitWords } from './search.js';
import * as notes from './notes.js';
import { cards as cardsOf, plainText } from './parser.js';
import { takesLabel } from './takes.js';
import { getStored, setStored, trackClick } from './tauri.js';
import * as ui from './ui.js';

const esc = ui.escapeHtml;

export const SORTS = [
  { id: 'edited', label: t('Date Edited') },
  { id: 'created', label: t('Date Created') },
  { id: 'title', label: t('Title') },
];

/** Each collection's colour, by the order the collections were made in, so it
 *  stays the same as more are made. */
const COLLECTION_COLORS = ['blue', 'purple', 'pink', 'red', 'green', 'yellow'];
const collectionColor = (name) => {
  const index = notes.state.collections.findIndex((c) => c.localeCompare(name, undefined, { sensitivity: 'accent' }) === 0);
  return COLLECTION_COLORS[Math.max(index, 0) % COLLECTION_COLORS.length];
};

// =============================================================================
// DATES
// =============================================================================

const startOfDay = (date) => new Date(date.getFullYear(), date.getMonth(), date.getDate());

function dateGroup(iso, now = new Date()) {
  const days = Math.round((startOfDay(now) - startOfDay(new Date(iso))) / 86_400_000);
  if (days <= 0) return 'today';
  if (days === 1) return 'yesterday';
  if (days < 7) return 'week';
  if (days < 30) return 'month';
  return 'earlier';
}

const GROUP_TITLES = {
  today: t('Today'),
  yesterday: t('Yesterday'),
  week: t('Previous 7 Days'),
  month: t('Previous 30 Days'),
  earlier: t('Earlier'),
};

/** When, as the row in that section says it: a time today, a weekday this
 *  week, a date before that. Yesterday's section says it all. */
function rowDate(iso, group) {
  const date = new Date(iso);
  switch (group) {
    case 'today':
      return date.toLocaleTimeString(locale, { hour: 'numeric', minute: '2-digit' });
    case 'yesterday':
      return '';
    case 'week':
      return date.toLocaleDateString(locale, { weekday: 'long' });
    default:
      return date.toLocaleDateString(locale, { month: 'short', day: 'numeric', year: 'numeric' });
  }
}

/** After this many times the app is opened, the backup warning put away with
 *  Not Now is shown in full again. */
const OPENS_BEFORE_EXPANDING = 5;

/** `text` with the words searched for picked out. */
function pickedOut(text, search) {
  let html = '';
  let at = 0;
  for (const [start, end] of search.matches(splitWords(text))) {
    if (start < at) continue;
    html += `${esc(text.slice(at, start))}<b class="search-match">${esc(text.slice(start, end))}</b>`;
    at = end;
  }
  return html + esc(text.slice(at));
}

const cardCount = (content) => {
  return t('%lld Cards', cardsOf(content).length);
};

// =============================================================================
// THE LIBRARY
// =============================================================================

export function createLibrary(el, handlers) {
  const view = {
    sort: 'edited',
    /** The collection chosen, or empty for All. */
    collection: '',
    query: '',
    /** What the detail pane shows: 'script', or 'slides' for the live deck. */
    source: 'script',
    /** The backup warning is on one line, after Not Now. */
    warningShrunk: false,
    /** A file is being read in. */
    importing: false,
  };
  const searchIndex = createSearchIndex(plainText);
  let warningHtml = '';
  let undoHtml = '';

  async function shrinkWarning(shrunk) {
    view.warningShrunk = shrunk;
    await setStored('library_warning_shrunk', shrunk);
    await setStored('library_warning_opens', 0);
  }

  async function load() {
    const sort = await getStored('library_sort');
    if (SORTS.some((s) => s.id === sort)) view.sort = sort;
    view.collection = (await getStored('library_collection')) || '';
    view.warningShrunk = Boolean(await getStored('library_warning_shrunk'));
    if (view.warningShrunk && !handlers.folderInfo?.().chosen) {
      const opens = ((await getStored('library_warning_opens')) || 0) + 1;
      if (opens >= OPENS_BEFORE_EXPANDING) await shrinkWarning(false);
      else await setStored('library_warning_opens', opens);
    }
  }

  /** The collection shown, or null for All. One deleted since it was chosen is All. */
  const collection = () => (view.collection && notes.hasCollection(view.collection) ? view.collection : null);

  /** The saved notes of the chosen mode, in the chosen collection or under
   *  All, in the chosen order. */
  function shownNotes() {
    const mode = notes.state.mode;
    const chosen = collection();
    const shown = notes.state.saved.filter((note) => note.mode === mode && (!chosen || note.collection === chosen));
    if (view.sort === 'title') return shown.sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }));
    const key = view.sort === 'created' ? 'createdAt' : 'updatedAt';
    return shown.sort((a, b) => (b[key] || '').localeCompare(a[key] || ''));
  }

  /** A new script of the chosen mode that isn't saved yet, if there's one. */
  function showsDraft() {
    const draft = notes.draft();
    const chosen = collection();
    return !draft.noteId && notes.hasScript() && (!chosen || draft.collection === chosen);
  }

  const draftTitle = () => (notes.state.mode === 'cards' ? t('New Deck') : t('New Script'));

  /**
   * What the list shows, a null for the draft: the draft and then the notes in
   * order, or while searching, the ones that match, the best first. Just as
   * good a match, they stay in the chosen order.
   */
  function shownItems(search) {
    const items = [...(showsDraft() ? [null] : []), ...shownNotes()];
    if (search.isEmpty) return items;
    return items
      .map((note) => ({
        note,
        rank: note
          ? searchIndex.rank(note.id, note.title, note.content, search)
          : searchIndex.rank('', draftTitle(), notes.draft().text, search),
      }))
      .filter((item) => item.rank)
      .sort((a, b) => compareRanks(b.rank, a.rank))
      .map((item) => item.note);
  }

  const isCards = () => notes.state.mode === 'cards';

  // ---------------------------------------------------------------------------

  function render({ source, selectedId }) {
    view.source = source;
    renderModeSwitch();
    el.sectionTitle.textContent = isCards() ? t('Decks') : t('Scripts');
    el.search.placeholder = isCards() ? t('Search Decks') : t('Search Scripts');
    renderChips();
    renderWarning();
    renderList({ source, selectedId });
    renderUndo();
    renderFooter();
  }

  /**
   * Says plainly that scripts are only in CueCard until there's a storage
   * folder, and offers to choose one. Not Now shrinks it to a line, but it
   * can't be put away. With a folder that can't be reached, says that.
   */
  function renderWarning() {
    const where = handlers.folderInfo?.() || {};
    const isUnreachable = Boolean(where.chosen && !where.reachable);
    el.warning.hidden = Boolean(where.chosen) && !isUnreachable;
    if (el.warning.hidden) return;
    const isShrunk = view.warningShrunk && !isUnreachable;
    el.warning.classList.toggle('is-shrunk', isShrunk);
    const html = isShrunk
      ? `<button class="backup-line" data-act="choose">
          <span class="note-dot" aria-hidden="true"></span><span>${t('Not Backed Up')}</span><span class="backup-choose">${t('Choose Folder')}</span>
        </button>`
      : `<h3 class="backup-title"><span class="note-dot" aria-hidden="true"></span>${isUnreachable ? t("Storage Folder Can't Be Reached") : t("Your Scripts Aren't Backed Up")}</h3>
        <p class="backup-text">${isUnreachable
          ? t("Your scripts are only kept in CueCard until it's back. Choose it again if it moved.")
          : t('They are only kept inside CueCard. Choose a folder to keep each one as a file too.')}</p>
        <div class="backup-actions">
          <button class="backup-choose" data-act="choose">${isUnreachable ? t('Choose Folder Again') : t('Choose Folder')}</button>
          ${isUnreachable ? '' : `<button class="backup-later" data-act="not-now">${t('Not Now')}</button>`}
        </div>`;
    // Drawn on every key typed, so only when it's changed: the button a click
    // started on has to still be there when it ends.
    if (warningHtml === html) return;
    warningHtml = html;
    el.warning.innerHTML = html;
  }

  /** The script just deleted, and a way to bring it back. */
  function renderUndo() {
    const note = notes.deletedNote();
    const place = note ? handlers.deletedTakesPlace?.() : '';
    const html = !note ? '' : `
      <span class="undo-text">
        <span class="undo-title">${t('%@ deleted', `<span class="undo-name">“${esc(note.title)}”</span>`)}</span>
        ${place ? `<span class="undo-detail">${t('Its takes stay in %@.', esc(place))}</span>` : ''}
      </span>
      <button class="tinted-btn" data-act="undo">${t('Undo')}</button>`;
    if (undoHtml === html) return;
    undoHtml = html;
    el.undo.classList.toggle('is-shown', Boolean(note));
    el.undo.innerHTML = html;
  }

  /** Teleprompter, Cards, or the live deck when that is what's showing. */
  const selectedChoice = () => (view.source === 'slides' ? 'slides' : notes.state.mode);

  function renderModeSwitch() {
    const chosen = selectedChoice();
    el.modeSwitch.querySelectorAll('.segment').forEach((segment) => {
      segment.classList.toggle('is-selected', segment.dataset.value === chosen);
      segment.setAttribute('aria-pressed', String(segment.dataset.value === chosen));
    });
  }

  function renderChips() {
    const mode = notes.state.mode;
    const ofMode = notes.state.saved.filter((note) => note.mode === mode);
    const chosen = collection();
    const chips = [
      chip('', t('All'), ofMode.length, !chosen),
      ...notes.collectionsSorted().map((name) =>
        chip(name, name, ofMode.filter((note) => note.collection === name).length, chosen === name)
      ),
      `<button class="chip is-add" data-role="new-collection" aria-label="${t('New Collection')}" title="${t('New Collection')}">${icon('plus', 13)}</button>`,
    ];
    el.chips.innerHTML = chips.join('');

    function chip(value, title, count, selected) {
      const dot = value ? `<span class="chip-dot" style="background: var(--color-${collectionColor(value)})"></span>` : '';
      return `
        <button class="chip${selected ? ' is-selected' : ''}" data-collection="${ui.escapeAttribute(value)}"
          aria-pressed="${selected}" aria-label="${ui.escapeAttribute(title)}, ${count}">
          ${dot}<span class="chip-title">${esc(title)}</span><span class="chip-count">${count}</span>
        </button>`;
    }
  }

  function renderList({ source, selectedId }) {
    const search = createSearch(view.query);
    const rows = [];
    const draftSelected = source === 'script' && !notes.draft().noteId;
    const titleHtml = (title) => (search.isEmpty ? esc(title) : pickedOut(title, search));
    const previewHtml = (content) =>
      (search.isEmpty ? esc(notes.preview(content)) : pickedOut(snippet(plainText(content), search), search));

    // Searched, or sorted by title, they're one list. Otherwise in sections by
    // when they were edited or made.
    const grouped = search.isEmpty && view.sort !== 'title';
    const now = new Date();
    let lastGroup = null;
    for (const note of shownItems(search)) {
      if (!note) {
        rows.push(rowHtml({
          id: '',
          title: titleHtml(draftTitle()),
          preview: previewHtml(notes.draft().text),
          detail: notes.state.mode === 'cards' ? cardCount(notes.draft().text) : '',
          badge: t('Draft'),
          collectionName: notes.draft().collection,
          selected: draftSelected,
        }));
        continue;
      }
      const stamp = view.sort === 'created' ? note.createdAt : note.updatedAt;
      const group = grouped ? dateGroup(stamp, now) : null;
      if (grouped && group !== lastGroup) {
        rows.push(`<h3 class="library-group">${GROUP_TITLES[group]}</h3>`);
        lastGroup = group;
      }
      const selected = source === 'script' && selectedId === note.id;
      const date = grouped ? rowDate(stamp, group) : rowDate(stamp, 'earlier');
      rows.push(rowHtml({
        id: note.id,
        title: titleHtml(note.title),
        preview: previewHtml(note.content),
        detail: [note.mode === 'cards' ? cardCount(note.content) : '', date].filter(Boolean).join(' · '),
        takes: handlers.takesCount(note.id),
        badge: selected && notes.hasUnsavedChanges() ? t('Unsaved') : null,
        collectionName: collection() ? null : note.collection,
        selected,
      }));
    }

    el.list.innerHTML = rows.join('');

    const empty = !rows.length;
    el.empty.hidden = !empty;
    if (empty) {
      el.empty.innerHTML = !search.isEmpty
        ? `<strong>${t('No Results')}</strong><span>${t(isCards() ? 'Nothing in your decks matches “%@”.' : 'Nothing in your scripts matches “%@”.', esc(view.query.trim()))}</span>`
        : collection()
          ? `<strong>${t('Nothing in “%@”', esc(collection()))}</strong><span>${isCards() ? t('Right-click a deck and choose Add to Collection.') : t('Right-click a script and choose Add to Collection.')}</span>`
          : `<strong>${isCards() ? t('No Decks Yet') : t('No Scripts Yet')}</strong><span>${isCards() ? t('Decks you save show up here.') : t('Scripts you save show up here.')}</span>`;
    }
  }

  /** A row, with its title and preview as markup already. */
  function rowHtml({ id, title, preview, detail, takes = 0, badge, collectionName, selected }) {
    const tag = collectionName
      ? `<span class="row-collection"><span class="chip-dot" style="background: var(--color-${collectionColor(collectionName)})"></span>${esc(collectionName)}</span>`
      : '';
    const takesTag = takes
      ? `<button class="row-takes" data-act="takes" title="${esc(t('Show Takes'))}" aria-label="${esc(takesLabel(takes))}">${icon('takes', 11)}${takes}</button>`
      : '';
    const meta = [detail ? `<span>${esc(detail)}</span>` : '', takesTag, tag].filter(Boolean).join('');
    return `
      <div class="note-row${selected ? ' is-selected' : ''}" data-id="${ui.escapeAttribute(id)}" role="button" tabindex="0"
        aria-current="${selected}">
        <span class="note-text">
          <span class="note-title">${badge ? '<span class="note-dot" aria-hidden="true"></span>' : ''}<span class="note-name">${title}</span></span>
          ${preview ? `<span class="note-preview">${preview}</span>` : ''}
          ${meta || badge ? `<span class="note-meta">${badge ? `<span class="note-badge">${esc(badge)}</span>` : ''}${meta}</span>` : ''}
        </span>
        <button class="icon-btn is-small note-more" data-act="more" aria-label="${t('More')}" title="${t('More')}">${icon('ellipsisPlain', 15)}</button>
      </div>`;
  }

  /** Where the scripts are kept: on this computer, or in the storage folder too. */
  function renderFooter() {
    const where = handlers.folderInfo?.() || {};
    let line;
    let glyph = 'laptop';
    if (!where.chosen) {
      line = notes.state.saved.length ? t('Your scripts stay on this computer.') : t('Scripts stay on this computer.');
    } else if (!where.reachable) {
      glyph = 'folder';
      line = t("Scripts stay on this computer until the folder's back.");
    } else {
      glyph = where.icloud ? 'cloud' : 'folder';
      line = where.icloud
        ? t('Kept in “%@” in iCloud Drive.', esc(where.name))
        : t('Kept in the “%@” folder.', esc(where.name));
      if (where.tooLarge?.length) line += ` ${t('%lld files are too large to read.', where.tooLarge.length)}`;
    }
    el.footer.innerHTML = `${icon(glyph, 12)}<span>${where.chosen ? line : esc(line)}</span>`;
    el.footer.title = where.chosen && where.reachable ? t('Click Storage Folder in Settings to change it.') : '';
  }

  // ---------------------------------------------------------------------------
  // MENUS
  // ---------------------------------------------------------------------------

  function rowMenu(id, anchor, at) {
    if (!id) {
      ui.showMenu(anchor, [
        { label: t('Keep Writing'), icon: 'compose', onSelect: () => handlers.onOpenDraft() },
        { label: t('Add to Collection…'), icon: 'collection', onSelect: () => collectionMenu('', anchor, at) },
        { divider: true },
        { label: t('Discard'), icon: 'trash', destructive: true, onSelect: () => handlers.onDiscardDraft() },
      ], { at });
      return;
    }
    const note = notes.noteById(id);
    if (!note) return;
    ui.showMenu(anchor, [
      { label: t('Open'), icon: 'compose', onSelect: () => handlers.onOpen(id) },
      { label: t('Rename…'), icon: 'pencil', onSelect: () => handlers.onRename(id) },
      { label: t('Duplicate'), icon: 'duplicate', onSelect: () => handlers.onDuplicate(id) },
      { label: t('Add to Collection…'), icon: 'collection', onSelect: () => collectionMenu(id, anchor, at) },
      { label: t('Version History'), icon: 'history', disabled: notes.versionCount(id) < 2, onSelect: () => handlers.onVersions(id) },
      { label: takesLabel(handlers.takesCount(id)), icon: 'takes', onSelect: () => handlers.onTakes(id) },
      { divider: true },
      { label: t('Share…'), icon: 'share', onSelect: () => handlers.onShare(id, anchor) },
      { label: t('Export to File…'), icon: 'docUp', onSelect: () => handlers.onExport(id) },
      { label: t('Copy Text'), icon: 'copy', onSelect: () => handlers.onCopy(id) },
      { divider: true },
      { label: t('Delete'), icon: 'trash', destructive: true, onSelect: () => handlers.onDelete(id) },
    ], { at });
  }

  /** Which collection a note goes in: one of them, a new one, or none. */
  function collectionMenu(id, anchor, at) {
    const current = id ? notes.noteById(id)?.collection : notes.draft().collection;
    const items = [{ header: t('Add to Collection') }];
    for (const name of notes.collectionsSorted()) {
      items.push({
        label: name,
        checked: name === current,
        onSelect: () => {
          trackClick('add_to_collection_choose', 'library');
          void notes.setNoteCollection(id, name);
        },
      });
    }
    items.push({ divider: true }, {
      label: t('New Collection…'),
      icon: 'plus',
      onSelect: async () => {
        trackClick('add_to_collection_new', 'library');
        const name = await handlers.promptCollectionName();
        if (!name) return;
        const made = await notes.createCollection(name);
        if (made) await notes.setNoteCollection(id, made);
      },
    });
    if (current) {
      items.push({
        label: t('Remove from “%@”', current),
        icon: 'xmark',
        onSelect: () => {
          trackClick('remove_from_collection', 'library');
          void notes.setNoteCollection(id, null);
        },
      });
    }
    // The first menu has to be gone before the next one opens.
    requestAnimationFrame(() => ui.showMenu(anchor, items, { at }));
  }

  function chipMenu(name, anchor, at) {
    ui.showMenu(anchor, [
      { label: t('Rename…'), icon: 'pencil', onSelect: () => handlers.onRenameCollection(name) },
      { divider: true },
      { label: t('Delete Collection'), icon: 'trash', destructive: true, onSelect: () => handlers.onDeleteCollection(name) },
    ], { at });
  }

  /** The library's ••• menu. */
  function libraryMenu(anchor) {
    const chosen = collection();
    const items = [
      { header: t('Sort By') },
      ...SORTS.map((sort) => ({
        label: sort.label,
        checked: view.sort === sort.id,
        onSelect: () => {
          trackClick(`library_sort_${sort.id}`, 'library');
          view.sort = sort.id;
          void setStored('library_sort', sort.id);
          handlers.onChange();
        },
      })),
      { divider: true },
      { label: notes.state.mode === 'cards' ? t('New Deck') : t('New Script'), icon: 'compose', shortcut: 'mod+n', onSelect: () => handlers.onNew() },
      { label: t('Import File…'), icon: 'docDown', onSelect: () => handlers.onImport() },
      { label: t('New Collection…'), icon: 'collection', onSelect: () => handlers.onNewCollection() },
    ];
    items.push({ label: t('All Takes'), icon: 'takes', onSelect: () => handlers.onAllTakes() });
    const where = handlers.folderInfo?.() || {};
    items.push(
      { divider: true },
      { label: where.chosen ? t('Change Storage Folder…') : t('Choose Storage Folder…'), icon: 'folder', onSelect: () => handlers.onChooseFolder() }
    );
    if (where.chosen) {
      items.push({ label: t('Stop Using Storage Folder'), icon: 'folderMinus', onSelect: () => handlers.onStopFolder() });
    }
    if (chosen) {
      items.push(
        { label: t('Rename “%@”…', chosen), icon: 'pencil', onSelect: () => handlers.onRenameCollection(chosen) },
        { label: t('Delete “%@”', chosen), icon: 'trash', destructive: true, onSelect: () => handlers.onDeleteCollection(chosen) }
      );
    }
    items.push(
      { divider: true },
      { label: t('Delete All Scripts…'), icon: 'trash', destructive: true, disabled: !notes.state.saved.length, onSelect: () => handlers.onDeleteAll() }
    );
    ui.showMenu(anchor, items);
  }

  /** What + starts: a script from nothing, or from a file. */
  function newMenu() {
    ui.showMenu(el.add, [
      { label: notes.state.mode === 'cards' ? t('New Deck') : t('New Script'), icon: 'compose', shortcut: 'mod+n', onSelect: () => handlers.onNew() },
      {
        label: t('Import File…'),
        icon: 'docDown',
        onSelect: () => handlers.onImport(),
      },
    ]);
  }

  // ---------------------------------------------------------------------------
  // WIRING
  // ---------------------------------------------------------------------------

  el.modeSwitch.addEventListener('click', (event) => {
    const segment = event.target.closest('.segment');
    if (!segment || segment.dataset.value === selectedChoice()) return;
    trackClick(`library_mode_${segment.dataset.value}`, 'library');
    handlers.onMode(segment.dataset.value);
  });

  el.search.addEventListener('input', () => {
    view.query = el.search.value;
    handlers.onChange();
  });
  el.search.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && el.search.value) {
      event.stopPropagation();
      el.search.value = '';
      view.query = '';
      handlers.onChange();
    }
    if (event.key === 'ArrowDown') {
      event.preventDefault();
      el.list.querySelector('.note-row')?.focus();
    }
  });

  el.chips.addEventListener('click', (event) => {
    if (event.target.closest('[data-role="new-collection"]')) {
      trackClick('new_collection_chip', 'library');
      handlers.onNewCollection();
      return;
    }
    const chip = event.target.closest('[data-collection]');
    if (!chip) return;
    trackClick(chip.dataset.collection ? 'library_collection_choose' : 'library_collection_all', 'library');
    view.collection = chip.dataset.collection;
    void setStored('library_collection', view.collection);
    handlers.onChange();
  });

  el.chips.addEventListener('contextmenu', (event) => {
    const chip = event.target.closest('[data-collection]');
    if (!chip?.dataset.collection) return;
    event.preventDefault();
    chipMenu(chip.dataset.collection, chip, { x: event.clientX, y: event.clientY });
  });

  el.list.addEventListener('click', (event) => {
    const row = event.target.closest('.note-row');
    if (!row) return;
    const { id } = row.dataset;
    if (event.target.closest('[data-act="takes"]')) {
      trackClick('note_takes', 'library');
      handlers.onTakes(id);
      return;
    }
    const more = event.target.closest('[data-act="more"]');
    if (more) {
      trackClick(id ? 'note_menu' : 'draft_menu', 'library');
      rowMenu(id, more);
      return;
    }
    if (id) handlers.onOpen(id);
    else handlers.onOpenDraft();
  });

  el.list.addEventListener('contextmenu', (event) => {
    const row = event.target.closest('.note-row');
    if (!row) return;
    event.preventDefault();
    rowMenu(row.dataset.id, row, { x: event.clientX, y: event.clientY });
  });

  el.list.addEventListener('keydown', (event) => {
    const row = event.target.closest('.note-row');
    if (!row) return;
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault();
      row.click();
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      const rows = [...el.list.querySelectorAll('.note-row')];
      rows[rows.indexOf(row) + (event.key === 'ArrowDown' ? 1 : -1)]?.focus();
    } else if ((event.key === 'Backspace' || event.key === 'Delete') && (event.metaKey || event.ctrlKey)) {
      event.preventDefault();
      if (row.dataset.id) handlers.onDelete(row.dataset.id);
      else handlers.onDiscardDraft();
    }
  });

  el.more.addEventListener('click', () => {
    trackClick('library_menu', 'library');
    libraryMenu(el.more);
  });
  el.add.addEventListener('click', () => {
    if (view.importing) return;
    trackClick('library_new_menu', 'library');
    newMenu();
  });

  el.warning.addEventListener('click', (event) => {
    const act = event.target.closest('[data-act]')?.dataset.act;
    if (act === 'choose') handlers.onChooseFolder();
    if (act === 'not-now') {
      trackClick('storage_warning_not_now', 'library');
      void shrinkWarning(true);
      handlers.onChange();
    }
  });

  el.undo.addEventListener('click', (event) => {
    if (event.target.closest('[data-act="undo"]')) handlers.onUndoDelete();
  });

  return {
    load,
    render,
    /** The backup warning in full again, as once the folder's no longer used. */
    expandWarning: () => shrinkWarning(false),
    /** A file is being read in: + turns meanwhile. */
    setImporting(importing) {
      view.importing = importing;
      el.add.classList.toggle('is-busy', importing);
      el.add.setAttribute('aria-busy', String(importing));
    },
    /** The collection a new or imported script goes in: the one being shown. */
    collection,
    focusSearch() {
      el.search.focus();
      el.search.select();
    },
    /** Show a collection, as when one was just made. */
    showCollection(name) {
      view.collection = name || '';
      void setStored('library_collection', view.collection);
    },
  };
}
