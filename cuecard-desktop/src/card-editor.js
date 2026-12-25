/**
 * Cards mode's editor: one box a card, each one editable on its own, with how
 * much of it shows against the card's limit.
 *
 * The deck is stored with a `[separator]` between cards, as on the phone, and
 * the separator is never shown here: each box is a card. One typed or pasted
 * into a card splits it there and then, and so does whatever Start a New Card
 * chose — a new line or a blank one — in what was just typed or pasted.
 * + Card cuts the card being written in two at the caret.
 *
 * Each card has a handle to drag it to another place in the deck, once there
 * is more than one. Select Cards picks cards to remove together. A long press
 * on a card starts it too, with that card picked.
 */

import { t } from './i18n.js';
import { createEditor } from './editor.js';
import { CARD_CHARACTER_LIMIT, editableCards, measureCard, scriptForCards } from './parser.js';
import { editedBreaks, editedRange, isBlank, normalizingLineBreaks, pieces, splitting } from './card-splitting.js';
import { icon } from './icons.js';

/** How long a press on a card is held to pick it, and how far it can stray. */
const LONG_PRESS = 500;
const LONG_PRESS_SLACK = 6;

/** What the deck's script puts between cards. */
const BETWEEN = '\n[separator]\n';

/** How near the edge of the list a card being moved scrolls it, and how fast. */
const SCROLL_EDGE = 48;
const SCROLL_SPEED = 14;

/**
 * @param split What starts a new card as one is typed or pasted: `manual`,
 *   `newLine` or `blankLine`.
 * @param onMarkClick A suggestion's mark was clicked, with its id.
 * @param onSelectionChange Select Cards started, ended, or picked a card.
 * @param canSelect Whether there's anything to pick, for a long press.
 * @param onLongPress A long press started Select Cards.
 * @param canReorder Whether cards can be moved now, with nothing else going on.
 * @param onMoveStart A card is about to be moved.
 * @param onMove A card was moved, with the deck's script before and after.
 */
export function createCardEditor(root, { onChange, onFocusChange, onKeyDown, onImages, onMarkClick, split = () => 'manual', onSelectionChange, canSelect = () => true, onLongPress, canReorder = () => true, onMoveStart, onMove } = {}) {
  root.classList.add('card-editor');
  root.innerHTML = `
    <div class="card-list"></div>
    <button class="add-card-btn" data-role="add">${icon('plus', 15)}<span>${t('Create New Card')}</span></button>`;

  const list = root.querySelector('.card-list');
  const addButton = root.querySelector('[data-role="add"]');

  /** Select Cards: the cards picked, while it's on. */
  let selecting = false;
  const picked = new Set();

  /** One `{ el, editor, counter, text }` a card, `text` as it was last seen,
   *  to tell what's just been typed. */
  let boxes = [];
  let lastFocused = null;
  let firstPlaceholder = '';
  /** A card being moved by its handle. */
  let moving = null;

  const texts = () => boxes.map((box) => box.editor.getText());

  function emit() {
    onChange?.(scriptForCards(texts()));
  }

  function updateBox(box, index) {
    box.el.querySelector('.card-number').textContent = t('Card %lld', index + 1);
    const measure = measureCard(box.editor.getText());
    box.counter.textContent = `${measure.length}/${CARD_CHARACTER_LIMIT}`;
    box.el.classList.toggle('is-over', measure.length > CARD_CHARACTER_LIMIT);
    box.el.querySelector('[data-role="remove"]').hidden = boxes.length < 2;
    box.el.querySelector('[data-role="handle"]').setAttribute('aria-label', t('Move Card %lld', index + 1));
  }

  const updateAll = () => {
    boxes.forEach(updateBox);
    boxes.forEach((box, index) => box.editor.setPlaceholder(index === 0 ? firstPlaceholder : t('Your next thought…')));
    renderReorder();
  };

  /** Handles only where there's somewhere to move a card to. */
  function renderReorder() {
    root.classList.toggle('can-reorder', boxes.length > 1 && !selecting && canReorder());
  }

  function makeBox(text) {
    const el = document.createElement('div');
    el.className = 'card-box';
    el.innerHTML = `
      <div class="card-box-head">
        <span class="card-pick" aria-hidden="true">${icon('check', 11, 2.6)}</span>
        <span class="card-number"></span>
        <span class="card-count"></span>
        <button class="icon-btn is-small card-remove" data-role="remove" aria-label="${t('Remove Card')}" title="${t('Remove Card')}">${icon('trash', 13)}</button>
        <button class="card-handle" data-role="handle" title="${t('Drag to move this card')}">${icon('grip', 14)}</button>
      </div>
      <div class="card-box-editor"></div>`;

    const box = { el, counter: el.querySelector('.card-count'), editor: null, text };
    box.editor = createEditor(el.querySelector('.card-box-editor'), {
      auto: true,
      onImages,
      onMarkClick,
      onChange: () => {
        if (splitIfNeeded(box)) return;
        box.text = box.editor.getText();
        updateBox(box, boxes.indexOf(box));
        emit();
      },
      onFocusChange: (focused) => {
        el.classList.toggle('is-focused', focused);
        if (focused) lastFocused = box;
        onFocusChange?.(focused);
      },
      onKeyDown: (event) => handleKey(event, box),
    });
    box.editor.setText(text);
    el.querySelector('[data-role="remove"]').addEventListener('click', () => removeBox(box));
    const handle = el.querySelector('[data-role="handle"]');
    handle.addEventListener('pointerdown', (event) => startMove(event, box));
    handle.addEventListener('keydown', (event) => {
      if (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') return;
      event.preventDefault();
      moveBy(box, event.key === 'ArrowUp' ? -1 : 1);
    });
    el.addEventListener('pointerdown', (event) => watchLongPress(event, box));
    // A click on the card's padding lands in its text. Picking cards, a
    // click anywhere on one picks it.
    el.addEventListener('mousedown', (event) => {
      if (selecting) {
        event.preventDefault();
        togglePicked(box);
        return;
      }
      if (event.target.closest('.editor-input, button')) return;
      event.preventDefault();
      box.editor.focus();
    });
    return box;
  }

  /** Write in a card, from a place in its text. */
  function focusAt(box, offset) {
    box.editor.focus();
    const at = Math.min(Math.max(offset, 0), box.editor.getText().length);
    box.editor.element.setSelectionRange(at, at);
    box.el.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }

  /** Put new cards in after `index`, and in the list. */
  function insertBoxes(index, texts) {
    const added = texts.map((text) => makeBox(text));
    boxes.splice(index, 0, ...added);
    const anchor = list.children[index] || null;
    for (const box of added) list.insertBefore(box.el, anchor);
    return added;
  }

  // ---------------------------------------------------------------------------
  // SPLITTING A CARD
  // ---------------------------------------------------------------------------

  /**
   * A separator typed or pasted into a card breaks it into cards right away,
   * and so does what Start a New Card chose, in what was just typed or pasted.
   * Writing goes on where the caret was: after what was added.
   */
  function splitIfNeeded(box) {
    const previous = normalizingLineBreaks(box.text);
    const text = normalizingLineBreaks(box.editor.getText());
    const choice = split();
    let parts = pieces(text, editedBreaks(text, previous, choice));
    if (choice !== 'manual' && parts.length > 1) {
      // No empty cards from blank lines at the start; one at the end is the
      // next card, which a return begins.
      const last = parts.pop();
      parts = [...parts.filter((part) => !isBlank(part.text)), last];
    }
    if (parts.length < 2) return false;

    const index = boxes.indexOf(box);
    box.editor.setText(parts[0].text);
    box.text = parts[0].text;
    const added = insertBoxes(index + 1, parts.slice(1).map((part) => part.text));
    updateAll();
    emit();

    const edit = editedRange(previous, text);
    const caret = edit.index + edit.length;
    let written = parts.length - 1;
    for (let i = parts.length - 1; i >= 0; i -= 1) {
      if (parts[i].index <= caret) {
        written = i;
        break;
      }
    }
    const target = [box, ...added][written];
    focusAt(target, Math.min(caret - parts[written].index, parts[written].length));
    return true;
  }

  /**
   * + Card: cut the card being written in two at the caret, and go on in the
   * second. With nothing after the caret that's an empty card, and with
   * nothing before it, the empty one goes ahead of this one.
   */
  function splitAtCaret() {
    const box = boxes.find((b) => b.editor.isFocused()) || lastFocused || boxes[boxes.length - 1];
    if (!box) return;
    const index = boxes.indexOf(box);
    const location = box.editor.isFocused() || box === lastFocused ? box.editor.element.selectionStart : box.editor.getText().length;
    const { before, after } = splitting(box.editor.getText(), location);

    if (isBlank(before) && isBlank(after)) {
      // It's an empty card already.
      focusAt(box, 0);
      return;
    }
    if (isBlank(after)) {
      const next = boxes[index + 1];
      if (next && isBlank(next.editor.getText())) {
        focusAt(next, 0);
        return;
      }
      const [added] = insertBoxes(index + 1, ['']);
      updateAll();
      emit();
      focusAt(added, 0);
      return;
    }
    if (isBlank(before)) {
      const [added] = insertBoxes(index, ['']);
      updateAll();
      emit();
      focusAt(added, 0);
      return;
    }
    box.editor.setText(before);
    box.text = before;
    const [added] = insertBoxes(index + 1, [after]);
    updateAll();
    emit();
    focusAt(added, 0);
  }

  // ---------------------------------------------------------------------------
  // MOVING A CARD
  // ---------------------------------------------------------------------------

  /** The deck as it was before a move, and the move's end. */
  function finishMove(before) {
    const after = scriptForCards(texts());
    if (after === before) return;
    updateAll();
    emit();
    onMove?.(before, after);
  }

  /** Drag a card by its handle: it follows the pointer, short while it's
   *  moved however long it is, and the others make way. */
  function startMove(event, box) {
    if (event.button !== 0 || selecting || !canReorder() || boxes.length < 2) return;
    event.preventDefault();
    event.stopPropagation();
    const handle = event.currentTarget;
    handle.setPointerCapture(event.pointerId);
    document.activeElement?.blur?.();
    box.el.classList.add('is-moving');
    root.classList.add('is-moving-card');
    moving = {
      box,
      pointerId: event.pointerId,
      startY: event.clientY,
      y: event.clientY,
      startTop: box.el.offsetTop,
      before: scriptForCards(texts()),
      scrollFrame: null,
    };
    onMoveStart?.();

    const onMovePointer = (move) => {
      if (move.pointerId !== moving?.pointerId) return;
      moving.y = move.clientY;
      follow();
    };
    const onEnd = (up) => {
      if (up.pointerId !== moving?.pointerId) return;
      handle.removeEventListener('pointermove', onMovePointer);
      handle.removeEventListener('pointerup', onEnd);
      handle.removeEventListener('pointercancel', onEnd);
      cancelAnimationFrame(moving.scrollFrame);
      const { before } = moving;
      box.el.classList.remove('is-moving');
      box.el.style.transform = '';
      root.classList.remove('is-moving-card');
      moving = null;
      finishMove(before);
    };
    handle.addEventListener('pointermove', onMovePointer);
    handle.addEventListener('pointerup', onEnd);
    handle.addEventListener('pointercancel', onEnd);
    autoScroll();
  }

  /** Put the card where the pointer is among the others, and under it. */
  function follow() {
    if (!moving) return;
    const { box } = moving;
    const others = boxes.filter((b) => b !== box);
    let index = 0;
    for (const other of others) {
      const rect = other.el.getBoundingClientRect();
      if (rect.top + rect.height / 2 < moving.y) index += 1;
    }
    if (boxes.indexOf(box) !== index) {
      boxes = [...others.slice(0, index), box, ...others.slice(index)];
      list.insertBefore(box.el, others[index]?.el || null);
      boxes.forEach(updateBox);
    }
    const scrolled = root.scrollTop - (moving.scrollStart ?? (moving.scrollStart = root.scrollTop));
    const shift = moving.y - moving.startY + scrolled - (box.el.offsetTop - moving.startTop);
    box.el.style.transform = `translateY(${shift}px)`;
  }

  /** Near the top or bottom of the list, it scrolls to bring more cards in. */
  function autoScroll() {
    if (!moving) return;
    const rect = root.getBoundingClientRect();
    let by = 0;
    if (moving.y < rect.top + SCROLL_EDGE) by = -SCROLL_SPEED;
    else if (moving.y > rect.bottom - SCROLL_EDGE) by = SCROLL_SPEED;
    if (by) {
      const before = root.scrollTop;
      root.scrollTop += by;
      if (root.scrollTop !== before) follow();
    }
    moving.scrollFrame = requestAnimationFrame(autoScroll);
  }

  /** One place up or down, from the keyboard. */
  function moveBy(box, offset) {
    const index = boxes.indexOf(box);
    const to = index + offset;
    if (to < 0 || to >= boxes.length || selecting || !canReorder()) return;
    const before = scriptForCards(texts());
    onMoveStart?.();
    boxes.splice(index, 1);
    boxes.splice(to, 0, box);
    list.insertBefore(box.el, boxes[to + 1]?.el || null);
    finishMove(before);
    box.el.querySelector('[data-role="handle"]').focus();
    box.el.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }

  // ---------------------------------------------------------------------------
  // SELECT CARDS
  // ---------------------------------------------------------------------------

  /**
   * A press held on a card starts picking, with that card picked. In the card
   * being written in, a press is for its text; one that moves is selecting text.
   */
  function watchLongPress(event, box) {
    if (event.button !== 0 || selecting || event.target.closest('button')) return;
    if (box.editor.isFocused() || !canSelect()) return;
    const { clientX, clientY } = event;
    const watch = new AbortController();
    const { signal } = watch;
    const timer = setTimeout(() => {
      watch.abort();
      if (selecting || !boxes.includes(box) || !canSelect()) return;
      onLongPress?.();
      setSelecting(true, box);
    }, LONG_PRESS);
    signal.addEventListener('abort', () => clearTimeout(timer));
    const strayed = (move) => {
      if (Math.hypot(move.clientX - clientX, move.clientY - clientY) > LONG_PRESS_SLACK) watch.abort();
    };
    window.addEventListener('pointermove', strayed, { signal });
    for (const type of ['pointerup', 'pointercancel', 'blur', 'keydown']) {
      window.addEventListener(type, () => watch.abort(), { signal });
    }
  }

  function togglePicked(box) {
    if (picked.has(box)) picked.delete(box);
    else picked.add(box);
    renderPicked();
  }

  function renderPicked() {
    root.classList.toggle('is-selecting', selecting);
    boxes.forEach((box) => box.el.classList.toggle('is-picked', picked.has(box)));
    onSelectionChange?.({ selecting, count: picked.size, total: boxes.length });
  }

  function setSelecting(on, box = null) {
    selecting = on;
    picked.clear();
    if (on && box) picked.add(box);
    if (on) document.activeElement?.blur?.();
    boxes.forEach((box) => {
      box.editor.element.readOnly = on;
    });
    renderPicked();
    renderReorder();
  }

  /** ⌘↩ starts a new card at the caret; Backspace in an empty card takes it away. */
  function handleKey(event, box) {
    if (onKeyDown?.(event)) return true;
    const mod = event.metaKey || event.ctrlKey;
    if (mod && event.key === 'Enter') {
      event.preventDefault();
      splitAtCaret();
      return true;
    }
    if (event.key === 'Backspace' && !box.editor.getText() && boxes.length > 1) {
      event.preventDefault();
      const index = boxes.indexOf(box);
      removeBox(box, { focus: Math.max(index - 1, 0) });
      return true;
    }
    return false;
  }

  function addBox(at = boxes.length) {
    const box = makeBox('');
    boxes.splice(at, 0, box);
    list.insertBefore(box.el, list.children[at] || null);
    updateAll();
    emit();
    box.editor.focus();
    box.el.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    return box;
  }

  function removeBox(box, { focus = null } = {}) {
    if (boxes.length < 2) return;
    const index = boxes.indexOf(box);
    boxes.splice(index, 1);
    box.el.remove();
    if (lastFocused === box) lastFocused = null;
    updateAll();
    emit();
    const next = boxes[focus ?? Math.min(index, boxes.length - 1)];
    if (focus !== null) {
      next?.editor.focus();
      const input = next?.editor.element;
      if (input) input.setSelectionRange(input.value.length, input.value.length);
    }
  }

  addButton.addEventListener('click', () => addBox());

  /** Where each card's text starts in the deck's script. */
  const cardStarts = () => {
    const starts = [];
    let at = 0;
    for (const box of boxes) {
      starts.push(at);
      at += box.editor.getText().length + BETWEEN.length;
    }
    return starts;
  };

  /** The card and place in it for a place in the deck's script. */
  function locate(position) {
    const starts = cardStarts();
    let index = 0;
    for (let i = 0; i < starts.length; i += 1) if (starts[i] <= position) index = i;
    return { index, offset: position - starts[index] };
  }

  return {
    /** Lay the deck out again from its script. Only when it changed from outside. */
    setText(script) {
      if (scriptForCards(texts()) === script && boxes.length) return;
      const cards = editableCards(script);
      list.innerHTML = '';
      boxes = cards.map(makeBox);
      boxes.forEach((box) => list.appendChild(box.el));
      lastFocused = null;
      updateAll();
    },

    setPlaceholder(text) {
      firstPlaceholder = text;
      boxes[0]?.editor.setPlaceholder(text);
    },

    /** The card being written in, or the last one written in. */
    activeEditor: () => boxes.find((box) => box.editor.isFocused())?.editor || lastFocused?.editor || boxes[0]?.editor,

    focus() {
      (lastFocused || boxes[0])?.editor.focus();
    },

    isFocused: () => boxes.some((box) => box.editor.isFocused()),
    addCard: () => addBox(),
    /** + Card: a new card at the caret, with whatever was after it. */
    splitCard: () => splitAtCaret(),
    /** Whether cards can be moved changed, as Suggestions AI started or ended. */
    renderReorder,
    /** For tips: the first card, its handle, and Create New Card. */
    firstCard: () => boxes[0]?.el || null,
    firstHandle: () => (boxes.length > 1 ? boxes[0].el.querySelector('[data-role="handle"]') : null),
    addButton: () => addButton,
    cardCount: () => boxes.length,

    /** The deck's script as the boxes have it. */
    getText: () => scriptForCards(texts()),

    /** Suggestions AI's marks, in places in the deck's script. */
    setMarks(marks) {
      const starts = cardStarts();
      boxes.forEach((box, i) => {
        const start = starts[i];
        const end = start + box.editor.getText().length;
        box.editor.setMarks(
          marks
            .filter((m) => m.start <= end && m.end >= start)
            .map((m) => ({ ...m, start: Math.max(m.start, start) - start, end: Math.min(m.end, end) - start }))
        );
      });
    },

    /** Select a place in the deck's script, in its card. */
    select(start, end) {
      const from = locate(start);
      const box = boxes[from.index];
      if (!box) return;
      const length = box.editor.getText().length;
      box.editor.select(Math.min(from.offset, length), Math.min(from.offset + (end - start), length));
      box.el.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    },

    isSelecting: () => selecting,
    setSelecting,
    selectAll() {
      const all = picked.size === boxes.length;
      picked.clear();
      if (!all) boxes.forEach((box) => picked.add(box));
      renderPicked();
    },
    pickedCount: () => picked.size,

    /** Remove the cards picked. Removing them all leaves one empty card. */
    removePicked() {
      if (!picked.size) return;
      const keep = boxes.filter((box) => !picked.has(box));
      for (const box of picked) box.el.remove();
      boxes = keep;
      if (!boxes.length) {
        const box = makeBox('');
        boxes.push(box);
        list.appendChild(box.el);
      }
      lastFocused = null;
      picked.clear();
      updateAll();
      emit();
      setSelecting(false);
    },
    repaint: () => boxes.forEach((box) => box.editor.repaint()),
    scrollToTop: () => root.scrollTo(0, 0),
  };
}
