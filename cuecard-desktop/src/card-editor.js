/**
 * Cards mode's editor: one box a card, each one editable on its own, with how
 * much of it shows against the card's limit.
 *
 * The deck is stored with a `[separator]` between cards, as on the phone, and
 * the separator is never shown here: each box is a card. One typed or pasted
 * into a card splits it there and then, and with Paragraphs Become Cards on,
 * so does a blank line.
 *
 * Select Cards picks cards to remove together. A long press on a card starts
 * it too, with that card picked.
 */

import { createEditor } from './editor.js';
import { CARD_CHARACTER_LIMIT, editableCards, measureCard, scriptForCards } from './parser.js';
import { icon } from './icons.js';

/** How long a press on a card is held to pick it, and how far it can stray. */
const LONG_PRESS = 500;
const LONG_PRESS_SLACK = 6;

/** What the deck's script puts between cards. */
const BETWEEN = '\n[separator]\n';

/**
 * @param splitsParagraphs Whether a blank line in a card starts a new card.
 * @param onMarkClick A suggestion's mark was clicked, with its id.
 * @param onSelectionChange Select Cards started, ended, or picked a card.
 * @param canSelect Whether there's anything to pick, for a long press.
 * @param onLongPress A long press started Select Cards.
 */
export function createCardEditor(root, { onChange, onFocusChange, onKeyDown, onImages, onMarkClick, splitsParagraphs = () => false, onSelectionChange, canSelect = () => true, onLongPress } = {}) {
  root.classList.add('card-editor');
  root.innerHTML = `
    <div class="card-list"></div>
    <button class="add-card-btn" data-role="add">${icon('plus', 15)}<span>Create New Card</span></button>`;

  const list = root.querySelector('.card-list');
  const addButton = root.querySelector('[data-role="add"]');

  /** Select Cards: the cards picked, while it's on. */
  let selecting = false;
  const picked = new Set();

  /** One `{ el, editor, counter }` a card. */
  let boxes = [];
  let lastFocused = null;
  let firstPlaceholder = '';

  const texts = () => boxes.map((box) => box.editor.getText());

  function emit() {
    onChange?.(scriptForCards(texts()));
  }

  function updateBox(box, index) {
    box.el.querySelector('.card-number').textContent = `Card ${index + 1}`;
    const measure = measureCard(box.editor.getText());
    box.counter.textContent = `${measure.length}/${CARD_CHARACTER_LIMIT}`;
    box.el.classList.toggle('is-over', measure.length > CARD_CHARACTER_LIMIT);
    box.el.querySelector('[data-role="remove"]').hidden = boxes.length < 2;
  }

  const updateAll = () => {
    boxes.forEach(updateBox);
    boxes.forEach((box, index) => box.editor.setPlaceholder(index === 0 ? firstPlaceholder : 'Write this card…'));
  };

  function makeBox(text) {
    const el = document.createElement('div');
    el.className = 'card-box';
    el.innerHTML = `
      <div class="card-box-head">
        <span class="card-pick" aria-hidden="true">${icon('check', 11, 2.6)}</span>
        <span class="card-number"></span>
        <span class="card-count"></span>
        <button class="icon-btn is-small card-remove" data-role="remove" aria-label="Remove Card" title="Remove Card">${icon('trash', 13)}</button>
      </div>
      <div class="card-box-editor"></div>`;

    const box = { el, counter: el.querySelector('.card-count'), editor: null };
    box.editor = createEditor(el.querySelector('.card-box-editor'), {
      auto: true,
      onImages,
      onMarkClick,
      onChange: () => {
        if (splitIfNeeded(box)) return;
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

  // ---------------------------------------------------------------------------
  // SPLITTING A CARD
  // ---------------------------------------------------------------------------

  /** Where a card breaks: a separator, and with Paragraphs Become Cards a
   *  blank line, each with the line breaks around it. */
  const breaks = () => (splitsParagraphs() ? /\n*\[separator\]\n*|\n[ \t]*\n\s*/gi : /\n*\[separator\]\n*/gi);

  /**
   * A separator typed or pasted into a card, or a blank line with Paragraphs
   * Become Cards on, breaks it into cards right away. Return twice at the end
   * of a card begins the next one. The caret stays where it was in the words.
   */
  function splitIfNeeded(box) {
    const text = box.editor.getText();
    const pattern = breaks();
    const matches = [...text.matchAll(pattern)];
    if (!matches.length) return false;

    const caret = box.editor.element.selectionStart;
    const parts = [];
    let start = 0;
    for (const match of matches) {
      parts.push({ text: text.slice(start, match.index), start });
      start = match.index + match[0].length;
    }
    parts.push({ text: text.slice(start), start });

    // Blank pieces go, but one at the end stays: it's the next card, begun.
    const kept = parts.filter((part, i) => part.text.trim() || i === parts.length - 1);
    if (!kept.length) kept.push({ text: '', start: 0 });

    let focusPart = kept.length - 1;
    let focusOffset = kept[focusPart].text.length;
    for (let i = 0; i < kept.length; i += 1) {
      const part = kept[i];
      if (caret <= part.start + part.text.length) {
        focusPart = i;
        focusOffset = Math.max(caret - part.start, 0);
        break;
      }
    }

    const index = boxes.indexOf(box);
    box.editor.setText(kept[0].text);
    const added = kept.slice(1).map((part) => makeBox(part.text));
    boxes.splice(index + 1, 0, ...added);
    let anchor = box.el.nextSibling;
    for (const newBox of added) list.insertBefore(newBox.el, anchor);
    updateAll();
    emit();

    const target = [box, ...added][focusPart];
    target.editor.focus();
    target.editor.element.setSelectionRange(focusOffset, focusOffset);
    target.el.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    return true;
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
  }

  /** ⌘↩ makes the next card; Backspace in an empty card takes it away. */
  function handleKey(event, box) {
    if (onKeyDown?.(event)) return true;
    const mod = event.metaKey || event.ctrlKey;
    if (mod && event.key === 'Enter') {
      event.preventDefault();
      addBox(boxes.indexOf(box) + 1);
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
