/**
 * Cards mode's viewer: one card at a time, turned with Back and Next, the
 * arrow keys, or a swipe on the trackpad.
 *
 * The time at the top counts down the cards timer, or up from when the deck
 * was opened when none is set, as on the phone.
 *
 * With Follow Me AI on, the cards turn themselves as the reader's voice
 * reaches the next one; the camera or the microphone can record a take.
 */

import { cards as cardsOf, formatTime, wordCount } from './parser.js';
import { settings, timerColor, timerDuration, timerStyle } from './settings.js';
import { cardHtml } from './ui.js';
import { hydrateImages } from './images.js';
import { icon } from './icons.js';
import { track, trackClick } from './tauri.js';
import { canFollowVoice } from './native.js';
import { createVoiceFollower, finishVoiceSession, followVoiceSwitchHtml, spokenDeck, trackFollowSwitch } from './voice.js';
import { createReaderRecording } from './recording.js';

/** Words a card can still have unheard when the reader pauses, and be done. */
const WORDS_LEFT_TO_TURN = 2;
const END_OF_CARD_PAUSE = 1000;

/** How much sideways scrolling counts as a swipe. */
const SWIPE_DISTANCE = 90;

export function createCardsViewer(root, { onClose, onShortcuts, onSettings, scriptId, onVoiceSession } = {}) {
  root.innerHTML = `
    <div class="prompter-bar" data-tauri-drag-region>
      <div class="prompter-bar-side" data-tauri-drag-region>
        <button class="glass-btn" data-role="close" aria-label="Close" title="Close (Esc)">${icon('xmark', 16)}</button>
        <div class="prompter-heading" data-tauri-drag-region>
          <span class="prompter-subtitle" data-tauri-drag-region></span>
        </div>
      </div>
      <span class="prompter-timer" data-tauri-drag-region>00:00</span>
      <div class="prompter-bar-side is-trailing" data-tauri-drag-region>
        <button class="glass-btn" data-role="shortcuts" aria-label="Keyboard Shortcuts" title="Keyboard Shortcuts">${icon('keyboard', 16)}</button>
      </div>
    </div>

    <div class="deck-dots" aria-hidden="true"></div>

    <div class="deck-stage">
      <div class="deck-card" aria-live="polite"><div class="deck-card-text"></div></div>
      <div class="deck-done" hidden>
        <span class="deck-done-icon">${icon('check', 30, 2.2)}</span>
        <h3 class="empty-title">All cards done</h3>
        <p class="empty-text">Press ← to bring the last card back, or start over.</p>
        <button class="filled-btn" data-role="over">Start Over</button>
      </div>
    </div>

    <div class="follow-row is-deck" hidden>
      <button class="follow-switch" data-role="follow"></button>
    </div>

    <div class="deck-controls">
      <button class="glass-btn is-round" data-role="back" aria-label="Previous Card" title="Previous card (←)">${icon('chevronLeft', 21)}</button>
      <button class="play-btn is-voice" data-role="listen" aria-label="Play" title="Play (Space)" hidden></button>
      <button class="deck-next" data-role="next"><span></span>${icon('chevronRight', 18, 2.2)}</button>
    </div>`;

  const el = {
    subtitle: root.querySelector('.prompter-subtitle'),
    timer: root.querySelector('.prompter-timer'),
    dots: root.querySelector('.deck-dots'),
    stage: root.querySelector('.deck-stage'),
    card: root.querySelector('.deck-card'),
    text: root.querySelector('.deck-card-text'),
    done: root.querySelector('.deck-done'),
    back: root.querySelector('[data-role="back"]'),
    next: root.querySelector('[data-role="next"]'),
    nextLabel: root.querySelector('[data-role="next"] span'),
    listen: root.querySelector('[data-role="listen"]'),
    followRow: root.querySelector('.follow-row'),
    follow: root.querySelector('[data-role="follow"]'),
    trailing: root.querySelector('.prompter-bar-side.is-trailing'),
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
    /** Follow Me AI is turning the cards. */
    follows: false,
    spoken: null,
    /** Where the voice reached in the deck's words, and the card it showed. */
    voicePlace: null,
    endOfCardTurn: null,
  };

  const voice = createVoiceFollower({
    mode: 'cards',
    onStatus: () => renderFollow(),
    onProgress: (character) => voiceReached(character),
    readingCharacter: () => readingCharacter(),
  });

  const recording = createReaderRecording({
    root,
    mode: 'cards',
    scriptId: () => scriptId?.() ?? 'draft-cards',
    onSettings: () => onSettings?.('recording'),
  });
  el.trailing.prepend(recording.buttons);

  const isDone = () => deck.index >= deck.cards.length;

  function render(direction = 0) {
    const total = deck.cards.length;
    el.done.hidden = !isDone();
    el.card.hidden = isDone();
    if (!isDone()) {
      el.text.innerHTML = cardHtml(deck.cards[deck.index]);
      el.text.style.fontSize = `${settings.cardsFontSize}px`;
      fit();
      hydrateImages(el.text, () => deck.open && !isDone() && fit());
      if (direction) {
        el.card.animate(
          [
            { transform: `translateX(${direction * 36}px)`, opacity: 0 },
            { transform: 'translateX(0)', opacity: 1 },
          ],
          { duration: 220, easing: 'cubic-bezier(0.32, 0.9, 0.36, 1)' }
        );
      }
    }

    el.subtitle.textContent = isDone() ? 'Done' : `Card ${deck.index + 1} of ${total}`;
    el.back.disabled = deck.index === 0;
    el.nextLabel.textContent = isDone() ? 'Done' : deck.index === total - 1 ? 'Finish' : 'Next';
    el.next.disabled = isDone();
    renderDots();
  }

  /** A card too long for the window shrinks to fit rather than being cut off. */
  function fit() {
    let size = settings.cardsFontSize;
    el.text.style.fontSize = `${size}px`;
    const room = el.card.clientHeight - 8;
    while (size > 12 && el.text.scrollHeight > room) {
      size -= 2;
      el.text.style.fontSize = `${size}px`;
    }
  }

  /** A dot a card. A long deck shows the dots around the card on top, the ones
   *  at either edge shrunk to say there are more. */
  function renderDots() {
    const total = deck.cards.length;
    const shown = 9;
    let from = 0;
    if (total > shown) from = Math.min(Math.max(deck.index - Math.floor(shown / 2), 0), total - shown);
    const to = Math.min(from + shown, total);
    const dots = [];
    for (let i = from; i < to; i += 1) {
      const edge = (i === from && from > 0) || (i === to - 1 && to < total);
      const state = isDone() || i === deck.index ? ' is-current' : i < deck.index ? ' is-past' : '';
      dots.push(`<span class="deck-dot${state}${edge ? ' is-edge' : ''}"></span>`);
    }
    el.dots.innerHTML = dots.join('');
    el.dots.hidden = total < 2;
  }

  function updateTimer() {
    const style = timerStyle('cards');
    const duration = timerDuration('cards');
    const elapsed = Math.floor((performance.now() - deck.openedAt) / 1000);
    const remaining = duration - elapsed;
    el.timer.textContent = formatTime(duration > 0 ? remaining : elapsed);
    el.timer.style.color = `var(--color-${timerColor(style, remaining, duration)})`;
  }

  function go(by, source = 'tap') {
    const next = Math.min(Math.max(deck.index + by, 0), deck.cards.length);
    if (next === deck.index) return;
    clearTimeout(deck.endOfCardTurn);
    deck.endOfCardTurn = null;
    deck.index = next;
    track('card_turn', { card_index: deck.index, total_cards: deck.cards.length, source });
    render(by);
  }

  // =============================================================================
  // FOLLOW ME AI
  // =============================================================================

  const canFollow = () => settings.followVoice && canFollowVoice();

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

  function toggleListening() {
    trackClick(voice.isActive ? 'cards_follow_voice_stop' : 'cards_follow_voice_listen', 'cards');
    if (voice.isActive) {
      voice.stop();
      clearTimeout(deck.endOfCardTurn);
    } else {
      listen();
    }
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
      finishFollowing();
      deck.follows = false;
      clearTimeout(deck.endOfCardTurn);
    }
    renderFollow();
  }

  function finishFollowing() {
    if (!deck.follows) return;
    const metrics = voice.finish();
    if (finishVoiceSession(metrics)) onVoiceSession?.(metrics);
  }

  function renderFollow() {
    const shown = canFollow();
    el.followRow.hidden = !shown;
    root.classList.toggle('has-follow', shown);
    el.listen.hidden = !(shown && deck.follows);
    if (!shown) return;
    el.follow.classList.toggle('is-on', deck.follows);
    el.follow.innerHTML = followVoiceSwitchHtml({ on: deck.follows, status: voice.status, waiting: !deck.voicePlace });
    el.follow.setAttribute('aria-label', deck.follows ? 'Turn Off Follow Me AI' : 'Turn On Follow Me AI');
    el.follow.title = el.follow.getAttribute('aria-label');
    el.listen.innerHTML = icon(voice.isActive ? 'pause' : 'play', 20);
    el.listen.setAttribute('aria-label', voice.isActive ? 'Pause' : 'Play');
  }

  el.follow.addEventListener('click', () => setFollows(!deck.follows));
  el.listen.addEventListener('click', toggleListening);

  const next = () => go(1);
  const previous = () => go(-1);

  function startOver() {
    trackClick('start_over', 'cards');
    deck.index = 0;
    deck.voicePlace = null;
    voice.restart();
    render(-1);
  }

  el.next.addEventListener('click', () => {
    trackClick('next_card', 'cards');
    next();
  });
  el.back.addEventListener('click', () => {
    trackClick('previous_card', 'cards');
    previous();
  });
  root.querySelector('[data-role="over"]').addEventListener('click', startOver);
  root.querySelector('[data-role="close"]').addEventListener('click', () => {
    trackClick('cards_close', 'cards');
    close();
  });
  root.querySelector('[data-role="shortcuts"]').addEventListener('click', () => onShortcuts?.('cards'));

  // Two fingers sideways on a trackpad turn the card, once per swipe.
  el.stage.addEventListener('wheel', (event) => {
    if (Math.abs(event.deltaX) <= Math.abs(event.deltaY)) return;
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
    if (!deck.open) return;
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (document.querySelector('.alert-layer, .sheet-layer')) return;
    const key = event.key;
    if (key === 'Escape') {
      event.preventDefault();
      close();
    } else if (key === ' ' && deck.follows) {
      event.preventDefault();
      toggleListening();
    } else if (key === 'ArrowRight' || key === 'ArrowDown' || key === ' ' || key === 'PageDown' || key === 'Enter') {
      event.preventDefault();
      next();
    } else if (key === 'ArrowLeft' || key === 'ArrowUp' || key === 'PageUp' || key === 'Backspace') {
      event.preventDefault();
      previous();
    } else if (key === 'Home' || key === '0') {
      event.preventDefault();
      deck.index = 0;
      render(-1);
    } else if (key === 'End') {
      event.preventDefault();
      deck.index = Math.max(deck.cards.length - 1, 0);
      render(1);
    }
  }

  const onResize = () => deck.open && !isDone() && fit();
  window.addEventListener('resize', onResize);

  function open({ text }) {
    deck.cards = cardsOf(text);
    if (!deck.cards.length) return false;
    deck.open = true;
    deck.index = 0;
    deck.openedAt = performance.now();
    deck.follows = false;
    deck.voicePlace = null;
    deck.spoken = null;
    voice.restart();
    renderTimerVisibility();
    renderFollow();
    root.hidden = false;
    document.addEventListener('keydown', onKeyDown, true);
    track('cards_started', { card_count: deck.cards.length, word_count: wordCount(text), timer_duration: timerDuration('cards') });
    requestAnimationFrame(() => render());
    updateTimer();
    deck.timer = setInterval(updateTimer, 250);
    return true;
  }

  function close() {
    if (!deck.open) return;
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
      render(-1);
      updateTimer();
    },
    isOpen: () => deck.open,
    restyle: () => {
      if (!deck.open) return;
      render();
      renderTimerVisibility();
      renderFollow();
      recording.restyle();
    },
    refreshFollow() {
      if (!deck.open) return;
      if (deck.follows && !canFollow()) setFollows(false);
      renderFollow();
    },
  };
}
