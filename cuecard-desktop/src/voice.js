/**
 * Voice Control: the readers listen to the reader and keep the script
 * with their voice, as on the iPhone. The computer recognizes the speech
 * (Apple's on a Mac, which never leaves it; Windows' own on Windows); here,
 * what's heard is found in the script.
 */

import { language, t } from './i18n.js';
import { onNative, voiceStart, voiceStop } from './native.js';
import { plainEmphasis, segments } from './parser.js';
import { isMac, openUrl, track, trackClick } from './tauri.js';
import { icon, iconMask } from './icons.js';
import { recordProblem } from './support.js';
import { escapeHtml } from './ui.js';

const segmenter = typeof Intl !== 'undefined' && Intl.Segmenter ? new Intl.Segmenter(undefined, { granularity: 'word' }) : null;

/** The words in `text`, each with where it starts and ends, in UTF-16 units
 *  as JavaScript strings count. */
export function wordsIn(text) {
  const words = [];
  if (segmenter) {
    for (const part of segmenter.segment(text)) {
      if (part.isWordLike) words.push({ word: part.segment, start: part.index, end: part.index + part.segment.length });
    }
    return words;
  }
  for (const match of text.matchAll(/[\p{L}\p{N}][\p{L}\p{N}'’]*/gu)) {
    words.push({ word: match[0], start: match.index, end: match.index + match[0].length });
  }
  return words;
}

/**
 * Arabic in its plainest spelling, which a script and the recognizer can each
 * write differently: without stretched lines, with the endings often swapped
 * for each other made the same, and with digits as 0 to 9. Its vowel marks and
 * hamzas on letters go with the accents of every language.
 */
const plainArabic = (word) =>
  word
    .replace(/\u0640/g, '') // The line that stretches a word
    .replace(/[\u0649\u06CC]/g, '\u064A') // Alef maksura and Persian yeh, as yeh
    .replace(/\u0629/g, '\u0647') // Teh marbuta, as heh
    .replace(/\u0671/g, '\u0627') // Alef wasla, as alef
    .replace(/\u06A9/g, '\u0643') // Persian kaf, as kaf
    .replace(/[\u0660-\u0669\u06F0-\u06F9]/g, (digit) => String(digit.charCodeAt(0) & 0xf));

/** A word as it's compared: no case, accents or width, letters and numbers only. */
export const normalized = (word) => {
  const plain = word.normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase();
  return (/[\u0600-\u06FF]/.test(plain) ? plainArabic(plain) : plain).replace(/[^\p{L}\p{N}]/gu, '');
};

const length = (word) => [...word].length;

/** The same word, allowing for a letter misheard in a longer one, or a word
 *  still being recognized. */
function matches(a, b) {
  if (a === b) return true;
  if (length(a) < 4 || length(b) < 4) return false;
  if (a.startsWith(b) || b.startsWith(a)) return true;
  if (length(a) !== length(b)) return false;
  const x = [...a];
  const y = [...b];
  let different = 0;
  for (let i = 0; i < x.length; i += 1) if (x[i] !== y[i]) different += 1;
  return different <= 1;
}

/** The most heard words found in the script stretch in the same order. */
function agreement(heard, script) {
  let previous = new Array(script.length + 1).fill(0);
  for (const word of heard) {
    const row = new Array(script.length + 1).fill(0);
    for (let j = 1; j <= script.length; j += 1) {
      row[j] = matches(script[j - 1], word) ? previous[j - 1] + 1 : Math.max(previous[j], row[j - 1]);
    }
    previous = row;
  }
  return previous[script.length] || 0;
}

/**
 * Finds where in the script the words just heard were said, from the latest
 * few words of what's been recognized.
 *
 * The words are matched in order against a stretch of the script around where
 * the reader was, allowing for words skipped, misheard or not read. Moving
 * back, or far ahead, takes more words in agreement than moving on a little
 * does, so a common word heard again doesn't throw the script about.
 */
export class VoiceTracker {
  constructor(text) {
    this.text = text;
    this.words = wordsIn(text)
      .map((w) => ({ word: normalized(w.word), start: w.start, end: w.end }))
      .filter((w) => w.word);
    /** The last word of the script matched; -1 before any. */
    this.current = -1;
  }

  get progress() {
    return this.words.length ? (this.current + 1) / this.words.length : 0;
  }

  reset() {
    this.current = -1;
  }

  /** Where the reading line goes after the current word: the start of the next one. */
  get characterAfterCurrent() {
    if (this.current + 1 < this.words.length) return this.words[this.current + 1].start;
    const last = this.words[this.words.length - 1];
    return last ? last.end : 0;
  }

  /** The reading line was moved by hand: carry on from the word it's at. */
  sync(character) {
    if (Math.abs(this.characterAfterCurrent - character) <= 2) return;
    // Everything before the reading line counts as read.
    let index = -1;
    for (let i = 0; i < this.words.length; i += 1) {
      if (this.words[i].start < character) index = i;
      else break;
    }
    this.current = index;
  }

  /** Match the latest heard words. Returns the character to bring to the
   *  reading line, if the voice has moved on. */
  advance(heard) {
    const tail = heard.slice(-8).map(normalized).filter(Boolean);
    if (!tail.length || !this.words.length) return null;

    const low = Math.max(0, this.current - 12);
    const high = Math.min(this.words.length - 1, this.current + 60);
    if (low > high) return null;

    const last = tail[tail.length - 1];
    let best = null;
    for (let end = low; end <= high; end += 1) {
      if (!matches(this.words[end].word, last)) continue;
      const start = Math.max(0, end - tail.length - 3);
      const stretch = this.words.slice(start, end + 1).map((w) => w.word);
      const score = agreement(tail, stretch);
      const needed = end < this.current || end > this.current + 20 ? Math.min(4, tail.length) : Math.min(3, tail.length);
      if (score < needed) continue;
      // Most in agreement; between equals, the nearest ahead of where the reader was.
      if (best) {
        const closer = Math.abs(end - (this.current + 1)) < Math.abs(best.index - (this.current + 1));
        if (!(score > best.score || (score === best.score && closer))) continue;
      }
      best = { index: end, score };
    }

    // A word or two on its own only counts right after where the reader is.
    if (!best || (tail.length < 3 && best.index > this.current + 3)) return null;
    if (best.index === this.current) return null;
    this.current = best.index;
    return this.characterAfterCurrent;
  }
}

const hasLetter = (word) => /[\p{L}\p{N}]/u.test(word);

/**
 * A deck's words as they're said, a blank line between cards, with where
 * each card's words start and its last word ends, for Voice Control to turn
 * the cards by.
 */
export function spokenDeck(cards) {
  let text = '';
  const starts = [];
  const ends = [];
  cards.forEach((card, index) => {
    if (index > 0) text += '\n\n';
    const words = String(card)
      .split('\n')
      .map((line) => segments(line).filter((s) => s.type === 'text').map((s) => plainEmphasis(s.value)).join(' '))
      .join('\n')
      .trim();
    const start = text.length;
    starts.push(start);
    text += words;
    const said = wordsIn(words).filter((w) => hasLetter(w.word));
    ends.push(start + (said.length ? said[said.length - 1].end : 0));
  });

  return {
    text,
    count: starts.length,

    /** Where reading picks up on a card: its first word. Past the last, the end. */
    start: (index) => (index < starts.length ? starts[index] : text.length),

    /**
     * The card to show once the voice reaches `character`, the start of the
     * word it expects next. When every word of a card has been said, that's
     * the card after it; after the last word, it's the number of cards.
     */
    card(character) {
      let reached = -1;
      for (let i = 0; i < starts.length; i += 1) if (ends[i] > starts[i] && starts[i] < character) reached = i;
      if (reached < 0) return 0;
      return character < ends[reached] ? reached : reached + 1;
    },

    /** How many of a card's words are still to be said from `character`. */
    wordsLeft(index, character) {
      if (index >= starts.length) return 0;
      const end = ends[index];
      const from = Math.min(Math.max(Math.floor(character), starts[index]), end);
      return wordsIn(text.slice(from, end)).filter((w) => hasLetter(w.word)).length;
    },
  };
}

/** Where the system's settings allow what Voice Control needs. */
const PRIVACY = isMac
  ? {
      microphone: { label: t('Allow Microphone'), url: 'x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone' },
      speech: { label: t('Allow Speech Recognition'), url: 'x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition' },
    }
  : {
      microphone: { label: t('Allow Microphone'), url: 'ms-settings:privacy-microphone' },
      speech: { label: t('Allow Speech Recognition'), url: 'ms-settings:privacy-speech' },
    };

/** A language's name for the reader, such as "Arabic", from its code. */
function languageName(code) {
  if (!code) return '';
  try {
    return new Intl.DisplayNames([language], { type: 'language' }).of(code) || code;
  } catch {
    return code;
  }
}

/** Long enough a session to be worth asking how it went. */
export const VOICE_FEEDBACK_SECONDS = 5;

/**
 * Listens and follows. `onProgress` gets each character of the script the
 * voice reaches; `readingCharacter` says where the reading line is now, so a
 * scroll or a card turned by hand is followed from where it left the script.
 * `onReturn` is called when the reader comes back from allowing the
 * microphone, to listen again. `recorderIsOpen` says whether the camera or the
 * audio recorder is, for a report.
 */
export function createVoiceFollower({ mode, onStatus, onProgress, readingCharacter, onReturn, recorderIsOpen }) {
  let tracker = null;
  /** idle, starting, downloading a `language`, listening, or unavailable with `reason`, and with what
   *  the system doesn't allow, if that's why, in `denied`. */
  let status = { state: 'idle' };
  let listeningSince = null;
  let stops = [];
  let metrics = freshMetrics();

  function freshMetrics() {
    return {
      mode, listenedSeconds: 0, wordsHeard: 0, moves: 0, progress: 0,
      // Only for a report, not for analytics.
      scriptLanguage: '', listeningLanguage: '', microphone: '', usedRecorder: false,
      /** What stopped the listening, or kept it from starting, each kind once. */
      problems: [],
    };
  }

  /** Keep what an event says about the session, for a report. */
  function noteDetails(event) {
    for (const key of ['scriptLanguage', 'listeningLanguage', 'microphone']) if (event[key]) metrics[key] = event[key];
    if (recorderIsOpen?.()) metrics.usedRecorder = true;
    if (event.status !== 'unavailable') return;
    const problem = `${event.reason || "couldn't start"}${event.detail ? ` (${event.detail})` : ''}`;
    if (!metrics.problems.includes(problem)) metrics.problems.push(problem);
    recordProblem(`Voice Control: ${problem}`);
  }

  /** Why it can't listen, in the app's language. */
  const reasonText = (event) => t(event.reason || "Voice Control couldn't start", languageName(event.language));

  function setStatus(next) {
    status = next;
    onStatus?.(status);
  }

  function heard(items) {
    if (!tracker || status.state !== 'listening') return;
    // Windows sends whole phrases; a language without spaces sends runs of words.
    const words = items.flatMap((item) => wordsIn(String(item)).map((w) => w.word));
    if (!words.length) return;
    if (recorderIsOpen?.()) metrics.usedRecorder = true;
    const reading = readingCharacter?.();
    if (Number.isFinite(reading)) tracker.sync(reading);
    metrics.wordsHeard = Math.max(metrics.wordsHeard, words.length);
    const character = tracker.advance(words);
    if (character !== null) {
      metrics.moves += 1;
      onProgress?.(character);
    }
    metrics.progress = tracker.progress;
  }

  function unsubscribe() {
    stops.forEach((stop) => stop());
    stops = [];
  }

  function endListening() {
    if (listeningSince !== null) metrics.listenedSeconds += (performance.now() - listeningSince) / 1000;
    listeningSince = null;
  }

  return {
    get status() {
      return status;
    },
    get isListening() {
      return status.state === 'listening';
    },
    get isActive() {
      return ['listening', 'starting', 'downloading'].includes(status.state);
    },

    /** Start listening for `text`, the script's words as they're read. */
    start(text) {
      if (this.isActive) return;
      if (tracker?.text !== text) tracker = new VoiceTracker(text);
      unsubscribe();
      stops = [
        onNative('voice', (event) => {
          noteDetails(event);
          if (event.status === 'listening') {
            if (listeningSince === null) listeningSince = performance.now();
            setStatus({ state: 'listening' });
          } else if (event.status === 'downloading') {
            setStatus({ state: 'downloading', language: languageName(event.language) });
          } else if (event.status === 'unavailable') {
            endListening();
            unsubscribe();
            track('follow_voice_unavailable', { mode, reason: event.reason || '' });
            // Only the teleprompter has a Play button to listen again with.
            const again = event.stopped && mode === 'teleprompter' ? `. ${t('Click Play.')}` : '';
            setStatus({ state: 'unavailable', reason: `${reasonText(event)}${again}`, denied: PRIVACY[event.denied] ? event.denied : null });
          } else if (event.status === 'idle' && status.state === 'listening') {
            endListening();
            setStatus({ state: 'idle' });
          }
        }),
        onNative('voice-words', (event) => heard(event.words || [])),
      ];
      setStatus({ state: 'starting' });
      void voiceStart(text);
    },

    /** Stop listening. What's been heard still counts toward the session. */
    stop() {
      endListening();
      unsubscribe();
      if (status.state !== 'idle') {
        void voiceStop();
        setStatus({ state: 'idle' });
      }
    },

    /** Open the system's settings where what Voice Control needs is allowed. */
    allow() {
      const page = PRIVACY[status.denied];
      if (!page) return;
      trackClick('follow_voice_allow', mode, { needs: status.denied });
      void openUrl(page.url);
      window.addEventListener('focus', () => {
        if (status.state === 'unavailable' && status.denied) onReturn?.();
      }, { once: true });
    },

    /** Back to the top: the next words are looked for from there. */
    restart() {
      tracker?.reset();
    },

    /** The session so far, and a fresh start for the next. */
    finish() {
      this.stop();
      const done = metrics;
      metrics = freshMetrics();
      return done;
    },
  };
}

/** A session as numbers, sent with every rating and report. */
export const voiceParameters = (metrics) => ({
  mode: metrics.mode,
  listened_seconds: Math.floor(metrics.listenedSeconds),
  words_heard: metrics.wordsHeard,
  moves: metrics.moves,
  progress_percent: Math.round(metrics.progress * 100),
});

/** Log a finished session, and say whether it's worth asking about. */
export function finishVoiceSession(metrics) {
  if (!metrics || (metrics.listenedSeconds <= 0 && metrics.moves === 0)) return false;
  track('follow_voice_session', voiceParameters(metrics));
  return metrics.listenedSeconds >= VOICE_FEEDBACK_SECONDS;
}

// =============================================================================
// THE CAPSULE
// =============================================================================

/**
 * Voice Control's capsule, over Play or under the cards: a microphone in
 * turning colours to start it, and a waveform that moves while it listens to
 * stop it. If it can't listen it says why instead, and a click puts that away.
 */
function followVoiceSwitchHtml({ on, status }) {
  if (!on) {
    return `<span class="ai-mic" style='--icon: ${iconMask('micFill')}'></span><span class="follow-text">${t('Start Voice Control')}</span>`;
  }
  // Allow beside it says the rest.
  if (status.denied) return `<span class="follow-off">${icon('xmark', 11, 2.4)}</span>`;
  if (status.state === 'unavailable') {
    return `<span class="follow-warning">${icon('warning', 15)}</span><span class="follow-text">${escapeHtml(status.reason)}</span><span class="follow-off">${icon('xmark', 10, 2.4)}</span>`;
  }
  if (status.state === 'downloading') {
    return `<span class="ai-icon is-downloading">${icon('update', 15)}</span><span class="follow-text">${escapeHtml(t('Downloading %@…', status.language))}</span><span class="follow-off">${icon('xmark', 10, 2.4)}</span>`;
  }
  const live = status.state === 'listening';
  return `<span class="ai-icon${live ? ' is-live' : ''}">${icon(status.state === 'idle' ? 'micSlash' : 'waveform', 15)}</span><span class="follow-text">${t('Stop Voice Control')}</span>`;
}

/** Draw the capsule on its button, named for what a click does, and `allow`
 *  beside it while the system doesn't let Voice Control listen. */
export function renderFollowSwitch(button, allow, { on, status }) {
  const page = on ? PRIVACY[status.denied] : null;
  allow.hidden = !page;
  if (page) {
    allow.innerHTML = `<span class="follow-warning">${icon('warning', 15)}</span><span class="follow-text">${page.label}</span>`;
    allow.title = status.reason;
  }
  button.classList.toggle('is-on', on);
  button.innerHTML = followVoiceSwitchHtml({ on, status });
  const label = on ? t('Stop Voice Control') : t('Start Voice Control');
  const problem = !on ? '' : status.state === 'unavailable' ? status.reason : status.state === 'downloading' ? t('Downloading %@…', status.language) : '';
  button.setAttribute('aria-label', problem ? `${label}. ${problem}` : label);
  button.title = problem || label;
}

export function trackFollowSwitch(on, screen) {
  trackClick(on ? `${screen}_follow_voice_on` : `${screen}_follow_voice_off`, screen);
}
