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
 * can be flipped for a teleprompter's glass.
 *
 * With Follow Me AI on, the reader's voice moves the script instead of the
 * clock: the line being said is brought to the reading line, and the timer
 * starts with the first words. The camera or the microphone can record a take
 * while it's read.
 */

import { formatTime, wordCount } from './parser.js';
import { SCRIPT_MARGIN_RANGE, clamp, setSetting, settings, timerColor, timerDuration, timerStyle } from './settings.js';
import { scriptHtml } from './ui.js';
import { hydrateImages } from './images.js';
import { icon } from './icons.js';
import { track, trackClick } from './tauri.js';
import { canFollowVoice } from './native.js';
import { createVoiceFollower, finishVoiceSession, followVoiceSwitchHtml, trackFollowSwitch } from './voice.js';
import { createReaderRecording } from './recording.js';

/** Where the line being read sits with the guide turned off: just above centre. */
const DEFAULT_READING_LINE = 0.45;

/** How long the controls stay up after the pointer stops moving, while playing. */
const CONTROLS_LINGER = 2600;

/** Lines from an anchor that still count as being on it. */
const ANCHOR_SLACK = 0.25;

/** How quickly the script eases to the line the voice reached, per second. */
const FOLLOW_EASING = 7;

/** The widest the margins go: the script keeps at least 40% of the width. */
const MARGIN_SHARE = 0.3;

/**
 * @param scriptId Whose takes are recorded here.
 * @param onSettings Opens Settings, for the recorder's gear.
 * @param onVoiceSession Called with a Follow Me AI session worth asking about.
 */
export function createPrompter(root, { onClose, onPlayStateChange, onShortcuts, onSettings, scriptId, onVoiceSession } = {}) {
  root.innerHTML = `
    <div class="prompter-bar" data-tauri-drag-region>
      <div class="prompter-bar-side" data-tauri-drag-region>
        <button class="glass-btn" data-role="back" aria-label="Close" title="Close (Esc)">${icon('xmark', 16)}</button>
        <div class="prompter-heading" data-tauri-drag-region>
          <span class="prompter-title" data-tauri-drag-region></span>
          <span class="prompter-subtitle" data-tauri-drag-region></span>
        </div>
      </div>
      <span class="prompter-timer" data-tauri-drag-region>00:00</span>
      <div class="prompter-bar-side is-trailing" data-tauri-drag-region>
        <button class="glass-btn" data-role="shortcuts" aria-label="Keyboard Shortcuts" title="Keyboard Shortcuts">${icon('keyboard', 16)}</button>
      </div>
    </div>

    <div class="prompter-stage">
      <div class="prompter-scroll" tabindex="-1"><div class="prompter-text"></div></div>
      <div class="prompter-fade is-top"></div>
      <div class="prompter-fade is-bottom"></div>
      <div class="reading-guide" hidden>
        <div class="reading-guide-rule"></div>
        <button class="reading-guide-handle" aria-label="Reading Guide" title="Drag to move the reading line">
          <svg width="12" height="16" viewBox="0 0 12 16" aria-hidden="true"><path d="M2 1.5 10.5 8 2 14.5Z" fill="currentColor"/></svg>
        </button>
      </div>
      <div class="margin-line">
        <div class="margin-rule"></div>
        <button class="margin-handle" aria-label="Margins" title="Drag to set the margins">
          <svg width="14" height="12" viewBox="0 0 14 12" aria-hidden="true"><path d="M1.5 1.5h11L7 10.5Z" fill="currentColor"/></svg>
        </button>
      </div>
    </div>

    <div class="follow-row" hidden>
      <button class="follow-switch" data-role="follow"></button>
    </div>

    <div class="prompter-controls">
      <button class="glass-btn is-round anchor-btn" data-role="prev-anchor" aria-label="Previous Anchor" title="Previous anchor (←)">${icon('anchorPrev', 19)}</button>
      <div class="prompter-transport">
        <button class="glass-btn is-round" data-role="restart" aria-label="Restart" title="Restart (R)">${icon('restart', 19)}</button>
        <button class="play-btn is-large" data-role="play" aria-label="Play" title="Play (Space)">
          <span class="play-icon">${icon('play', 26)}</span>
          <span class="pause-icon" hidden>${icon('pause', 26)}</span>
          <span class="countdown-number" hidden></span>
        </button>
        <span class="transport-spacer"></span>
      </div>
      <button class="glass-btn is-round anchor-btn" data-role="next-anchor" aria-label="Next Anchor" title="Next anchor (→)">${icon('anchorNext', 19)}</button>
    </div>`;

  const el = {
    bar: root.querySelector('.prompter-bar'),
    title: root.querySelector('.prompter-title'),
    subtitle: root.querySelector('.prompter-subtitle'),
    timer: root.querySelector('.prompter-timer'),
    stage: root.querySelector('.prompter-stage'),
    scroll: root.querySelector('.prompter-scroll'),
    text: root.querySelector('.prompter-text'),
    fadeTop: root.querySelector('.prompter-fade.is-top'),
    fadeBottom: root.querySelector('.prompter-fade.is-bottom'),
    guide: root.querySelector('.reading-guide'),
    handle: root.querySelector('.reading-guide-handle'),
    controls: root.querySelector('.prompter-controls'),
    play: root.querySelector('[data-role="play"]'),
    playIcon: root.querySelector('.play-icon'),
    pauseIcon: root.querySelector('.pause-icon'),
    countdown: root.querySelector('.countdown-number'),
    restart: root.querySelector('[data-role="restart"]'),
    back: root.querySelector('[data-role="back"]'),
    shortcuts: root.querySelector('[data-role="shortcuts"]'),
    prevAnchor: root.querySelector('[data-role="prev-anchor"]'),
    nextAnchor: root.querySelector('[data-role="next-anchor"]'),
    margin: root.querySelector('.margin-line'),
    marginHandle: root.querySelector('.margin-handle'),
    followRow: root.querySelector('.follow-row'),
    follow: root.querySelector('[data-role="follow"]'),
    trailing: root.querySelector('.prompter-bar-side.is-trailing'),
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
    marginDrag: null,
    /** Follow Me AI is moving the script, rather than the clock. */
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
    onStatus: () => renderFollow(),
    onProgress: (character) => voiceReached(character),
    readingCharacter: () => readingCharacter(),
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
    onChange: () => renderMargin(),
    onSettings: () => onSettings?.('recording'),
  });
  el.trailing.prepend(recording.buttons);

  // =============================================================================
  // RENDERING
  // =============================================================================

  const lineHeight = () => settings.fontSize * 1.38;

  function render() {
    el.text.style.fontSize = `${settings.fontSize}px`;
    // Left follows the script's language, as the teleprompter always has.
    el.text.style.textAlign = settings.textAlignment === 'left' ? 'start' : settings.textAlignment;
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

  /** The margins for this width: never so wide the script gets narrow. */
  function marginFor(value, width = el.stage.clientWidth) {
    const highest = Math.max(SCRIPT_MARGIN_RANGE[0], Math.min(SCRIPT_MARGIN_RANGE[1], width * MARGIN_SHARE));
    return clamp(value, [SCRIPT_MARGIN_RANGE[0], highest]);
  }

  function applyMargin(value = settings.scriptMargin) {
    const margin = Math.round(marginFor(value));
    el.text.style.paddingLeft = `${margin}px`;
    el.text.style.paddingRight = `${margin}px`;
    root.style.setProperty('--script-margin', `${margin}px`);
    el.margin.style.left = `${margin}px`;
  }

  /** Out of the way while the script is read, followed or recorded. */
  function renderMargin() {
    const busy = run.playing || run.countingDown || run.follows || recording.isRecording();
    el.margin.classList.toggle('is-hidden', busy);
  }

  el.marginHandle.addEventListener('pointerdown', (event) => {
    event.preventDefault();
    el.marginHandle.setPointerCapture(event.pointerId);
    run.marginDrag = { startX: event.clientX, start: marginFor(settings.scriptMargin), value: null };
    root.classList.add('is-dragging-margin');
  });

  el.marginHandle.addEventListener('pointermove', (event) => {
    if (!run.marginDrag) return;
    run.marginDrag.value = marginFor(run.marginDrag.start + event.clientX - run.marginDrag.startX);
    applyMargin(run.marginDrag.value);
  });

  const endMarginDrag = () => {
    if (!run.marginDrag) return;
    const { value } = run.marginDrag;
    run.marginDrag = null;
    root.classList.remove('is-dragging-margin');
    if (value === null) return;
    trackClick('margin_drag', 'teleprompter');
    void setSetting('scriptMargin', Math.round(value), { track: false });
    layout();
  };
  el.marginHandle.addEventListener('pointerup', endMarginDrag);
  el.marginHandle.addEventListener('pointercancel', endMarginDrag);

  el.marginHandle.addEventListener('keydown', (event) => {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    event.stopPropagation();
    const by = event.key === 'ArrowRight' ? 8 : -8;
    void setSetting('scriptMargin', Math.round(marginFor(marginFor(settings.scriptMargin) + by)), { track: false });
    applyMargin();
    layout();
  });

  function applyFlip() {
    const x = settings.mirrorsText ? -1 : 1;
    const y = settings.flipsTextVertically ? -1 : 1;
    el.scroll.style.transform = x === 1 && y === 1 ? '' : `scale(${x}, ${y})`;
  }

  /** The highest and lowest the reading line goes: clear of both fades. */
  function readingBounds() {
    const height = el.stage.clientHeight;
    const top = el.fadeTop.offsetHeight * 0.75;
    const bottom = height - el.fadeBottom.offsetHeight - lineHeight() - 70;
    return [top, Math.max(bottom, top)];
  }

  /** Where the line being read starts, from the top of the stage. */
  function readingTop() {
    const height = el.stage.clientHeight;
    if (!settings.showsReadingGuide) return Math.round(height * DEFAULT_READING_LINE);
    const [min, max] = readingBounds();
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
      el.timer.style.color = `var(--color-${style.countdownColor})`;
      return;
    }

    const elapsed = Math.floor(run.elapsed);
    const remaining = duration - elapsed;
    el.timer.textContent = formatTime(duration > 0 ? remaining : elapsed);
    el.timer.style.color = `var(--color-${timerColor(style, remaining, duration)})`;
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
    renderMargin();
    renderFollow();
    scheduleIdle();
  }

  function startCountdown() {
    run.countingDown = true;
    run.countdownValue = settings.countdownSeconds;
    updateTransport();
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
    renderMargin();
    recording.readerPlayed();
    onPlayStateChange?.(true);
  }

  function pause() {
    if (run.follows && voice.isActive) voice.stop();
    if (run.countingDown) {
      stopCountdown();
      updateTransport();
      updateTimer();
      renderMargin();
      recording.readerPaused();
      onPlayStateChange?.(false);
      return;
    }
    if (!run.playing) return;
    track('teleprompter_pause');
    run.playing = false;
    updateTransport();
    renderMargin();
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
    renderMargin();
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
      el.countdown.style.color = `var(--color-${timerStyle('teleprompter').countdownColor})`;
    }
    el.play.setAttribute('aria-label', run.countingDown ? `Starting in ${run.countdownValue}, Pause` : running ? 'Pause' : 'Play');
    el.play.title = running ? 'Pause (Space)' : 'Play (Space)';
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

  function showControls() {
    root.classList.remove('is-idle');
    scheduleIdle();
  }

  function scheduleIdle() {
    clearTimeout(run.idleTimer);
    if (!run.playing) return;
    run.idleTimer = setTimeout(() => root.classList.add('is-idle'), CONTROLS_LINGER);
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
  // FOLLOW ME AI
  // =============================================================================

  const canFollow = () => run.source === 'script' && settings.followVoice && canFollowVoice();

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
      finishFollowing();
      pause();
      // The clock carries on from the line the voice left on the reading line.
      const seconds = settings.linesPerMinute > 0 ? (run.followShown * 60) / settings.linesPerMinute : 0;
      run.scrollOrigin = run.elapsed - seconds;
      run.follows = false;
    }
    updateTransport();
    renderMargin();
    renderFollow();
  }

  /** After a session long enough to judge, ask how it went. */
  function finishFollowing() {
    if (!run.follows) return;
    const metrics = voice.finish();
    if (finishVoiceSession(metrics)) onVoiceSession?.(metrics);
  }

  function renderFollow() {
    const shown = canFollow();
    el.followRow.hidden = !shown;
    root.classList.toggle('has-follow', shown);
    if (!shown) return;
    el.follow.classList.toggle('is-on', run.follows);
    el.follow.innerHTML = followVoiceSwitchHtml({ on: run.follows, status: voice.status, waiting: !run.hasStarted });
    el.follow.setAttribute('aria-label', run.follows ? 'Turn Off Follow Me AI' : 'Turn On Follow Me AI');
    el.follow.title = el.follow.getAttribute('aria-label');
    updateTransport();
  }

  el.follow.addEventListener('click', () => setFollows(!run.follows));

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

  root.addEventListener('mousemove', showControls);
  el.play.addEventListener('click', () => {
    if (!run.follows) trackClick(run.playing || run.countingDown ? 'pause' : 'play', 'teleprompter');
    togglePlay();
  });
  el.restart.addEventListener('click', () => {
    trackClick('restart', 'teleprompter');
    restart();
  });
  el.back.addEventListener('click', () => {
    trackClick('teleprompter_close', 'teleprompter');
    close();
  });
  // The script stops while the list is up, so no line goes by unread.
  el.shortcuts.addEventListener('click', () => {
    if (run.playing || run.countingDown) pause();
    onShortcuts?.('teleprompter');
  });
  el.prevAnchor.addEventListener('click', () => jumpToAnchor(false));
  el.nextAnchor.addEventListener('click', () => jumpToAnchor(true));

  function onKeyDown(event) {
    if (!run.open) return;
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

    setHeading(title, subtitle);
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
      renderMargin();
      renderFollow();
      el.scroll.focus({ preventScroll: true });
    });

    startLoop();
  }

  function close() {
    if (!run.open) return;
    track('teleprompter_closed', { elapsed_time: Math.floor(run.elapsed) });
    finishFollowing();
    run.follows = false;
    void recording.close();
    run.open = false;
    run.playing = false;
    stopCountdown();
    stopLoop();
    clearTimeout(run.idleTimer);
    document.removeEventListener('keydown', onKeyDown, true);
    root.hidden = true;
    onPlayStateChange?.(false);
    onClose?.();
  }

  /** The timer can be hidden from Settings; Play still shows the countdown. */
  function renderTimerVisibility() {
    el.timer.classList.toggle('is-gone', !settings.showsTimer);
  }

  function setHeading(title, subtitle) {
    el.title.textContent = title || '';
    el.title.hidden = !title;
    el.subtitle.textContent = subtitle || '';
    el.subtitle.hidden = !subtitle;
  }

  return {
    open,
    close,
    togglePlay,
    restart,
    isOpen: () => run.open,
    isPlaying: () => run.playing,
    source: () => run.source,

    /** Replace the script mid-run — a new slide, or a changed setting. */
    setText(text, { fromSlide = false, title, subtitle } = {}) {
      run.text = text;
      if (title !== undefined) setHeading(title, subtitle);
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

    /** Follow Me AI was turned off, or came to be possible, in Settings. */
    refreshFollow() {
      if (!run.open) return;
      if (run.follows && !canFollow()) setFollows(false);
      renderFollow();
    },
  };
}
