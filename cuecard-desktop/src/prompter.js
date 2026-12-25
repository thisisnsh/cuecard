/**
 * The prompter: the screen you present from.
 *
 * The script scrolls at a stated number of rendered lines a minute, counted
 * from the clock rather than the frame rate, and the line being read is held
 * on the reading line. Dragging the script moves where it scrolls from and
 * nothing else: the timer is the talk's, not the script's.
 *
 * As on the phone, the reading line can be moved with the guide in the margin,
 * `[anchor]`s are jumped between with the buttons at either end, and the text
 * can be flipped for a teleprompter's glass. The margins are set with a ruler
 * over the script, opened from Settings: the sides keep the words in from the
 * edges, and the top and bottom keep the reading line between them.
 *
 * With Voice Control on, the reader's voice moves the script instead of the
 * clock: the line being said is brought to the reading line, and the timer
 * starts with the first words. The camera or the microphone can record a take
 * while it's read.
 *
 * The script runs up behind the header and fades at the top of the window.
 * Everything at the bottom is one stack: any message, the recording time,
 * Voice Control, the recorder, then Play. While Play is hidden, whatever
 * stays up through a read drops into its place.
 */

import { t } from './i18n.js';
import { formatTime, wordCount } from './parser.js';
import { SCRIPT_MARGIN_RANGE, clamp, setSetting, settings, timerDuration, timerStage, timerStageColor, timerStyle } from './settings.js';
import { scriptHtml } from './ui.js';
import { hydrateImages } from './images.js';
import { icon } from './icons.js';
import { getStored, setStored, track, trackClick } from './tauri.js';
import { canFollowVoice } from './native.js';
import { createVoiceFollower, finishVoiceSession, renderFollowSwitch, trackFollowSwitch } from './voice.js';
import { createReaderRecording } from './recording.js';
import { readerBar, readerBarHtml } from './reader-bar.js';
import { areaRect, bottomShare, createRuler, readerArea, topShare } from './ruler.js';

/** Where the line being read sits with the guide turned off: just above centre. */
const DEFAULT_READING_LINE = 0.45;

/** How long the controls stay up after the pointer stops moving, while playing. */
const CONTROLS_LINGER = 2600;

/** How to get the controls back is said for a moment as they fade, the first
 *  few times only: by then it's known. */
const HINT_KEY = 'prompter_hints_shown';
const HINT_LIMIT = 3;
const HINT_TIME = 3000;

/** Lines from an anchor that still count as being on it. */
const ANCHOR_SLACK = 0.25;

/** How quickly the script eases to the line the voice reached, per second. */
const FOLLOW_EASING = 7;

/** The least room between the header and the line being read. */
const TOP_CLEARANCE = 28;

/** The widest the side margins go: the script keeps at least 40% of the width. */
const MARGIN_SHARE = 0.3;

/** Between a margin's edge and the reading line nearest it. */
const MARGIN_GAP = 4;

/** How far the script fades out past a top or bottom margin that's taken it
 *  clear of the header or the controls. */
const MARGIN_FADE = 20;

/**
 * @param scriptId Whose takes are recorded here.
 * @param onSettings Opens Settings at a group of them.
 * @param onVoiceSession Called with a Voice Control session worth asking about.
 * @param onRulerChange The margins ruler opened or closed.
 */
export function createPrompter(root, { onClose, onPlayStateChange, onShortcuts, onSettings, scriptId, onVoiceSession, onRulerChange } = {}) {
  root.innerHTML = `
    ${readerBarHtml()}

    <div class="prompter-stage">
      <div class="prompter-window"><div class="prompter-scroll" tabindex="-1"><div class="prompter-text"></div></div></div>
      <div class="reading-guide" hidden>
        <div class="reading-guide-rule"></div>
        <button class="reading-guide-handle" aria-label="${t('Reading Guide')}" title="${t('Drag to move the reading line')}">
          <svg width="12" height="16" viewBox="0 0 12 16" aria-hidden="true"><path d="M2 1.5 10.5 8 2 14.5Z" fill="currentColor"/></svg>
        </button>
      </div>
    </div>

    <div class="reader-dock">
      <div class="follow-row" hidden>
        <button class="follow-switch" data-role="start-now" hidden><span class="follow-text">${t('Start Now')}</span></button>
        <button class="follow-switch" data-role="allow" hidden></button>
        <button class="follow-switch" data-role="follow"></button>
      </div>

      <div class="prompter-controls">
        <button class="glass-btn is-round anchor-btn" data-role="prev-anchor" aria-label="${t('Previous Anchor')}" title="${t('Previous Anchor')} (←)">${icon('anchorPrev', 19)}</button>
        <div class="prompter-transport">
          <button class="glass-btn is-round" data-role="restart" aria-label="${t('Restart')}" title="${t('Restart')} (R)">${icon('restart', 19)}</button>
          <button class="play-btn is-large" data-role="play" aria-label="${t('Play')}" title="${t('Play')} (${t('Space')})">
            <span class="play-icon">${icon('play', 26)}</span>
            <span class="pause-icon" hidden>${icon('pause', 26)}</span>
            <span class="countdown-number" hidden></span>
          </button>
          <span class="transport-spacer"></span>
        </div>
        <button class="glass-btn is-round anchor-btn" data-role="next-anchor" aria-label="${t('Next Anchor')}" title="${t('Next Anchor')} (→)">${icon('anchorNext', 19)}</button>
      </div>
    </div>
    <p class="controls-hint">${t('Move the pointer for the controls')}</p>`;

  const header = readerBar(root);
  const el = {
    timer: header.timer,
    stage: root.querySelector('.prompter-stage'),
    scroll: root.querySelector('.prompter-scroll'),
    text: root.querySelector('.prompter-text'),
    guide: root.querySelector('.reading-guide'),
    handle: root.querySelector('.reading-guide-handle'),
    play: root.querySelector('[data-role="play"]'),
    playIcon: root.querySelector('.play-icon'),
    pauseIcon: root.querySelector('.pause-icon'),
    countdown: root.querySelector('.countdown-number'),
    restart: root.querySelector('[data-role="restart"]'),
    prevAnchor: root.querySelector('[data-role="prev-anchor"]'),
    nextAnchor: root.querySelector('[data-role="next-anchor"]'),
    dock: root.querySelector('.reader-dock'),
    followRow: root.querySelector('.follow-row'),
    follow: root.querySelector('[data-role="follow"]'),
    allow: root.querySelector('[data-role="allow"]'),
    startNow: root.querySelector('[data-role="start-now"]'),
    hint: root.querySelector('.controls-hint'),
  };

  const run = {
    open: false,
    source: 'script',
    text: '',
    playing: false,
    /** Seconds since the run began — the clock the timer and the script share. */
    elapsed: 0,
    elapsedAtStart: 0,
    startedAt: 0,
    /** The clock reading the script's first line sits at. Scrolling, nudging,
     *  anchors and a new slide move this; the talk's timer never budges. */
    scrollOrigin: 0,
    /** Whether the run has begun since the last restart. The countdown runs on
     *  the first play only; resuming from a pause starts straight away. */
    hasStarted: false,
    countingDown: false,
    countdownValue: 0,
    countdownTimer: null,
    lineOffsets: [],
    /** The line each anchor sits on, in order, with the top and the end. */
    anchorLines: [],
    hasAnchors: false,
    programmaticTop: -1,
    frame: null,
    idleTimer: null,
    /** The reading line's distance from the top of the stage, in pixels. */
    readingTop: 0,
    dragging: null,
    /** The margins ruler, while it's open, and the margins as an edge of it
     *  is dragged. */
    ruler: null,
    draggedArea: null,
    /** Voice Control is moving the script, rather than the clock. */
    follows: false,
    /** The line the voice reached, and the line on the reading line as the
     *  script eases there. */
    followTarget: 0,
    followShown: 0,
    /** Where in the spoken text the voice last reached, until the script is
     *  moved by hand. */
    followedCharacter: null,
    lastFrame: 0,
    /** The words as they're read: every text node but the cues', in order,
     *  with where each starts in `spoken.text`. */
    spoken: { text: '', nodes: [] },
  };

  const voice = createVoiceFollower({
    mode: 'teleprompter',
    onStatus: () => {
      renderFollow();
      // Back up once it stops listening, however that was, so Play is there
      // to carry on with.
      showControls();
    },
    onProgress: (character) => voiceReached(character),
    readingCharacter: () => readingCharacter(),
    recorderIsOpen: () => recording.isOpen(),
    onReturn: () => {
      if (run.open && run.follows && !voice.isActive && !run.ruler) listen();
    },
  });

  const recording = createReaderRecording({
    root,
    mode: 'teleprompter',
    scriptId: () => scriptId?.() ?? 'draft-teleprompter',
    reader: {
      syncs: true,
      play: () => play(),
      pause: () => pause(),
      isPlaying: () => run.playing || run.countingDown,
    },
    onSettings: (panel) => openSettings(panel),
  });
  header.trailing.prepend(recording.buttons);
  el.dock.prepend(recording.status);
  el.followRow.after(recording.bar);

  // =============================================================================
  // RENDERING
  // =============================================================================

  const lineHeight = () => settings.fontSize * 1.38;

  function render() {
    el.text.style.fontSize = `${settings.fontSize}px`;
    // Left follows the script's language, as the teleprompter always has.
    el.text.style.textAlign = settings.textAlignment === 'left' ? 'start' : settings.textAlignment;
    // The script alone: the background, the camera and the guide stay as they are.
    el.text.style.opacity = String(settings.textVisibility);
    el.text.innerHTML = scriptHtml(run.text);
    mapSpokenText();
    applyFlip();
    applyMargin();
    layout();
    // A picture takes its room once it's loaded, so the lines move under it.
    hydrateImages(el.text, () => {
      if (run.open) layout();
    });
  }

  /** The words as they're said: the text without its cues, a node at a time. */
  function mapSpokenText() {
    const nodes = [];
    let text = '';
    const walker = document.createTreeWalker(el.text, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (node.parentElement?.closest('.cue')) continue;
      if (text) text += ' ';
      nodes.push({ node, start: text.length });
      text += node.nodeValue;
    }
    run.spoken = { text, nodes };
  }

  // =============================================================================
  // MARGINS
  // =============================================================================

  /** How tall the header is, over the top of the script. */
  const headerHeight = () => header.bar.offsetHeight;

  /** How far the script fades at the bottom, with more room where Voice
   *  Control sits over the buttons. At the top it fades behind the header. */
  function bottomFade() {
    const room = el.stage.clientHeight - headerHeight();
    return Math.round(canFollow() ? clamp(room * 0.3, [96, 150]) : clamp(room * 0.2, [56, 96]));
  }

  /** Where the script shows, with the margins as saved: in the room between
   *  the header and the controls. The sides keep at least 40% of the width,
   *  and the top and bottom, three lines. */
  function savedArea() {
    const width = el.stage.clientWidth;
    const height = el.stage.clientHeight;
    const lowest = SCRIPT_MARGIN_RANGE[0];
    const highest = Math.max(lowest, Math.min(SCRIPT_MARGIN_RANGE[1], width * MARGIN_SHARE));
    const top = headerHeight();
    return readerArea({
      bounds: { x: lowest, y: top, width: Math.max(width - 2 * lowest, 0), height: Math.max(height - top - bottomFade(), 0) },
      minimum: { width: Math.max(width - 2 * highest, 0), height: Math.ceil(lineHeight() * 3) + 8 },
      side: settings.scriptMargin - lowest,
      topShare: settings.scriptTopMargin,
      bottomShare: settings.scriptBottomMargin,
    });
  }

  /** The same, with an edge being dragged where it is now. */
  const area = () => run.draggedArea || savedArea();

  /** The script in from the sides, and fading out past the top and bottom
   *  margins: behind the header and the controls, as far as a margin hasn't
   *  taken it clear of them. */
  function applyMargin() {
    const current = area();
    const rect = areaRect(current);
    const margin = Math.round(rect.x);
    el.text.style.paddingLeft = `${margin}px`;
    el.text.style.paddingRight = `${margin}px`;
    root.style.setProperty('--script-margin', `${margin}px`);

    const head = headerHeight();
    const room = bottomFade();
    const topFade = Math.max(head - current.top, MARGIN_FADE);
    const bottomFadeHeight = Math.max(room - current.bottom, MARGIN_FADE);
    // From the top of the window: clear, then the script at full strength.
    root.style.setProperty('--fade-top-clear', `${Math.round(head + current.top - topFade)}px`);
    root.style.setProperty('--fade-top-solid', `${Math.round(head + current.top)}px`);
    // From the bottom of it: the same, the other way up.
    root.style.setProperty('--fade-bottom-solid', `${Math.round(room + current.bottom)}px`);
    root.style.setProperty('--fade-bottom-clear', `${Math.round(room + current.bottom - bottomFadeHeight)}px`);
  }

  /** Keep the margin of the edge that was moved. The others stay as they're
   *  saved, even where this window has no room for them. */
  function saveMargin(moved, edge) {
    if (edge === 'top') void setSetting('scriptTopMargin', topShare(moved), { track: false });
    else if (edge === 'bottom') void setSetting('scriptBottomMargin', bottomShare(moved), { track: false });
    else void setSetting('scriptMargin', Math.round(areaRect(moved).x), { track: false });
  }

  /** The ruler over the script, from Settings. The buttons step aside, and
   *  nothing under it moves until Done. */
  function openRuler() {
    if (!run.open || run.ruler) return;
    holdStill();
    root.classList.add('is-adjusting-margins');
    run.ruler = createRuler(root, {
      screen: 'teleprompter',
      area: savedArea,
      onDrag: (dragged) => {
        run.draggedArea = dragged;
        applyMargin();
        layout();
      },
      onChange: (moved, edge) => {
        saveMargin(moved, edge);
        applyMargin();
        layout();
      },
      onDone: () => {
        trackClick('teleprompter_margins_done', 'teleprompter');
        closeRuler();
      },
    });
    onRulerChange?.(true);
  }

  function closeRuler() {
    if (!run.ruler) return;
    run.ruler.remove();
    run.ruler = null;
    run.draggedArea = null;
    root.classList.remove('is-adjusting-margins');
    applyMargin();
    layout();
    showControls();
    onRulerChange?.(false);
  }

  function applyFlip() {
    const x = settings.mirrorsText ? -1 : 1;
    const y = settings.flipsTextVertically ? -1 : 1;
    el.scroll.style.transform = x === 1 && y === 1 ? '' : `scale(${x}, ${y})`;
  }

  /**
   * The highest and lowest the reading line goes: clear of the header and of
   * the bottom fade, and between the top and bottom margins. Measured down
   * the script, as the reading line is: flipped upside down, that's up from
   * the bottom of the window.
   */
  function readingBounds() {
    const height = el.stage.clientHeight;
    const rect = areaRect(area());
    const clearTop = headerHeight() + TOP_CLEARANCE;
    const clearBottom = height - bottomFade() - lineHeight() - 70;
    let top;
    let bottom;
    if (settings.flipsTextVertically) {
      top = Math.max(clearTop, height - (rect.y + rect.height) + MARGIN_GAP);
      bottom = Math.min(clearBottom, height - rect.y - lineHeight());
    } else {
      top = Math.max(clearTop, rect.y + MARGIN_GAP);
      bottom = Math.min(clearBottom, rect.y + rect.height - lineHeight());
    }
    return [top, Math.max(bottom, top)];
  }

  /** Where the line being read starts, from the top of the script. With the
   *  guide off, just above the middle of the room the margins leave. */
  function readingTop() {
    const [min, max] = readingBounds();
    if (!settings.showsReadingGuide) {
      const height = el.stage.clientHeight;
      const current = area();
      const rect = areaRect(current);
      const fade = Math.max(bottomFade() - current.bottom, MARGIN_FADE);
      const start = settings.flipsTextVertically ? height - (rect.y + rect.height) - fade : rect.y;
      const end = settings.flipsTextVertically ? height - rect.y : rect.y + rect.height + fade;
      return Math.round(clamp(start + (end - start) * DEFAULT_READING_LINE, [min, max]));
    }
    return Math.round(min + (max - min) * settings.readingGuidePosition);
  }

  /** The script is inset from the top by exactly the reading line's distance,
   *  so a line's scroll target is simply its own position in the text. */
  function layout() {
    const height = el.stage.clientHeight;
    run.readingTop = readingTop();
    el.text.style.paddingTop = `${run.readingTop}px`;
    el.text.style.paddingBottom = `${Math.max(height - run.readingTop, 0)}px`;
    measure();
    placeGuide(run.readingTop);
  }

  /** The guide on the line being read, where it shows once flipped. */
  function placeGuide(top) {
    el.guide.hidden = !settings.showsReadingGuide;
    if (el.guide.hidden) return;
    const height = el.stage.clientHeight;
    const center = top + lineHeight() / 2;
    const shown = settings.flipsTextVertically ? height - center : center;
    el.guide.style.top = `${shown}px`;
    el.guide.classList.toggle('is-mirrored', settings.mirrorsText);
  }

  /**
   * One entry per line the script actually wraps into at this size, and the
   * line each anchor sits on.
   *
   * The rects have to come from the text nodes themselves. A range over the
   * whole container reports one rect per *element*, so a paragraph — however
   * many lines it wrapped into — would measure as a single line, and a script
   * of one paragraph would have nowhere to scroll to at all.
   */
  /** Where a rect sits in the script, from its first line, the right way up. */
  function positioner() {
    const flipY = settings.flipsTextVertically;
    const textBox = el.text.getBoundingClientRect();
    const padding = parseFloat(getComputedStyle(el.text).paddingTop || '0');
    // Flipped, the rects come back upside down; measuring from the bottom edge
    // reads them the right way up.
    return (rect) => (flipY ? textBox.bottom - rect.bottom : rect.top - textBox.top) - padding;
  }

  function measure() {
    const offsets = [];
    const position = positioner();

    const rects = [];
    const walker = document.createTreeWalker(el.text, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (!node.nodeValue.trim()) continue;
      range.selectNodeContents(node);
      for (const rect of range.getClientRects()) {
        if (rect.height > 0) rects.push({ top: position(rect), height: rect.height });
      }
    }

    // A picture is read as a few lines, so the script doesn't race past it:
    // more for a tall one than a wide one, as on the phone.
    for (const frame of el.text.querySelectorAll('.script-image')) {
      const rect = frame.getBoundingClientRect();
      if (rect.height <= 0) continue;
      const lines = Math.max(2, Math.min(8, Math.round((4 * rect.height) / Math.max(rect.width, 1))));
      const slice = rect.height / lines;
      const top = position(rect);
      for (let i = 0; i < lines; i += 1) rects.push({ top: top + i * slice, height: slice - 0.5 });
    }
    rects.sort((a, b) => a.top - b.top);

    let bottom = -Infinity;
    for (const rect of rects) {
      // A cue is set smaller than the words around it, so two rects on one line
      // have different tops. Overlapping rects are the same line.
      if (rect.top >= bottom - 2) {
        offsets.push(rect.top);
        bottom = rect.top + rect.height;
      } else {
        offsets[offsets.length - 1] = Math.min(offsets[offsets.length - 1], rect.top);
        bottom = Math.max(bottom, rect.top + rect.height);
      }
    }
    run.lineOffsets = offsets;

    // Anchors: each marker's line, then the top and the end of the script.
    const marks = [...el.text.querySelectorAll('.anchor-mark')].map((mark) => {
      const rect = mark.getBoundingClientRect();
      return Math.round(lineForOffset(position(rect) + rect.height / 2 - lineHeight() / 2));
    });
    run.hasAnchors = marks.length > 0;
    const last = Math.max(offsets.length - 1, 0);
    run.anchorLines = [...new Set([0, ...marks, last])].sort((a, b) => a - b);
    updateAnchorButtons();
  }

  const maxScroll = () => Math.max(el.scroll.scrollHeight - el.scroll.clientHeight, 0);

  /** Where the script has to sit for `line` to be on the reading line. */
  function offsetForLine(line) {
    const offsets = run.lineOffsets;
    if (offsets.length === 0) return 0;
    const position = Math.min(Math.max(line, 0), offsets.length - 1);
    const index = Math.min(Math.floor(position), offsets.length - 2);
    if (index < 0) return offsets[0];
    return offsets[index] + (offsets[index + 1] - offsets[index]) * (position - index);
  }

  /** The line sitting on the reading line, for a script at `offset`. */
  function lineForOffset(offset) {
    const offsets = run.lineOffsets;
    if (offsets.length < 2) return 0;
    if (offset <= offsets[0]) return 0;
    for (let i = 0; i < offsets.length - 1; i += 1) {
      if (offset < offsets[i + 1]) {
        const span = offsets[i + 1] - offsets[i] || 1;
        return i + (offset - offsets[i]) / span;
      }
    }
    return offsets.length - 1;
  }

  // The flip is a transform on the scroller, so its own scroll position means
  // what it always does: the script just shows upside down, running down.
  const scrollTopFor = (target) => target;
  const targetForScrollTop = (top) => top;

  // =============================================================================
  // THE CLOCK
  // =============================================================================

  const scrollElapsed = () => Math.max(run.elapsed - run.scrollOrigin, 0);
  const clockLine = () => (scrollElapsed() * settings.linesPerMinute) / 60;
  /** The line on the reading line: the clock's, or the voice's. */
  const currentLine = () => (run.follows ? run.followShown : clockLine());

  function applyScroll() {
    const target = Math.min(Math.max(offsetForLine(currentLine()), 0), maxScroll());
    const top = scrollTopFor(target);
    if (Math.abs(el.scroll.scrollTop - top) < 0.5) {
      run.programmaticTop = el.scroll.scrollTop;
      return;
    }
    el.scroll.scrollTop = top;
    run.programmaticTop = el.scroll.scrollTop;
  }

  function updateTimer() {
    const style = timerStyle('teleprompter');
    const duration = timerDuration('teleprompter');

    if (run.countingDown) {
      el.timer.textContent = formatTime(run.countdownValue);
      el.timer.style.color = timerStageColor('normal');
      return;
    }

    const elapsed = Math.floor(run.elapsed);
    const remaining = duration - elapsed;
    el.timer.textContent = formatTime(duration > 0 ? remaining : elapsed);
    el.timer.style.color = timerStageColor(timerStage(style, remaining, duration));
  }

  let lastAnchorCheck = 0;
  function tick(now) {
    if (run.playing) run.elapsed = run.elapsedAtStart + (performance.now() - run.startedAt) / 1000;
    if (run.follows) {
      const seconds = run.lastFrame ? Math.min((now - run.lastFrame) / 1000, 0.1) : 0;
      const gap = run.followTarget - run.followShown;
      run.followShown = Math.abs(gap) < 0.002 ? run.followTarget : run.followShown + gap * (1 - Math.exp(-FOLLOW_EASING * seconds));
    }
    run.lastFrame = now;
    updateTimer();
    applyScroll();
    if (now - lastAnchorCheck > 250) {
      lastAnchorCheck = now;
      updateAnchorButtons();
    }
    run.frame = requestAnimationFrame(tick);
  }

  function startLoop() {
    if (run.frame === null) run.frame = requestAnimationFrame(tick);
  }

  function stopLoop() {
    if (run.frame !== null) cancelAnimationFrame(run.frame);
    run.frame = null;
  }

  // =============================================================================
  // TRANSPORT
  // =============================================================================

  function beginPlaying() {
    track('teleprompter_play');
    run.playing = true;
    run.hasStarted = true;
    run.elapsedAtStart = run.elapsed;
    run.startedAt = performance.now();
    updateTransport();
    renderFollow();
    scheduleIdle();
  }

  function startCountdown() {
    run.countingDown = true;
    run.countdownValue = settings.countdownSeconds;
    updateTransport();
    renderFollow();
    updateTimer();

    run.countdownTimer = setInterval(() => {
      run.countdownValue -= 1;
      if (run.countdownValue <= 0) {
        stopCountdown();
        beginPlaying();
        return;
      }
      updateTransport();
      updateTimer();
    }, 1000);
  }

  function stopCountdown() {
    clearInterval(run.countdownTimer);
    run.countdownTimer = null;
    run.countingDown = false;
  }

  /** Start without waiting out the countdown. */
  function skipCountdown() {
    if (!run.countingDown) return;
    trackClick('countdown_skip', 'teleprompter');
    stopCountdown();
    beginPlaying();
  }

  function play() {
    if (run.follows) {
      if (!voice.isActive) listen();
      return;
    }
    if (run.playing || run.countingDown) return;
    // Notes arriving from Slides are driven by the deck, not by someone stepping
    // back from the keyboard, so there is nothing to wait for.
    const wants = settings.countdownSeconds > 0 && !run.hasStarted && run.source === 'script';
    if (wants) startCountdown();
    else beginPlaying();
    recording.readerPlayed();
    onPlayStateChange?.(true);
  }

  function pause() {
    if (run.follows && voice.isActive) voice.stop();
    if (run.countingDown) {
      stopCountdown();
      updateTransport();
      renderFollow();
      updateTimer();
      recording.readerPaused();
      onPlayStateChange?.(false);
      return;
    }
    if (!run.playing) return;
    track('teleprompter_pause');
    run.playing = false;
    updateTransport();
    renderFollow();
    showControls();
    recording.readerPaused();
    onPlayStateChange?.(false);
  }

  function togglePlay() {
    if (run.follows) {
      trackClick(voice.isActive ? 'teleprompter_follow_voice_stop' : 'teleprompter_follow_voice_listen', 'teleprompter');
      if (voice.isActive) pause();
      else play();
      return;
    }
    if (run.playing || run.countingDown) pause();
    else play();
  }

  function restart() {
    track('teleprompter_restart');
    stopCountdown();
    if (voice.isActive) voice.stop();
    voice.restart();
    run.playing = false;
    run.hasStarted = false;
    run.elapsed = 0;
    run.scrollOrigin = 0;
    run.followTarget = 0;
    run.followShown = 0;
    run.followedCharacter = null;
    el.scroll.scrollTop = scrollTopFor(0);
    run.programmaticTop = el.scroll.scrollTop;
    updateTransport();
    updateTimer();
    renderFollow();
    showControls();
    recording.readerPaused();
    onPlayStateChange?.(false);
  }

  /** During the countdown Play shows the seconds left, in the countdown's
   *  colour, and still pauses while it does. Following a voice, Play and
   *  Pause start and stop listening, and glow to say so. */
  function updateTransport() {
    const running = run.follows ? voice.isActive : run.playing || run.countingDown;
    el.play.classList.toggle('is-voice', run.follows);
    el.playIcon.hidden = running;
    el.pauseIcon.hidden = !running || run.countingDown;
    el.countdown.hidden = !run.countingDown;
    el.play.classList.toggle('is-counting', run.countingDown);
    if (run.countingDown) {
      el.countdown.textContent = String(run.countdownValue);
      el.countdown.style.color = timerStageColor('normal');
    }
    el.play.setAttribute('aria-label', run.countingDown ? t('Starting in %lld, Pause', run.countdownValue) : running ? t('Pause') : t('Play'));
    el.play.title = running ? `${t('Pause')} (${t('Space')})` : `${t('Play')} (${t('Space')})`;
  }

  // =============================================================================
  // ANCHORS
  // =============================================================================

  function anchorTarget(forward) {
    const line = currentLine();
    const lines = run.anchorLines;
    if (forward) return lines.find((l) => l > line + ANCHOR_SLACK) ?? null;
    for (let i = lines.length - 1; i >= 0; i -= 1) if (lines[i] < line - ANCHOR_SLACK) return lines[i];
    return null;
  }

  /** Jump to the next `[anchor]`, or back to the one before. The top and the
   *  end of the script count as anchors. The clock is left where it is. */
  function jumpToAnchor(forward) {
    const target = anchorTarget(forward);
    if (target === null) return;
    trackClick(forward ? 'next_anchor' : 'previous_anchor', 'teleprompter');
    moveTo(target);
    updateAnchorButtons();
    showControls();
  }

  /** Put `line` on the reading line by hand, the clock left where it is. */
  function moveTo(line) {
    if (run.follows) {
      run.followTarget = line;
      run.followedCharacter = null;
      return;
    }
    const seconds = settings.linesPerMinute > 0 ? (line * 60) / settings.linesPerMinute : 0;
    run.scrollOrigin = run.elapsed - seconds;
  }

  function updateAnchorButtons() {
    // Kept in the row while there are none, so Play stays in the middle.
    el.prevAnchor.classList.toggle('is-gone', !run.hasAnchors);
    el.nextAnchor.classList.toggle('is-gone', !run.hasAnchors);
    if (!run.hasAnchors) return;
    el.prevAnchor.disabled = anchorTarget(false) === null;
    el.nextAnchor.disabled = anchorTarget(true) === null;
  }

  // =============================================================================
  // CONTROLS THAT GET OUT OF THE WAY
  // =============================================================================

  /** The script is moving at its set speed, or the voice is being listened
   *  for: the controls fade until the pointer brings them back. */
  const isReading = () => (run.follows ? voice.isListening : run.playing);

  function showControls() {
    root.classList.remove('is-idle');
    hideHint();
    scheduleIdle();
  }

  let hintsShown = HINT_LIMIT;
  void getStored(HINT_KEY).then((shown) => {
    hintsShown = Number(shown) || 0;
  });
  let hintTimer = null;

  /** Not where something stays up in the controls' place. */
  function showHint() {
    if (hintsShown >= HINT_LIMIT || run.follows || root.classList.contains('has-recorder')) return;
    hintsShown += 1;
    void setStored(HINT_KEY, hintsShown);
    el.hint.classList.add('is-shown');
    hintTimer = setTimeout(hideHint, HINT_TIME);
  }

  function hideHint() {
    clearTimeout(hintTimer);
    el.hint.classList.remove('is-shown');
  }

  function scheduleIdle() {
    clearTimeout(run.idleTimer);
    if (!isReading()) return;
    run.idleTimer = setTimeout(() => {
      root.classList.add('is-idle');
      showHint();
    }, CONTROLS_LINGER);
  }

  // =============================================================================
  // SCRUBBING, NUDGING AND THE GUIDE
  // =============================================================================

  el.scroll.addEventListener('scroll', () => {
    if (!run.open) return;
    // Ours, not the reader's.
    if (Math.abs(el.scroll.scrollTop - run.programmaticTop) < 1) return;

    // Reading carries on from the line left on the reading line: the script's
    // own position moves, and the talk's clock keeps its own count.
    const line = lineForOffset(targetForScrollTop(el.scroll.scrollTop));
    if (run.follows) {
      // Following a voice, it carries on from here too: the next words are
      // looked for after this line.
      run.followTarget = line;
      run.followShown = line;
      run.followedCharacter = null;
    } else {
      const target = settings.linesPerMinute > 0 ? (line * 60) / settings.linesPerMinute : 0;
      run.scrollOrigin = run.elapsed - target;
    }
    run.programmaticTop = el.scroll.scrollTop;
    showControls();
  });

  /** Move the script by whole lines, leaving the clock where it is. */
  function nudge(lines) {
    if (run.follows) {
      run.followTarget = Math.max(run.followTarget + lines, 0);
      run.followedCharacter = null;
      return;
    }
    const seconds = settings.linesPerMinute > 0 ? (lines * 60) / settings.linesPerMinute : 0;
    run.scrollOrigin = Math.min(run.scrollOrigin - seconds, run.elapsed);
  }

  // =============================================================================
  // VOICE CONTROL
  // =============================================================================

  const canFollow = () => run.source === 'script' && canFollowVoice();

  /** The line a character of the spoken text is on, or null. */
  function lineOfCharacter(character) {
    const { nodes } = run.spoken;
    if (!nodes.length) return null;
    let low = 0;
    let high = nodes.length - 1;
    while (low < high) {
      const mid = Math.ceil((low + high) / 2);
      if (nodes[mid].start <= character) low = mid;
      else high = mid - 1;
    }
    const { node, start } = nodes[low];
    const offset = Math.min(Math.max(Math.floor(character - start), 0), Math.max(node.nodeValue.length - 1, 0));
    const range = document.createRange();
    range.setStart(node, offset);
    range.setEnd(node, Math.min(offset + 1, node.nodeValue.length));
    const rect = [...range.getClientRects()].find((r) => r.height > 0) || range.getBoundingClientRect();
    if (!rect || rect.height <= 0) return null;
    return lineForOffset(positioner()(rect) + 1);
  }

  /** The first character on `line` or after it. */
  function characterForLine(line) {
    const length = run.spoken.text.length;
    let low = 0;
    let high = length;
    while (low < high) {
      const mid = Math.floor((low + high) / 2);
      const at = lineOfCharacter(mid);
      if (at !== null && at < line - 0.01) low = mid + 1;
      else high = mid;
    }
    return low;
  }

  /** Where the reading line is in the spoken text, for the voice to carry on from. */
  function readingCharacter() {
    if (run.followedCharacter !== null) return run.followedCharacter;
    return characterForLine(Math.round(currentLine()));
  }

  /** The voice reached `character`: bring its line to the reading line. */
  function voiceReached(character) {
    if (!run.follows) return;
    // The first words said start the clock, without a countdown: the
    // reader has already begun.
    if (!run.playing) {
      beginPlaying();
      recording.readerPlayed();
      onPlayStateChange?.(true);
    }
    run.followedCharacter = character;
    const line = lineOfCharacter(character);
    if (line !== null) run.followTarget = Math.floor(line + 1e-6);
  }

  function listen() {
    voice.start(run.spoken.text);
    // Picking up again after a stop carries the clock on at once.
    if (run.hasStarted && !run.playing) {
      beginPlaying();
      recording.readerPlayed();
      onPlayStateChange?.(true);
    }
    updateTransport();
    renderFollow();
  }

  function setFollows(follows) {
    if (follows === run.follows) return;
    trackFollowSwitch(follows, 'teleprompter');
    if (follows) {
      pause();
      run.followShown = Math.round(clockLine());
      run.followTarget = run.followShown;
      run.followedCharacter = null;
      run.follows = true;
      listen();
    } else {
      voice.stop();
      pause();
      // The clock carries on from the line the voice left on the reading line.
      const seconds = settings.linesPerMinute > 0 ? (run.followShown * 60) / settings.linesPerMinute : 0;
      run.scrollOrigin = run.elapsed - seconds;
      run.follows = false;
    }
    updateTransport();
    renderFollow();
    showControls();
  }

  /** After a session long enough to judge, ask how it went, whether or not it
   *  was stopped first. Not until the reader is done: never mid-read. */
  function finishFollowing() {
    const metrics = voice.finish();
    if (finishVoiceSession(metrics)) onVoiceSession?.(metrics);
  }

  function renderFollow() {
    const shown = canFollow();
    // The countdown can be skipped from the same place.
    el.followRow.hidden = !shown && !run.countingDown;
    el.startNow.hidden = !run.countingDown;
    el.follow.hidden = !shown || run.countingDown;
    el.allow.hidden = true;
    root.classList.toggle('has-follow', shown);
    root.classList.toggle('is-following', run.follows);
    if (!shown) return;
    renderFollowSwitch(el.follow, el.allow, { on: run.follows, status: voice.status });
    updateTransport();
  }

  el.follow.addEventListener('click', () => setFollows(!run.follows));
  el.allow.addEventListener('click', () => voice.allow());
  el.startNow.addEventListener('click', skipCountdown);

  /** The guide follows the pointer while it's dragged; the script lines up
   *  with it once it's let go. */
  el.handle.addEventListener('pointerdown', (event) => {
    event.preventDefault();
    el.handle.setPointerCapture(event.pointerId);
    run.dragging = { startY: event.clientY, startTop: run.readingTop };
    root.classList.add('is-dragging-guide');
  });

  el.handle.addEventListener('pointermove', (event) => {
    if (!run.dragging) return;
    const delta = (event.clientY - run.dragging.startY) * (settings.flipsTextVertically ? -1 : 1);
    const [min, max] = readingBounds();
    placeGuide(clamp(run.dragging.startTop + delta, [min, max]));
  });

  const endDrag = (event) => {
    if (!run.dragging) return;
    const delta = (event.clientY - run.dragging.startY) * (settings.flipsTextVertically ? -1 : 1);
    const [min, max] = readingBounds();
    const top = clamp(run.dragging.startTop + delta, [min, max]);
    run.dragging = null;
    root.classList.remove('is-dragging-guide');
    trackClick('reading_guide_drag', 'teleprompter');
    void setSetting('readingGuidePosition', max > min ? (top - min) / (max - min) : 0, { track: false });
    layout();
  };
  el.handle.addEventListener('pointerup', endDrag);
  el.handle.addEventListener('pointercancel', endDrag);

  /** ↑ and ↓ move the guide a line at a time from the keyboard. */
  el.handle.addEventListener('keydown', (event) => {
    if (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') return;
    event.preventDefault();
    event.stopPropagation();
    const [min, max] = readingBounds();
    const step = max > min ? lineHeight() / (max - min) : 0;
    const by = (event.key === 'ArrowDown') !== settings.flipsTextVertically ? step : -step;
    void setSetting('readingGuidePosition', clamp(settings.readingGuidePosition + by, [0, 1]), { track: false });
    layout();
  });

  // What moves under a still pointer sends a move of its own, which isn't one.
  let pointer = '';
  root.addEventListener('mousemove', (event) => {
    const at = `${event.screenX},${event.screenY}`;
    if (at === pointer) return;
    pointer = at;
    showControls();
  });
  el.play.addEventListener('click', () => {
    if (!run.follows) trackClick(run.playing || run.countingDown ? 'pause' : 'play', 'teleprompter');
    togglePlay();
  });
  el.restart.addEventListener('click', () => {
    trackClick('restart', 'teleprompter');
    restart();
  });
  header.close.addEventListener('click', () => {
    trackClick('teleprompter_close', 'teleprompter');
    close();
  });

  /** The script stops, and Voice Control stops listening, while Settings or
   *  the shortcuts are up, so no line goes by unread. */
  function holdStill() {
    if (run.playing || run.countingDown || voice.isActive) pause();
  }

  function openSettings(group) {
    holdStill();
    onSettings?.(group);
  }

  header.shortcuts.addEventListener('click', () => {
    holdStill();
    onShortcuts?.('teleprompter');
  });
  header.settings.addEventListener('click', () => {
    trackClick('teleprompter_settings', 'teleprompter');
    openSettings('teleprompter');
  });
  el.prevAnchor.addEventListener('click', () => jumpToAnchor(false));
  el.nextAnchor.addEventListener('click', () => jumpToAnchor(true));

  function onKeyDown(event) {
    if (!run.open || run.ruler) return;
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (document.querySelector('.alert-layer, .sheet-layer')) return;
    if (event.target === el.handle && (event.key === 'ArrowUp' || event.key === 'ArrowDown')) return;

    const key = event.key;
    if (key === 'Escape') {
      event.preventDefault();
      close();
    } else if (key === ' ' || key === 'k') {
      event.preventDefault();
      togglePlay();
    } else if (key === 'r' || key === 'R') {
      event.preventDefault();
      restart();
    } else if (key === 'ArrowDown' || key === 'ArrowUp') {
      event.preventDefault();
      nudge(key === 'ArrowDown' ? 1 : -1);
    } else if (key === 'ArrowRight' || key === 'ArrowLeft' || key === 'PageDown' || key === 'PageUp') {
      event.preventDefault();
      jumpToAnchor(key === 'ArrowRight' || key === 'PageDown');
    }
    showControls();
  }

  const onResize = () => {
    if (!run.open) return;
    applyMargin();
    layout();
    run.ruler?.render();
  };
  window.addEventListener('resize', onResize);

  // =============================================================================
  // OPENING AND CLOSING
  // =============================================================================

  function open({ source = 'script', text = '', title = '', subtitle = '' }) {
    run.open = true;
    run.source = source;
    run.text = text;
    run.elapsed = 0;
    run.scrollOrigin = 0;
    run.hasStarted = false;
    run.playing = false;
    run.follows = false;
    run.followTarget = 0;
    run.followShown = 0;
    run.followedCharacter = null;
    voice.restart();
    stopCountdown();
    // Takes are of a script; the notes of a slide go by too quickly to keep.
    recording.buttons.hidden = source !== 'script';
    renderTimerVisibility();

    header.setHeading(title, subtitle);
    root.hidden = false;
    root.classList.remove('is-idle');
    document.addEventListener('keydown', onKeyDown, true);

    track('teleprompter_started', { word_count: wordCount(text), timer_duration: timerDuration('teleprompter') });

    // The window has to have laid out before lines can be measured.
    requestAnimationFrame(() => {
      render();
      el.scroll.scrollTop = scrollTopFor(0);
      run.programmaticTop = el.scroll.scrollTop;
      updateTimer();
      updateTransport();
      renderFollow();
      el.scroll.focus({ preventScroll: true });
    });

    startLoop();
  }

  function close() {
    if (!run.open) return;
    closeRuler();
    track('teleprompter_closed', { elapsed_time: Math.floor(run.elapsed) });
    finishFollowing();
    run.follows = false;
    void recording.close();
    run.open = false;
    run.playing = false;
    stopCountdown();
    stopLoop();
    clearTimeout(run.idleTimer);
    hideHint();
    document.removeEventListener('keydown', onKeyDown, true);
    root.hidden = true;
    onPlayStateChange?.(false);
    onClose?.();
  }

  /** The timer can be hidden from Settings; Play still shows the countdown. */
  function renderTimerVisibility() {
    el.timer.classList.toggle('is-gone', !settings.showsTimer);
  }

  return {
    open,
    close,
    togglePlay,
    restart,
    isOpen: () => run.open,
    isPlaying: () => run.playing,
    source: () => run.source,
    openRuler,
    closeRuler,
    isRulerOpen: () => Boolean(run.ruler),

    /** For tips: the places on this screen they point at. */
    spots: () => ({
      // The line being read, across the room the margins leave.
      readingArea: {
        getBoundingClientRect: () => {
          const box = el.stage.getBoundingClientRect();
          const rect = areaRect(area());
          const center = run.readingTop + lineHeight() / 2;
          const shown = settings.flipsTextVertically ? el.stage.clientHeight - center : center;
          return new DOMRect(box.left + rect.x, box.top + shown - lineHeight() / 2, rect.width, lineHeight());
        },
      },
      readingGuide: settings.showsReadingGuide && !el.guide.hidden ? el.handle : null,
      playback: el.play,
      anchors: run.hasAnchors ? el.nextAnchor : null,
      voiceControl: canFollow() ? el.follow : null,
      options: recording.buttons,
      settings: header.settings,
    }),
    hasAnchors: () => run.hasAnchors,

    /** Replace the script mid-run — a new slide, or a changed setting. */
    setText(text, { fromSlide = false, title, subtitle } = {}) {
      run.text = text;
      if (title !== undefined) header.setHeading(title, subtitle);
      // A new slide starts at its own first line; the talk's clock runs on.
      if (fromSlide) run.scrollOrigin = run.elapsed;
      render();
      if (fromSlide) {
        el.scroll.scrollTop = scrollTopFor(0);
        run.programmaticTop = el.scroll.scrollTop;
      }
    },

    /** The script's size, colour, alignment, guide or flip changed under it. */
    restyle() {
      if (!run.open) return;
      render();
      updateTimer();
      renderTimerVisibility();
      renderFollow();
      recording.restyle();
    },
  };
}
