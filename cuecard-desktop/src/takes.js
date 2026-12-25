/**
 * Takes: the videos and sound recorded while reading, as on the iPhone. Each
 * script keeps its own; All Takes has every one. A take can be played, given
 * a heart, tags and a note, shown in Finder or Explorer, or deleted.
 */

import { locale, t } from './i18n.js';
import * as T from './tauri.js';
import * as ui from './ui.js';
import { icon } from './icons.js';
import { formatTime } from './parser.js';
import { noteById } from './notes.js';
import { shareTake } from './share.js';

const esc = ui.escapeHtml;

const formatSize = (bytes) => {
  if (bytes >= 1e9) return `${(bytes / 1e9).toFixed(1)} GB`;
  if (bytes >= 1e6) return `${Math.round(bytes / 1e6)} MB`;
  return `${Math.max(1, Math.round(bytes / 1e3))} KB`;
};

const formatDate = (ms) =>
  new Date(ms).toLocaleString(locale, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

const scriptName = (scriptId) => {
  if (!scriptId) return '';
  if (scriptId.startsWith('draft-')) return scriptId === 'draft-cards' ? t('New Deck') : t('New Script');
  if (scriptId.startsWith('unsaved-')) return t('Unsaved Script');
  return noteById(scriptId)?.title || t('Deleted Script');
};

/** What opens a script's takes, with how many there are. */
export const takesLabel = (count) => (count ? t('%lld Takes', count) : t('Takes'));

/** The id takes recorded from a draft are filed under until it's saved. */
export const draftTakesId = (mode) => `draft-${mode}`;

/**
 * The Takes sheet: `scriptId`'s takes, with All Takes a click away, or every
 * take when there's no script. It opens at the take `playing`, playing it.
 */
export function openTakesSheet({ scriptId = null, playing = null, onClose } = {}) {
  T.trackScreen('takes');
  const sheet = ui.presentSheet({ title: t('Takes'), className: 'takes-sheet', onClose: () => { revoke(); onClose?.(); } });
  let showsAll = !scriptId;
  let takes = [];
  let filter = 'all';
  const thumbnails = new Map();

  function revoke() {
    for (const url of thumbnails.values()) if (url) URL.revokeObjectURL(url);
    thumbnails.clear();
  }

  async function load() {
    takes = await T.takes.list(showsAll ? null : scriptId).catch(() => []);
    showList();
  }

  function visible() {
    if (filter === 'favorites') return takes.filter((t) => t.favorite);
    if (filter === 'video' || filter === 'audio') return takes.filter((t) => t.kind === filter);
    return takes;
  }

  function showList() {
    sheet.setTitle(showsAll ? t('All Takes') : t('Takes'));
    sheet.setBack(null);
    const list = visible();
    const filters = [
      ['all', t('All')],
      ['favorites', t('Favorites')],
      ['video', t('Video')],
      ['audio', t('Audio')],
    ];
    sheet.body.innerHTML = `
      <div class="sheet-page">
        ${scriptId ? `
          <div class="segmented takes-scope" role="group" aria-label="${t('Which takes')}">
            <button class="segment${showsAll ? '' : ' is-selected'}" data-scope="script">${t('This Script')}</button>
            <button class="segment${showsAll ? ' is-selected' : ''}" data-scope="all">${t('All Takes')}</button>
          </div>` : ''}
        <div class="takes-filters">
          ${filters.map(([id, label]) => `<button class="chip${filter === id ? ' is-selected' : ''}" data-filter="${id}"><span class="chip-title">${label}</span></button>`).join('')}
        </div>
        ${list.length ? `
          <section class="group">
            <div class="cells">${list.map(rowHtml).join('')}</div>
          </section>` : `
          <div class="help-empty">
            <h3 class="empty-title">${takes.length ? t('No Takes') : t('No Takes Yet')}</h3>
            <p class="empty-text">${takes.length ? t('No takes match.') : showsAll
              ? t('Every video and audio you record is kept here, to play again, tag and share.')
              : t('Every video and audio you record with this script is kept here, to play again, tag and share.')}</p>
          </div>`}
      </div>`;

    sheet.body.querySelectorAll('[data-scope]').forEach((button) =>
      button.addEventListener('click', () => {
        showsAll = button.dataset.scope === 'all';
        T.trackClick(showsAll ? 'takes_all' : 'takes_script', 'takes');
        void load();
      })
    );
    sheet.body.querySelectorAll('[data-filter]').forEach((button) =>
      button.addEventListener('click', () => {
        filter = button.dataset.filter;
        T.trackClick('takes_filter', 'takes', { filter });
        showList();
      })
    );
    sheet.body.querySelectorAll('.take-row').forEach((row) => {
      const take = takes.find((t) => t.id === row.dataset.id);
      row.querySelector('[data-role="open"]').addEventListener('click', () => showTake(take));
      row.querySelector('[data-role="favorite"]').addEventListener('click', () => void toggleFavorite(take));
    });
    void fillThumbnails();
  }

  function rowHtml(take) {
    const tags = take.tags.length ? `<span class="take-tags">${take.tags.map((t) => `<span class="take-tag">${esc(t)}</span>`).join('')}</span>` : '';
    const details = [formatTime(Math.round(take.duration)), formatSize(take.size)];
    if (showsAll) details.unshift(scriptName(take.scriptId));
    return `
      <div class="cell take-row" data-id="${esc(take.id)}">
        <button class="take-open" data-role="open">
          <span class="take-thumb${take.kind === 'audio' ? ' is-audio' : ''}" data-thumb="${take.hasThumbnail ? esc(take.id) : ''}">
            ${take.kind === 'audio' ? icon('waveform', 18) : icon('camera', 18)}
          </span>
          <span class="cell-label">
            <span class="cell-title">${esc(formatDate(take.recordedAt))}</span>
            <span class="cell-sub">${esc(details.filter(Boolean).join(' · '))}</span>
            ${tags}
          </span>
        </button>
        <button class="icon-btn take-heart${take.favorite ? ' is-on' : ''}" data-role="favorite"
          aria-label="${take.favorite ? t('Remove from Favorites') : t('Add to Favorites')}" title="${take.favorite ? t('Remove from Favorites') : t('Add to Favorites')}">
          ${icon(take.favorite ? 'heartFill' : 'heart', 15)}
        </button>
      </div>`;
  }

  async function fillThumbnails() {
    for (const slot of sheet.body.querySelectorAll('[data-thumb]')) {
      const id = slot.dataset.thumb;
      if (!id) continue;
      if (!thumbnails.has(id)) thumbnails.set(id, await T.takes.thumbnail(id));
      const url = thumbnails.get(id);
      if (url && slot.isConnected) slot.innerHTML = `<img src="${url}" alt="">`;
    }
  }

  async function toggleFavorite(take, { andShow = false } = {}) {
    take.favorite = !take.favorite;
    T.trackClick(take.favorite ? 'take_favorite' : 'take_unfavorite', 'takes');
    try {
      await T.takes.update(take.id, { favorite: take.favorite });
    } catch {
      take.favorite = !take.favorite;
    }
    if (andShow) showTake(take);
    else showList();
  }

  function showTake(take) {
    T.trackClick('take_open', 'takes', { kind: take.kind });
    sheet.setTitle(formatDate(take.recordedAt));
    sheet.setBack(showsAll ? t('All Takes') : t('Takes'), () => {
      sheet.body.querySelector('video, audio')?.pause();
      showList();
    });
    const source = T.fileSource(take.path);
    const player = take.kind === 'audio'
      ? `<audio class="take-player is-audio" controls preload="metadata" src="${esc(source)}"></audio>`
      : `<video class="take-player" controls preload="metadata" playsinline src="${esc(source)}"></video>`;
    sheet.body.innerHTML = `
      <div class="sheet-page">
        ${player}
        <p class="take-meta">${esc([scriptName(take.scriptId), formatTime(Math.round(take.duration)), formatSize(take.size)].filter(Boolean).join(' · '))}</p>
        <section class="group">
          <div class="cells">
            <button class="cell is-action" data-role="favorite">
              <span class="cell-title">${take.favorite ? t('Remove from Favorites') : t('Add to Favorites')}</span>
              <span class="take-heart${take.favorite ? ' is-on' : ''}">${icon(take.favorite ? 'heartFill' : 'heart', 15)}</span>
            </button>
            <label class="cell is-stacked">
              <span class="cell-title">${t('Tags')}</span>
              <input class="text-field" data-role="tags" type="text" placeholder="${t('Separate tags with commas')}" value="${esc(take.tags.join(', '))}">
            </label>
            <label class="cell is-stacked">
              <span class="cell-title">${t('Note')}</span>
              <textarea class="text-field take-note" data-role="note" rows="3" placeholder="${t('What worked, what to change…')}">${esc(take.note)}</textarea>
            </label>
          </div>
        </section>
        <section class="group">
          <div class="cells">
            <button class="cell is-action" data-role="share">
              <span class="cell-title">${t('Share')}</span>
              <span class="cell-accessory">${icon('share', 14)}</span>
            </button>
            <button class="cell is-action" data-role="reveal">
              <span class="cell-title">${T.isMac ? t('Show in Finder') : t('Show in File Explorer')}</span>
              <span class="cell-accessory">${icon('reveal', 13)}</span>
            </button>
            <button class="cell is-action" data-role="delete">
              <span class="cell-title is-destructive">${t('Delete Take')}</span>
            </button>
          </div>
        </section>
      </div>`;
    sheet.body.scrollTo(0, 0);

    const save = async (change) => {
      try {
        await T.takes.update(take.id, change);
      } catch (error) {
        await ui.showError(String(error?.message || error || t("The change couldn't be saved.")));
      }
    };
    sheet.body.querySelector('[data-role="favorite"]').addEventListener('click', () => void toggleFavorite(take, { andShow: true }));
    const tags = sheet.body.querySelector('[data-role="tags"]');
    tags.addEventListener('change', () => {
      take.tags = tags.value.split(',').map((t) => t.trim()).filter(Boolean);
      T.trackClick('take_tags', 'takes', { count: take.tags.length });
      void save({ tags: take.tags });
    });
    const note = sheet.body.querySelector('[data-role="note"]');
    note.addEventListener('change', () => {
      take.note = note.value;
      T.trackClick('take_note', 'takes');
      void save({ note: take.note });
    });
    sheet.body.querySelector('[data-role="share"]').addEventListener('click', async (event) => {
      T.trackClick('take_share', 'takes', { kind: take.kind });
      // Where it can't be shared from here, its folder can.
      if (!(await shareTake(take, event.currentTarget))) void T.revealFile(take.path);
    });
    sheet.body.querySelector('[data-role="reveal"]').addEventListener('click', () => {
      T.trackClick('take_reveal', 'takes');
      void T.revealFile(take.path);
    });
    sheet.body.querySelector('[data-role="delete"]').addEventListener('click', async () => {
      const sure = await ui.confirmAction({
        title: t('Delete Take'),
        message: take.kind === 'audio'
          ? t("The recording is deleted from your computer. This can't be undone.")
          : t("The video is deleted from your computer. This can't be undone."),
        confirmLabel: t('Delete'),
        destructive: true,
      });
      if (!sure) return;
      T.trackClick('take_delete', 'takes');
      sheet.body.querySelector('video, audio')?.pause();
      try {
        await T.takes.remove(take.id);
        takes = takes.filter((t) => t.id !== take.id);
        showList();
      } catch (error) {
        await ui.showError(String(error?.message || error || t("The take couldn't be deleted.")));
      }
    });
  }

  void load().then(() => {
    const take = playing && takes.find((t) => t.id === playing);
    if (!take) return;
    showTake(take);
    // Its Play button is there if the window won't start it by itself.
    void sheet.body.querySelector('video, audio')?.play().catch(() => {});
  });
}
