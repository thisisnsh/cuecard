/**
 * Cards mode's viewer: the deck as a stack, one card on top and the next two
 * peeking out below it, as on the phone. A card is turned by dragging it, with
 * the arrow keys, a swipe on the trackpad, or the dots under the stack.
 *
 * The time at the top counts down the cards timer, or up from when the deck
 * was opened when none is set, as on the phone.
 *
 * With Voice Control on, the cards turn themselves as the reader's voice
 * reaches the next one; the camera or the microphone can record a take.
 *
 * The card on top is as big as its margins leave it. They're set with a ruler
 * over the deck, opened from Settings.
 */

import { t } from './i18n.js';
import { cards as cardsOf, formatTime, wordCount } from './parser.js';
import { CARDS_MARGIN_RANGE, setSetting, settings, timerDuration, timerStage, timerStageColor, timerStyle } from './settings.js';
import { cardHtml } from './ui.js';
import { hydrateImages } from './images.js';
import { icon } from './icons.js';
import { track, trackClick } from './tauri.js';
import { canFollowVoice } from './native.js';
import { createVoiceFollower, finishVoiceSession, renderFollowSwitch, spokenDeck, trackFollowSwitch } from './voice.js';
import { createReaderRecording } from './recording.js';
import { readerBar, readerBarHtml } from './reader-bar.js';
import { areaRect, bottomShare, createRuler, readerArea, topShare } from './ruler.js';

/** Words a card can still have unheard when the reader pauses, and be done. */
const WORDS_LEFT_TO_TURN = 2;
const END_OF_CARD_PAUSE = 1000;

/** How much sideways scrolling, or dragging, counts as a swipe. */
const SWIPE_DISTANCE = 90;
/** A quick flick counts sooner. */
const FLICK_DISTANCE = 40;
const FLICK_TIME = 250;
/** How far the pointer moves before it's a drag rather than a click. */
const DRAG_START = 8;

/** How far below the top card each card behind it peeks out. */
const PEEK = 14;

/** The room round a card's words (see `.deck-face`). */
const FACE_PADDING = 24;

/** The room above the stack, and below it for the dots. */
const STACK_TOP = 12;
const STACK_BOTTOM = 49;

/** The widest the side margins go: a card keeps at least 40% of the width. */
const MARGIN_SHARE = 0.3;

/** The most dots shown: a long deck shows the ones around the card on top. */
const MAX_DOTS = 9;

/**
 * @param onSettings Opens Settings at a group of them, and calls back once they're closed.
 * @param onRulerChange The margins ruler opened or closed.
 */
export function createCardsViewer(root, { onClose, onShortcuts, onSettings, scriptId, onVoiceSession, onRulerChange } = {}) {
  root.innerHTML = `
    ${readerBarHtml()}

    <div class="deck-stage">
      <div class="deck-stack">
        <div class="deck-done">
          <span class="deck-done-icon">${icon('check', 26, 2.2)}</span>
          <h3 class="empty-title">${t('All cards done')}</h3>
          <p class="empty-text">${t('Press ← to bring the last card back, or start over.')}</p>
          <button class="filled-btn" data-role="over">${icon('restart', 15, 2)}${t('Start Over')}</button>
        </div>
        <div class="deck-backs" aria-hidden="true"></div>
        <div class="deck-faces" aria-live="polite"></div>
        <div class="deck-dots" role="group" aria-label="${t('Cards')}"></div>
      </div>
    </div>

    <div class="reader-dock is-deck">
      <div class="follow-row" hidden>
        <button class="follow-switch" data-role="allow" hidden></button>
        <button class="follow-switch" data-role="follow"></button>
      </div>
    </div>`;

  const header = readerBar(root);
  const el = {
    timer: header.timer,
    stage: root.querySelector('.deck-stage'),
    stack: root.querySelector('.deck-stack'),
    backs: root.querySelector('.deck-backs'),
    faces: root.querySelector('.deck-faces'),
    done: root.querySelector('.deck-done'),
    dots: root.querySelector('.deck-dots'),
    dock: root.querySelector('.reader-dock'),
    followRow: root.querySelector('.follow-row'),
    follow: root.querySelector('[data-role="follow"]'),
    allow: root.querySelector('[data-role="allow"]'),
  };

  const deck = {
    open: false,
    cards: [],
    /** The card on top. One past the last is the deck done. */
    index: 0,
    openedAt: 0,
    timer: null,
    swipe: 0,
    swipeTimer: null,
    /** The cards drawn, by their place in the deck: `{ back, face, text }`. */
    pieces: new Map(),
    /** A card being dragged: where from, how far, and since when. */
    drag: null,
    dragOffset: 0,
    /** Voice Control is turning the cards. */
    follows: false,
    spoken: null,
    /** Where the voice reached in the deck's words, and the card it showed. */
    voicePlace: null,
    endOfCardTurn: null,
    /** The margins ruler, while it's open, and the margins as an edge of it
     *  is dragged. */
    ruler: null,
    draggedArea: null,
  };

  const voice = createVoiceFollower({
    mode: 'cards',
    onStatus: () => renderFollow(),
    onProgress: (character) => voiceReached(character),
    readingCharacter: () => readingCharacter(),
    recorderIsOpen: () => recording.isOpen(),
    onReturn: () => carryOn(),
  });

  const recording = createReaderRecording({
    root,
    mode: 'cards',
    scriptId: () => scriptId?.() ?? 'draft-cards',
    // A take being played isn't the reader's voice.
    reader: {
      syncs: false,
      pause: () => holdStill(),
      isPlaying: () => voice.isActive,
      resume: () => carryOn(),
    },
    onSettings: (panel) => openSettings(panel),
  });
  header.trailing.prepend(recording.buttons);
  el.dock.prepend(recording.status);
  el.followRow.after(recording.bar);

  const isDone = () => deck.index >= deck.cards.length;

  // =============================================================================
  // THE STACK
  // =============================================================================

  /** Draw the card on top and those around it. Each card keeps its elements
   *  as it moves between places, so a turn animates however it was asked for. */
  function render() {
    const total = deck.cards.length;
    const from = Math.max(deck.index - 1, 0);
    const to = Math.min(deck.index + 4, total);
    for (const [i, piece] of deck.pieces) {
      if (i >= from && i < to) continue;
      piece.back.remove();
      piece.face.remove();
      deck.pieces.delete(i);
    }
    for (let i = from; i < to; i += 1) if (!deck.pieces.has(i)) addPiece(i);
    place();

    el.done.classList.toggle('is-shown', isDone());
    header.setHeading('', isDone() ? t('Done') : t('Card %1$lld of %2$lld', deck.index + 1, total));
    renderDots();
  }

  function addPiece(i) {
    const back = document.createElement('div');
    back.className = 'deck-back';
    const face = document.createElement('div');
    face.className = 'deck-face';
    face.innerHTML = `<div class="deck-card-text">${cardHtml(deck.cards[i])}</div>`;
    const piece = { back, face, text: face.firstElementChild };
    deck.pieces.set(i, piece);
    el.backs.appendChild(back);
    el.faces.appendChild(face);
    fit(piece);
    hydrateImages(piece.text, () => deck.open && fit(piece));
  }

  function clearPieces() {
    deck.pieces.clear();
    el.backs.innerHTML = '';
    el.faces.innerHTML = '';
  }

  /** Where each card sits, from how far it is from the top of the deck. The
   *  one before waits past the left edge, to be brought back in. */
  function place() {
    const drag = deck.dragOffset;
    const width = el.stack.clientWidth || 1;
    const offscreen = -((el.stage.clientWidth + width) / 2 + 60);

    for (const [i, { back, face }] of deck.pieces) {
      const offset = i - deck.index;
      let x = 0;
      let y = 0;
      let scale = 1;
      let turn = 0;
      let order = -offset;
      let shown = offset > 2 ? 0 : 1;
      // The words of the cards behind aren't shown until they're on top.
      let words = offset > 0 ? 0 : 1;

      if (offset < 0) {
        // Twice as fast as the pointer, so it's well in view by the time the
        // drag counts.
        x = Math.min(0, offscreen + Math.max(drag, 0) * 2);
        turn = x / 40;
        order = 2;
      } else if (offset === 0) {
        // The first card has nothing before it: it gives a little and settles.
        if (drag < 0) x = drag;
        else if (deck.index === 0) x = drag * 0.15;
        else words = 1 - Math.min((Math.max(drag, 0) * 2) / -offscreen, 1);
        turn = x / 25;
        order = 1;
      } else {
        // Cards behind move up into place as the top one is dragged away.
        const depth = offset - (drag < 0 ? Math.min(-drag / width, 1) : 0);
        y = PEEK * depth;
        scale = 1 - 0.05 * depth;
      }

      const transform = `rotate(${turn}deg) translate(${x}px, ${y}px) scale(${scale})`;
      back.style.transform = transform;
      back.style.zIndex = String(order);
      back.style.opacity = String(shown);
      face.style.transform = transform;
      face.style.zIndex = String(order);
      face.style.opacity = String(words);
      face.classList.toggle('is-top', offset === 0);
      face.setAttribute('aria-hidden', String(offset !== 0));
    }
  }

  // =============================================================================
  // MARGINS
  // =============================================================================

  /** Where the card on top goes, with the margins as saved. It keeps at least
   *  40% of the width, and room for three lines. */
  function savedArea() {
    const width = el.stage.clientWidth;
    const height = el.stage.clientHeight;
    const lowest = CARDS_MARGIN_RANGE[0];
    const highest = Math.max(lowest, Math.min(CARDS_MARGIN_RANGE[1], width * MARGIN_SHARE));
    return readerArea({
      bounds: {
        x: lowest,
        y: STACK_TOP,
        width: Math.max(width - 2 * lowest, 0),
        // The cards behind it peek out below, and the dots under them.
        height: Math.max(height - STACK_TOP - STACK_BOTTOM, 0),
      },
      minimum: {
        width: Math.max(width - 2 * highest, 0),
        height: Math.ceil(settings.cardsFontSize * 1.32 * 3) + FACE_PADDING * 2,
      },
      side: settings.cardsMargin - lowest,
      topShare: settings.cardsTopMargin,
      bottomShare: settings.cardsBottomMargin,
    });
  }

  /** The stack where the margins put it. */
  function placeStack() {
    const rect = areaRect(deck.draggedArea || savedArea());
    Object.assign(el.stack.style, {
      left: `${rect.x}px`,
      top: `${rect.y}px`,
      width: `${rect.width}px`,
      height: `${rect.height}px`,
    });
  }

  /** Keep the margin of the edge that was moved. */
  function saveMargin(moved, edge) {
    if (edge === 'top') void setSetting('cardsTopMargin', topShare(moved), { track: false });
    else if (edge === 'bottom') void setSetting('cardsBottomMargin', bottomShare(moved), { track: false });
    else void setSetting('cardsMargin', Math.round(areaRect(moved).x), { track: false });
  }

  /** Where the stage sits in the reader, for the ruler over both. */
  function stageOrigin() {
    const outer = root.getBoundingClientRect();
    const inner = el.stage.getBoundingClientRect();
    return { x: inner.left - outer.left, y: inner.top - outer.top };
  }

  /** The ruler over the deck, from Settings. Nothing turns until Done. */
  function openRuler() {
    if (!deck.open || deck.ruler) return;
    holdStill();
    root.classList.add('is-adjusting-margins');
    deck.ruler = createRuler(root, {
      screen: 'cards',
      area: savedArea,
      origin: stageOrigin,
      onDrag: (dragged) => {
        deck.draggedArea = dragged;
        placeStack();
      },
      onChange: (moved, edge) => {
        saveMargin(moved, edge);
        placeStack();
      },
      onDone: () => {
        trackClick('cards_margins_done', 'cards');
        closeRuler();
      },
    });
    onRulerChange?.(true);
  }

  function closeRuler() {
    if (!deck.ruler) return;
    deck.ruler.remove();
    deck.ruler = null;
    deck.draggedArea = null;
    root.classList.remove('is-adjusting-margins');
    placeStack();
    onRulerChange?.(false);
    // Opening Settings stopped Voice Control.
    carryOn();
  }

  /** A card too long for the window shrinks to fit rather than being cut off. */
  function fit({ face, text }) {
    let size = settings.cardsFontSize;
    text.style.fontSize = `${size}px`;
    const room = face.clientHeight - 2 * FACE_PADDING;
    if (room <= 0) return;
    while (size > 12 && text.scrollHeight > room) {
      size -= 2;
      text.style.fontSize = `${size}px`;
    }
  }

  /** The window was sized, or the stack made room for the recorder. */
  const resized = new ResizeObserver(() => {
    if (!deck.open) return;
    placeStack();
    deck.ruler?.render();
  });
  resized.observe(el.stage);
  const refit = new ResizeObserver(() => {
    if (!deck.open) return;
    deck.pieces.forEach(fit);
    place();
  });
  refit.observe(el.stack);

  /** A dot a card. A long deck shows the dots around the card on top, the ones
   *  at either edge shrunk to say there are more. A click turns to its card. */
  function renderDots() {
    const total = deck.cards.length;
    const from = total > MAX_DOTS ? Math.min(Math.max(deck.index - Math.floor(MAX_DOTS / 2), 0), total - MAX_DOTS) : 0;
    const to = Math.min(from + MAX_DOTS, total);
    // The same dots are kept, so the long one grows as it moves along.
    while (el.dots.children.length > to - from) el.dots.lastElementChild.remove();
    while (el.dots.children.length < to - from) {
      const dot = document.createElement('button');
      dot.className = 'deck-dot';
      el.dots.appendChild(dot);
    }
    [...el.dots.children].forEach((dot, n) => {
      const i = from + n;
      dot.dataset.card = String(i);
      dot.setAttribute('aria-label', t('Card %lld', i + 1));
      dot.setAttribute('aria-current', String(i === deck.index));
      dot.classList.toggle('is-current', i === deck.index);
      dot.classList.toggle('is-done', isDone());
      dot.classList.toggle('is-edge', (n === 0 && from > 0) || (i === to - 1 && to < total));
    });
    el.dots.hidden = total < 2;
  }

  el.dots.addEventListener('click', (event) => {
    const dot = event.target.closest('.deck-dot');
    if (!dot) return;
    trackClick('card_dot', 'cards');
    go(Number(dot.dataset.card) - deck.index, 'dots');
  });

  // =============================================================================
  // DRAGGING A CARD
  // =============================================================================

  el.stage.addEventListener('pointerdown', (event) => {
    if (event.button !== 0 || event.target.closest('button') || deck.ruler) return;
    deck.drag = { id: event.pointerId, x: event.clientX, y: event.clientY, at: performance.now(), moving: false };
  });

  el.stage.addEventListener('pointermove', (event) => {
    const { drag } = deck;
    if (!drag || drag.id !== event.pointerId) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    if (!drag.moving) {
      if (Math.abs(dx) < DRAG_START || Math.abs(dx) <= Math.abs(dy)) return;
      drag.moving = true;
      el.stage.setPointerCapture(event.pointerId);
      root.classList.add('is-dragging-card');
    }
    deck.dragOffset = dx;
    place();
  });

  const endCardDrag = (event) => {
    const { drag } = deck;
    if (!drag || drag.id !== event.pointerId) return;
    deck.drag = null;
    if (!drag.moving) return;
    const dx = deck.dragOffset;
    const quick = performance.now() - drag.at < FLICK_TIME;
    const counts = event.type === 'pointerup' && Math.abs(dx) > (quick ? FLICK_DISTANCE : SWIPE_DISTANCE);
    root.classList.remove('is-dragging-card');
    deck.dragOffset = 0;
    const turned = counts && go(dx < 0 ? 1 : -1, 'drag');
    // Not far enough, or nothing that way: the card settles back.
    if (!turned) place();
  };
  el.stage.addEventListener('pointerup', endCardDrag);
  el.stage.addEventListener('pointercancel', endCardDrag);

  function updateTimer() {
    const style = timerStyle('cards');
    const duration = timerDuration('cards');
    const elapsed = Math.floor((performance.now() - deck.openedAt) / 1000);
    const remaining = duration - elapsed;
    el.timer.textContent = formatTime(duration > 0 ? remaining : elapsed);
    el.timer.style.color = timerStageColor(timerStage(style, remaining, duration));
  }

  function go(by, source = 'tap') {
    const next = Math.min(Math.max(deck.index + by, 0), deck.cards.length);
    if (next === deck.index) return false;
    clearTimeout(deck.endOfCardTurn);
    deck.endOfCardTurn = null;
    deck.index = next;
    track('card_turn', { card_index: deck.index, total_cards: deck.cards.length, source });
    render();
    return true;
  }

  // =============================================================================
  // VOICE CONTROL
  // =============================================================================

  /** Where the reader is in the deck's words: where the voice last was, on
   *  the card it turned to, or else the start of the card turned to by hand. */
  function readingCharacter() {
    if (!deck.spoken) return 0;
    if (deck.voicePlace && deck.voicePlace.card === deck.index) return deck.voicePlace.character;
    return deck.spoken.start(deck.index);
  }

  /** The voice moved on to `character` in the deck's words: show its card. */
  function voiceReached(character) {
    const spoken = deck.spoken;
    if (!deck.follows || !spoken || spoken.count !== deck.cards.length) return;
    clearTimeout(deck.endOfCardTurn);
    deck.endOfCardTurn = null;
    const card = spoken.card(character);
    deck.voicePlace = { character, card };
    if (card === deck.index) {
      // The last word or two of a card are often missed or misheard, most of
      // all as the reader slows down at its end, and the next card's words
      // can't be heard until it's showing. A pause there finishes the card.
      if (spoken.wordsLeft(card, character) <= WORDS_LEFT_TO_TURN) turnAfterPause(card);
      return;
    }
    go(card - deck.index, 'voice');
  }

  function turnAfterPause(card) {
    deck.endOfCardTurn = setTimeout(() => {
      deck.endOfCardTurn = null;
      if (!voice.isListening || deck.index !== card) return;
      go(1, 'voice_pause');
    }, END_OF_CARD_PAUSE);
  }

  function listen() {
    deck.spoken = spokenDeck(deck.cards);
    voice.start(deck.spoken.text);
    renderFollow();
  }

  function setFollows(follows) {
    if (follows === deck.follows) return;
    trackFollowSwitch(follows, 'cards');
    if (follows) {
      deck.follows = true;
      deck.voicePlace = null;
      listen();
    } else {
      voice.stop();
      deck.follows = false;
      clearTimeout(deck.endOfCardTurn);
    }
    renderFollow();
  }

  /** After a session long enough to judge, ask how it went, whether or not it
   *  was stopped first. Not until the reader is done: never mid-read. */
  function finishFollowing() {
    const metrics = voice.finish();
    if (finishVoiceSession(metrics)) onVoiceSession?.(metrics);
  }

  function renderFollow() {
    const shown = canFollowVoice();
    el.followRow.hidden = !shown;
    if (shown) renderFollowSwitch(el.follow, el.allow, { on: deck.follows, status: voice.status });
  }

  el.follow.addEventListener('click', () => setFollows(!deck.follows));
  el.allow.addEventListener('click', () => voice.allow());

  /** Voice Control stops listening while Settings or the shortcuts are up, so
   *  no card turns, and listens again once they're closed. */
  function holdStill() {
    if (voice.isActive) voice.stop();
    clearTimeout(deck.endOfCardTurn);
  }

  function carryOn() {
    if (deck.open && deck.follows && !voice.isActive && !deck.ruler) listen();
  }

  function openSettings(group) {
    holdStill();
    onSettings?.(group, carryOn);
  }

  const next = () => go(1);
  const previous = () => go(-1);

  function startOver() {
    trackClick('start_over', 'cards');
    deck.index = 0;
    deck.voicePlace = null;
    voice.restart();
    render();
  }

  root.querySelector('[data-role="over"]').addEventListener('click', startOver);
  header.close.addEventListener('click', () => {
    trackClick('cards_close', 'cards');
    close();
  });
  header.shortcuts.addEventListener('click', () => {
    holdStill();
    onShortcuts?.('cards', carryOn);
  });
  header.settings.addEventListener('click', () => {
    trackClick('cards_settings', 'cards');
    openSettings('cards');
  });

  // Two fingers sideways on a trackpad turn the card, once per swipe.
  el.stage.addEventListener('wheel', (event) => {
    if (deck.ruler || Math.abs(event.deltaX) <= Math.abs(event.deltaY)) return;
    event.preventDefault();
    if (deck.swipeTimer === 'locked') return;
    deck.swipe += event.deltaX;
    clearTimeout(deck.swipeTimer);
    deck.swipeTimer = setTimeout(() => {
      deck.swipe = 0;
      deck.swipeTimer = null;
    }, 160);
    if (Math.abs(deck.swipe) > SWIPE_DISTANCE) {
      const by = deck.swipe > 0 ? 1 : -1;
      deck.swipe = 0;
      clearTimeout(deck.swipeTimer);
      deck.swipeTimer = 'locked';
      setTimeout(() => {
        deck.swipeTimer = null;
      }, 450);
      go(by);
    }
  }, { passive: false });

  function onKeyDown(event) {
    if (!deck.open || deck.ruler) return;
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (document.querySelector('.alert-layer, .sheet-layer')) return;
    const key = event.key;
    // Return presses a button reached with Tab, such as a dot.
    if (key === 'Enter' && event.target.closest?.('button:focus-visible')) return;
    if (key === 'Escape') {
      event.preventDefault();
      close();
    } else if (key === 'ArrowRight' || key === 'ArrowDown' || key === ' ' || key === 'PageDown' || key === 'Enter') {
      event.preventDefault();
      next();
    } else if (key === 'ArrowLeft' || key === 'ArrowUp' || key === 'PageUp' || key === 'Backspace') {
      event.preventDefault();
      previous();
    } else if (key === 'Home' || key === '0') {
      event.preventDefault();
      deck.index = 0;
      render();
    } else if (key === 'End') {
      event.preventDefault();
      deck.index = Math.max(deck.cards.length - 1, 0);
      render();
    }
  }

  function open({ text }) {
    deck.cards = cardsOf(text);
    if (!deck.cards.length) return false;
    deck.open = true;
    deck.index = 0;
    deck.openedAt = performance.now();
    deck.follows = false;
    deck.voicePlace = null;
    deck.spoken = null;
    deck.drag = null;
    deck.dragOffset = 0;
    root.classList.remove('is-dragging-card');
    clearPieces();
    voice.restart();
    renderTimerVisibility();
    renderFollow();
    root.hidden = false;
    placeStack();
    document.addEventListener('keydown', onKeyDown, true);
    track('cards_started', { card_count: deck.cards.length, word_count: wordCount(text), timer_duration: timerDuration('cards') });
    requestAnimationFrame(() => render());
    updateTimer();
    deck.timer = setInterval(updateTimer, 250);
    return true;
  }

  function close() {
    if (!deck.open) return;
    closeRuler();
    track('cards_closed', {
      elapsed_time: Math.floor((performance.now() - deck.openedAt) / 1000),
      cards_seen: Math.min(deck.index + 1, deck.cards.length),
    });
    finishFollowing();
    deck.follows = false;
    clearTimeout(deck.endOfCardTurn);
    void recording.close();
    deck.open = false;
    clearInterval(deck.timer);
    document.removeEventListener('keydown', onKeyDown, true);
    root.hidden = true;
    onClose?.();
  }

  /** The timer can be hidden from Settings. */
  function renderTimerVisibility() {
    el.timer.classList.toggle('is-gone', !settings.cardsShowsTimer);
  }

  return {
    open,
    close,
    next,
    previous,
    restart: () => {
      deck.index = 0;
      deck.openedAt = performance.now();
      deck.voicePlace = null;
      voice.restart();
      render();
      updateTimer();
    },
    isOpen: () => deck.open,
    openRuler,
    closeRuler,
    isRulerOpen: () => Boolean(deck.ruler),

    /** For tips: the places on this screen they point at. */
    spots: () => ({
      topCard: deck.pieces.get(deck.index)?.back || el.stack,
      voiceControl: canFollowVoice() ? el.follow : null,
      options: recording.buttons,
      settings: header.settings,
    }),

    restyle: () => {
      if (!deck.open) return;
      placeStack();
      clearPieces();
      render();
      renderTimerVisibility();
      renderFollow();
      recording.restyle();
    },
  };
}
