/**
 * Recording takes while reading, as on the iPhone: the camera's picture
 * behind the script, or the microphone alone, from Recording Options at the
 * top of the teleprompter and of cards. Both have the same controls, at the bottom
 * of the reader, with the recording time and any message above them.
 *
 * The window records with its own camera and microphone. What it records goes
 * to disk a second at a time as it's made (see `takes.rs`), so a long take
 * never piles up in memory, and the take is filed under the script it was
 * read from, in Movies › CueCard (Videos › CueCard on Windows).
 */

import { AUDIO_QUALITIES, VIDEO_RESOLUTIONS, setSetting, settings } from './settings.js';
import * as T from './tauri.js';
import { icon } from './icons.js';
import * as ui from './ui.js';
import { formatTime } from './parser.js';
import { openTakesSheet } from './takes.js';
import { recordProblem } from './support.js';

const VIDEO_TYPES = [
  'video/mp4;codecs=avc1.640028,mp4a.40.2',
  'video/mp4;codecs=avc1,mp4a.40.2',
  'video/mp4',
  'video/webm;codecs=vp9,opus',
  'video/webm;codecs=vp8,opus',
  'video/webm',
];
const AUDIO_TYPES = ['audio/mp4;codecs=mp4a.40.2', 'audio/mp4', 'audio/webm;codecs=opus', 'audio/webm'];

const VIDEO_BITRATE = { 720: 6_000_000, 1080: 12_000_000, 2160: 40_000_000 };
const AUDIO_BITRATE = { standard: 96_000, high: 256_000 };

/** How long a video just saved can be watched from here. */
const WATCH_TIME = 8000;

export const RESOLUTION_NAMES = { 720: '720p HD', 1080: '1080p HD', 2160: '4K' };
export const QUALITY_NAMES = { standard: 'Standard', high: 'High', lossless: 'Lossless' };
export const QUALITY_DETAILS = {
  standard: 'Small files, plenty for a voice.',
  high: 'The best compressed sound, in stereo where the microphone has it.',
  lossless: 'Every detail the microphone hears, in big files.',
};

const supportedType = (types) =>
  typeof MediaRecorder !== 'undefined' ? types.find((type) => MediaRecorder.isTypeSupported?.(type)) || '' : '';

/** Where to turn the camera or microphone back on, in words. */
const privacyPlace = (device) =>
  T.isMac
    ? `System Settings › Privacy & Security › ${device}`
    : `Windows Settings › Privacy & security › ${device}`;

function mediaError(error, kind) {
  const device = kind === 'camera' ? 'Camera' : 'Microphone';
  switch (error?.name) {
    case 'NotAllowedError':
    case 'SecurityError':
      return `${device} access is off. Turn it on in ${privacyPlace(device)}.`;
    case 'NotFoundError':
    case 'OverconstrainedError':
      return kind === 'camera' ? 'No camera was found.' : 'No microphone was found.';
    case 'NotReadableError':
      return `The ${device.toLowerCase()} is in use by another app.`;
    default:
      return `The ${device.toLowerCase()} couldn't start.`;
  }
}

/** Devices as Settings and the gear menu list them, the system's own first. */
export async function mediaDevices() {
  try {
    const all = await navigator.mediaDevices.enumerateDevices();
    // Chromium lists the system's choices again as "default" and
    // "communications": the system's own is already the first choice.
    const usable = (d) => d.deviceId && d.deviceId !== 'default' && d.deviceId !== 'communications';
    const named = (list, fallback) => list.map((d, i) => ({ id: d.deviceId, name: d.label || `${fallback} ${i + 1}` }));
    return {
      cameras: named(all.filter((d) => d.kind === 'videoinput' && usable(d)), 'Camera'),
      microphones: named(all.filter((d) => d.kind === 'audioinput' && usable(d)), 'Microphone'),
    };
  } catch {
    return { cameras: [], microphones: [] };
  }
}

const deviceConstraint = (id) => (id ? { deviceId: { exact: id } } : {});

function audioConstraints(quality) {
  return {
    ...deviceConstraint(settings.microphoneId),
    channelCount: quality === 'standard' ? 1 : { ideal: 2 },
    echoCancellation: false,
    noiseSuppression: false,
    autoGainControl: false,
  };
}

function videoConstraints() {
  const height = VIDEO_RESOLUTIONS.includes(settings.videoResolution) ? settings.videoResolution : 1080;
  return {
    ...deviceConstraint(settings.cameraId),
    width: { ideal: Math.round((height * 16) / 9) },
    height: { ideal: height },
    frameRate: { ideal: 30 },
  };
}

/** Ask for the devices; a chosen one that's gone falls back to the system's own. */
async function openStream(constraints) {
  try {
    return await navigator.mediaDevices.getUserMedia(constraints);
  } catch (error) {
    if (error?.name !== 'OverconstrainedError' && error?.name !== 'NotFoundError') throw error;
    const loose = {};
    for (const [kind, value] of Object.entries(constraints)) {
      if (value && typeof value === 'object') {
        const { deviceId, ...rest } = value;
        loose[kind] = rest;
      } else {
        loose[kind] = value;
      }
    }
    return navigator.mediaDevices.getUserMedia(loose);
  }
}

// =============================================================================
// LOSSLESS: PCM STRAIGHT TO A WAV FILE
// =============================================================================

const WAV_BITS = 24;

function wavHeader(sampleRate, channels) {
  const header = new DataView(new ArrayBuffer(44));
  const text = (at, s) => [...s].forEach((c, i) => header.setUint8(at + i, c.charCodeAt(0)));
  const blockAlign = (channels * WAV_BITS) / 8;
  text(0, 'RIFF');
  header.setUint32(4, 0, true); // Filled in once the take is done.
  text(8, 'WAVE');
  text(12, 'fmt ');
  header.setUint32(16, 16, true);
  header.setUint16(20, 1, true);
  header.setUint16(22, channels, true);
  header.setUint32(24, sampleRate, true);
  header.setUint32(28, sampleRate * blockAlign, true);
  header.setUint16(32, blockAlign, true);
  header.setUint16(34, WAV_BITS, true);
  text(36, 'data');
  header.setUint32(40, 0, true);
  return new Uint8Array(header.buffer);
}

/** Interleaved 24-bit samples from each channel's floats. */
function pcm24(channels) {
  const frames = channels[0].length;
  const out = new Uint8Array(frames * channels.length * 3);
  let at = 0;
  for (let i = 0; i < frames; i += 1) {
    for (const channel of channels) {
      const sample = Math.max(-1, Math.min(1, channel[i]));
      const value = Math.round(sample < 0 ? sample * 0x800000 : sample * 0x7fffff);
      out[at] = value & 0xff;
      out[at + 1] = (value >> 8) & 0xff;
      out[at + 2] = (value >> 16) & 0xff;
      at += 3;
    }
  }
  return out;
}

/** Records the stream's sound as it comes, handing on a second's worth at a time. */
function createPcmRecorder(stream, context, onData) {
  const source = context.createMediaStreamSource(stream);
  const channels = Math.min(Math.max(stream.getAudioTracks()[0]?.getSettings?.().channelCount || 2, 1), 2);
  const processor = context.createScriptProcessor(4096, channels, channels);
  const silent = context.createGain();
  silent.gain.value = 0;
  let pending = [];
  let pendingFrames = 0;
  let paused = false;

  const flush = () => {
    if (!pending.length) return;
    const joined = new Uint8Array(pending.reduce((n, p) => n + p.length, 0));
    let at = 0;
    for (const part of pending) {
      joined.set(part, at);
      at += part.length;
    }
    pending = [];
    pendingFrames = 0;
    onData(joined);
  };

  processor.onaudioprocess = (event) => {
    if (paused) return;
    const input = event.inputBuffer;
    const data = [];
    for (let c = 0; c < channels; c += 1) data.push(input.getChannelData(Math.min(c, input.numberOfChannels - 1)).slice());
    pending.push(pcm24(data));
    pendingFrames += input.length;
    if (pendingFrames >= context.sampleRate) flush();
  };
  source.connect(processor);
  processor.connect(silent);
  silent.connect(context.destination);

  return {
    header: wavHeader(context.sampleRate, channels),
    pause: () => (paused = true),
    resume: () => (paused = false),
    stop() {
      flush();
      processor.onaudioprocess = null;
      source.disconnect();
      processor.disconnect();
      silent.disconnect();
    },
  };
}

// =============================================================================
// THE READER'S RECORDING
// =============================================================================

/**
 * @param root The reader's screen.
 * @param mode `teleprompter` or `cards`, for analytics and its takes.
 * @param scriptId Whose takes they are.
 * @param reader The reader's play and pause, which the camera keeps in step
 *   with when Settings say to (in the teleprompter).
 * @param onChange Called when the camera or recorder opens, closes, starts or stops.
 * @param onSettings Opens Settings, at Recording.
 */
export function createReaderRecording({ root, mode, scriptId, reader = null, onChange, onSettings }) {
  const screen = mode === 'cards' ? 'cards' : 'teleprompter';

  // Recording Options, in the reader's top bar: the camera, or the
  // microphone alone, from one menu.
  const buttons = document.createElement('button');
  buttons.className = 'glass-btn';
  buttons.dataset.role = 'options';
  buttons.setAttribute('aria-label', 'Recording Options');
  buttons.setAttribute('aria-haspopup', 'menu');
  buttons.title = 'Recording Options';
  buttons.innerHTML = icon('ellipsisPlain', 16);

  const layer = document.createElement('div');
  layer.className = 'camera-layer';
  layer.hidden = true;
  layer.innerHTML = '<video class="camera-video" muted playsinline autoplay></video><div class="camera-tint"></div>';
  const video = layer.querySelector('video');
  const tint = layer.querySelector('.camera-tint');
  root.prepend(layer);

  // The reader puts these at its bottom: any message and the recording time,
  // then, under Voice Control, the buttons.
  const status = document.createElement('div');
  status.className = 'recorder-status';
  status.hidden = true;
  status.innerHTML = `
    <div class="recorder-said">
      <p class="recorder-message" role="status" hidden></p>
      <button class="recorder-watch" data-role="watch" hidden>${icon('play', 11)}Watch</button>
    </div>
    <span class="recorder-time" hidden><span class="rec-dot"></span><span class="rec-clock">00:00</span></span>`;

  // Three places, recording or not, so the capsule keeps its size.
  const bar = document.createElement('div');
  bar.className = 'recorder-bar';
  bar.hidden = true;
  bar.innerHTML = `
    <button class="recorder-btn" data-role="settings" aria-label="Recording Settings" title="Recording Settings">${icon('gear', 18)}</button>
    <button class="recorder-btn" data-role="pause" aria-label="Pause Recording" title="Pause Recording" hidden>${icon('pause', 17)}</button>
    <button class="record-btn" data-role="record" aria-label="Record" title="Record"><span class="record-dot"></span></button>
    <button class="recorder-btn" data-role="takes" aria-label="Takes" title="Takes">${icon('takes', 18)}</button>
    <span class="recorder-level" aria-hidden="true" hidden>${icon('waveform', 20)}<span class="recorder-level-fill">${icon('waveform', 20)}</span></span>`;
  const barEl = {
    message: status.querySelector('.recorder-message'),
    watch: status.querySelector('[data-role="watch"]'),
    time: status.querySelector('.recorder-time'),
    clock: status.querySelector('.rec-clock'),
    dot: status.querySelector('.rec-dot'),
    settings: bar.querySelector('[data-role="settings"]'),
    pause: bar.querySelector('[data-role="pause"]'),
    record: bar.querySelector('[data-role="record"]'),
    takes: bar.querySelector('[data-role="takes"]'),
    level: bar.querySelector('.recorder-level'),
  };

  const state = {
    /** What's open: the camera, the microphone alone, or neither. */
    panel: null,
    stream: null,
    /** Bumped whenever the stream is replaced, so a late one is let go. */
    generation: 0,
    take: null,
    starting: false,
    audio: null,
    meterFrame: null,
    clockTimer: null,
    message: '',
    /** The video just saved, as `{ id, scriptId }`, while Watch is offered. */
    watchable: null,
    watchTimer: null,
  };

  const isRecording = () => Boolean(state.take);
  const isPaused = () => Boolean(state.take?.pausedAt);
  const syncs = () => Boolean(reader?.syncs && settings.syncsCamera && state.panel === 'camera');

  function setMessage(text, watchable = null) {
    clearTimeout(state.watchTimer);
    state.watchable = watchable;
    if (watchable) state.watchTimer = setTimeout(() => setMessage(''), WATCH_TIME);
    barEl.watch.hidden = !watchable;
    state.message = text || '';
    barEl.message.textContent = state.message;
    barEl.message.hidden = !state.message;
    renderStatus();
  }

  /** Takes no room while there's neither a message nor a recording. */
  function renderStatus() {
    status.hidden = !state.message && !isRecording();
  }

  // ---------------------------------------------------------------------------
  // DEVICES
  // ---------------------------------------------------------------------------

  function stopStream() {
    state.generation += 1;
    stopMeter();
    state.stream?.getTracks().forEach((track) => track.stop());
    state.stream = null;
    video.srcObject = null;
  }

  async function startStream() {
    stopStream();
    const generation = state.generation;
    const kind = state.panel;
    setMessage('');
    if (!navigator.mediaDevices?.getUserMedia) {
      setMessage('Recording isn’t available in this window.');
      render();
      return;
    }
    try {
      const constraints = kind === 'camera'
        ? { video: videoConstraints(), audio: audioConstraints('high') }
        : { audio: audioConstraints(settings.audioQuality) };
      const stream = await openStream(constraints);
      if (generation !== state.generation || state.panel !== kind) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      state.stream = stream;
      if (kind === 'camera') {
        video.srcObject = stream;
        void video.play().catch(() => {});
      }
      startMeter();
    } catch (error) {
      if (generation !== state.generation) return;
      T.track('recording_unavailable', { mode: screen, kind, reason: error?.name || 'unknown' });
      recordProblem(kind === 'camera' ? 'Camera start' : 'Microphone start', error);
      setMessage(mediaError(error, kind));
    }
    render();
  }

  /** The level, from quiet to loud, for the meter. */
  function startMeter() {
    stopMeter();
    const track = state.stream?.getAudioTracks()[0];
    if (!track) return;
    try {
      const context = new AudioContext();
      const analyser = context.createAnalyser();
      analyser.fftSize = 1024;
      context.createMediaStreamSource(state.stream).connect(analyser);
      const data = new Float32Array(analyser.fftSize);
      state.audio = { context, analyser };
      const tick = () => {
        analyser.getFloatTimeDomainData(data);
        let sum = 0;
        for (const sample of data) sum += sample * sample;
        const rms = Math.sqrt(sum / data.length);
        const level = Math.min(Math.max((20 * Math.log10(rms || 1e-6) + 50) / 50, 0), 1);
        barEl.level.style.setProperty('--level', `${isPaused() ? 0 : Math.round(level * 100)}%`);
        state.meterFrame = requestAnimationFrame(tick);
      };
      tick();
    } catch {
      state.audio = null;
    }
  }

  function stopMeter() {
    if (state.meterFrame !== null) cancelAnimationFrame(state.meterFrame);
    state.meterFrame = null;
    const context = state.audio?.context;
    state.audio = null;
    if (context) void context.close().catch(() => {});
  }

  // ---------------------------------------------------------------------------
  // A TAKE
  // ---------------------------------------------------------------------------

  async function startTake() {
    if (isRecording() || state.starting || !state.stream) return;
    state.starting = true;
    const { generation } = state;
    const kind = state.panel === 'camera' ? 'video' : 'audio';
    const lossless = kind === 'audio' && settings.audioQuality === 'lossless';
    const type = lossless ? '' : supportedType(kind === 'video' ? VIDEO_TYPES : AUDIO_TYPES);
    if (!lossless && !type) {
      state.starting = false;
      setMessage('Recording isn’t available in this window.');
      render();
      return;
    }
    const extension = lossless ? 'wav' : type.includes('mp4') ? (kind === 'video' ? 'mp4' : 'm4a') : 'webm';

    let id;
    try {
      ({ id } = await T.takes.begin(extension));
    } catch (error) {
      state.starting = false;
      recordProblem('Take file', error);
      setMessage(String(error?.message || error || 'The take couldn’t start.'));
      render();
      return;
    }

    // Closed, or another device chosen, before it got going.
    if (generation !== state.generation) {
      state.starting = false;
      void T.takes.abort(id);
      render();
      return;
    }

    const take = {
      id,
      kind,
      startedAt: performance.now(),
      pausedAt: null,
      pausedTotal: 0,
      writes: Promise.resolve(),
      failed: null,
      recorder: null,
      pcm: null,
      context: null,
      stopped: null,
    };
    const write = (bytes) => {
      take.writes = take.writes
        .then(() => T.takes.write(id, bytes))
        .catch((error) => {
          take.failed = error;
        });
    };

    try {
      if (lossless) {
        take.context = new AudioContext();
        take.pcm = createPcmRecorder(state.stream, take.context, write);
        write(take.pcm.header);
      } else {
        const options = { mimeType: type };
        if (kind === 'video') {
          options.videoBitsPerSecond = VIDEO_BITRATE[settings.videoResolution] || VIDEO_BITRATE[1080];
          options.audioBitsPerSecond = 192_000;
        } else {
          options.audioBitsPerSecond = AUDIO_BITRATE[settings.audioQuality] || AUDIO_BITRATE.high;
        }
        const recorder = new MediaRecorder(state.stream, options);
        take.stopped = new Promise((resolve) => recorder.addEventListener('stop', resolve, { once: true }));
        recorder.addEventListener('dataavailable', (event) => {
          if (!event.data?.size) return;
          const blob = event.data;
          take.writes = take.writes
            .then(async () => T.takes.write(id, new Uint8Array(await blob.arrayBuffer())))
            .catch((error) => {
              take.failed = error;
            });
        });
        recorder.start(1000);
        take.recorder = recorder;
      }
    } catch (error) {
      state.starting = false;
      void T.takes.abort(id);
      recordProblem('Take start', error);
      setMessage('The take couldn’t start.');
      console.error('Recording:', error);
      render();
      return;
    }

    if (state.watchable) setMessage('');
    state.take = take;
    state.starting = false;
    T.track('take_started', { mode: screen, kind, quality: kind === 'audio' ? settings.audioQuality : String(settings.videoResolution) });
    if (kind === 'video') void saveThumbnail(id);
    state.clockTimer = setInterval(renderClock, 250);
    render();
    onChange?.();
  }

  /** The picture at the start of a video take, for the list of takes. */
  async function saveThumbnail(id) {
    try {
      await new Promise((resolve) => setTimeout(resolve, 300));
      if (!video.videoWidth) return;
      const canvas = document.createElement('canvas');
      canvas.width = 320;
      canvas.height = Math.round((320 * video.videoHeight) / video.videoWidth);
      canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
      const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.8));
      if (blob) await T.takes.saveThumbnail(id, new Uint8Array(await blob.arrayBuffer()));
    } catch {
      // A take without a picture is still a take.
    }
  }

  const recordedSeconds = (take = state.take) => {
    if (!take) return 0;
    const now = take.pausedAt ?? performance.now();
    return Math.max(now - take.startedAt - take.pausedTotal, 0) / 1000;
  };

  function pauseTake() {
    const take = state.take;
    if (!take || take.pausedAt) return;
    take.pausedAt = performance.now();
    if (take.recorder?.state === 'recording') take.recorder.pause();
    take.pcm?.pause();
    T.trackClick(`${take.kind === 'video' ? 'camera' : 'audio'}_pause`, screen);
    render();
  }

  function resumeTake() {
    const take = state.take;
    if (!take || !take.pausedAt) return;
    take.pausedTotal += performance.now() - take.pausedAt;
    take.pausedAt = null;
    if (take.recorder?.state === 'paused') take.recorder.resume();
    take.pcm?.resume();
    T.trackClick(`${take.kind === 'video' ? 'camera' : 'audio'}_resume`, screen);
    render();
  }

  /** End the take and file it. Resolves once it's on disk. A video can be
   *  watched right away, unless the camera's `closing`. */
  async function stopTake({ closing = false } = {}) {
    const take = state.take;
    if (!take) return;
    // Whose take it is now: another script can be open by the time it's filed.
    const script = scriptId();
    state.take = null;
    clearInterval(state.clockTimer);
    const duration = recordedSeconds(take);
    render();
    onChange?.();

    if (take.recorder && take.recorder.state !== 'inactive') {
      take.recorder.stop();
      await take.stopped;
    }
    if (take.pcm) {
      take.pcm.stop();
      void take.context?.close().catch(() => {});
    }
    await take.writes;

    if (take.failed) {
      void T.takes.abort(take.id);
      recordProblem('Writing a take', take.failed);
      setMessage('The take couldn’t be saved. Check there’s room on the disk.');
      render();
      return;
    }
    try {
      const saved = await T.takes.finish(take.id, script, take.kind, duration);
      T.track('take_saved', { mode: screen, kind: take.kind, duration: Math.round(duration) });
      if (saved && take.kind === 'video' && !closing && state.panel === 'camera' && !isRecording()) {
        setMessage('Video saved to Takes', { id: take.id, scriptId: script });
      } else if (saved) {
        ui.showToast(take.kind === 'video' ? 'Video saved to Takes' : 'Audio saved to Takes');
      }
    } catch (error) {
      recordProblem('Saving a take', error);
      setMessage(String(error?.message || error || 'The take couldn’t be saved.'));
      render();
    }
  }

  // ---------------------------------------------------------------------------
  // OPENING AND CLOSING
  // ---------------------------------------------------------------------------

  async function setPanel(panel) {
    if (state.panel === panel) return;
    if (isRecording()) await stopTake({ closing: true });
    state.panel = panel;
    setMessage('');
    root.classList.toggle('has-camera', panel === 'camera');
    root.classList.toggle('has-recorder', Boolean(panel));
    layer.hidden = panel !== 'camera';
    bar.hidden = !panel;
    restyle();
    render();
    onChange?.();
    if (panel) void startStream();
    else stopStream();
  }

  function render() {
    const recording = isRecording();
    const paused = isPaused();
    const isCamera = state.panel === 'camera';

    // The header steps aside while the camera records. Recording sound, the
    // menu is red, and has nothing to switch to until it's stopped.
    root.classList.toggle('is-filming', recording && isCamera);
    buttons.classList.toggle('is-recording', recording && !isCamera);

    barEl.settings.hidden = recording;
    barEl.takes.hidden = recording;
    barEl.pause.hidden = !recording;
    barEl.pause.innerHTML = icon(paused ? 'play' : 'pause', 17);
    barEl.pause.setAttribute('aria-label', paused ? 'Resume Recording' : 'Pause Recording');
    barEl.pause.title = barEl.pause.getAttribute('aria-label');
    barEl.record.classList.toggle('is-recording', recording);
    barEl.record.disabled = !recording && (!state.stream || state.starting);
    barEl.record.setAttribute('aria-label', recording ? 'Stop Recording' : isCamera ? 'Record Video' : 'Record Audio');
    barEl.record.title = barEl.record.getAttribute('aria-label');

    barEl.time.hidden = !recording;
    barEl.time.setAttribute('aria-label', paused ? 'Recording paused' : 'Recording duration');
    barEl.level.hidden = !recording;
    barEl.dot.classList.toggle('is-paused', paused);
    renderStatus();
    renderClock();
  }

  function renderClock() {
    barEl.clock.textContent = formatTime(Math.floor(recordedSeconds()));
  }

  /** How strongly the picture shows behind the script. */
  function restyle() {
    tint.style.opacity = String(1 - settings.cameraVisibility);
  }

  // ---------------------------------------------------------------------------
  // THE GEAR
  // ---------------------------------------------------------------------------

  async function openSettingsMenu() {
    T.trackClick(state.panel === 'camera' ? 'camera_settings' : 'audio_settings', screen);
    const { cameras, microphones } = await mediaDevices();
    const choose = (key, value) => async () => {
      await setSetting(key, value);
      void startStream();
    };
    const items = [];
    if (state.panel === 'camera') {
      items.push({ header: 'Camera' });
      items.push({ label: 'System Default', checked: !settings.cameraId, onSelect: choose('cameraId', '') });
      cameras.forEach((d) => items.push({ label: d.name, checked: settings.cameraId === d.id, onSelect: choose('cameraId', d.id) }));
      items.push({ divider: true }, { header: 'Video Quality' });
      VIDEO_RESOLUTIONS.forEach((r) =>
        items.push({ label: RESOLUTION_NAMES[r], checked: settings.videoResolution === r, onSelect: choose('videoResolution', r) })
      );
    }
    items.push({ divider: true }, { header: 'Microphone' });
    items.push({ label: 'System Default', checked: !settings.microphoneId, onSelect: choose('microphoneId', '') });
    microphones.forEach((d) => items.push({ label: d.name, checked: settings.microphoneId === d.id, onSelect: choose('microphoneId', d.id) }));
    if (state.panel === 'audio') {
      items.push({ divider: true }, { header: 'Quality' });
      AUDIO_QUALITIES.forEach((q) =>
        items.push({ label: QUALITY_NAMES[q], checked: settings.audioQuality === q, onSelect: choose('audioQuality', q) })
      );
    }
    if (state.panel === 'camera' && reader?.syncs) {
      items.push({ divider: true });
      items.push({
        label: 'Play Starts Recording',
        checked: settings.syncsCamera,
        onSelect: () => void setSetting('syncsCamera', !settings.syncsCamera),
      });
    }
    items.push({ divider: true }, { label: 'Recording Settings…', onSelect: () => onSettings?.() });
    if (items[0]?.divider) items.shift();
    ui.showMenu(barEl.settings, items);
  }

  // ---------------------------------------------------------------------------
  // BUTTONS
  // ---------------------------------------------------------------------------

  function openOptions() {
    T.trackClick(`${screen}_recording_options`, screen);
    const isCamera = state.panel === 'camera';
    const isAudio = state.panel === 'audio';
    const recordingAudio = isRecording() && isAudio;
    ui.showMenu(buttons, [
      {
        label: isCamera ? 'Close Camera' : 'Record Video',
        icon: isCamera ? 'cameraFill' : 'camera',
        disabled: recordingAudio,
        onSelect: () => {
          T.trackClick(isCamera ? `${screen}_camera_close` : `${screen}_camera`, screen);
          void setPanel(isCamera ? null : 'camera');
        },
      },
      {
        label: isAudio ? 'Close Audio Recorder' : 'Record Audio',
        icon: isAudio ? 'micFill' : 'mic',
        disabled: recordingAudio,
        onSelect: () => {
          T.trackClick(isAudio ? `${screen}_audio_close` : `${screen}_audio`, screen);
          void setPanel(isAudio ? null : 'audio');
        },
      },
    ]);
  }
  buttons.addEventListener('click', openOptions);
  barEl.settings.addEventListener('click', () => void openSettingsMenu());
  barEl.takes.addEventListener('click', () => {
    T.trackClick(state.panel === 'camera' ? 'camera_takes' : 'audio_takes', screen);
    openTakes({ scriptId: scriptId() });
  });
  barEl.watch.addEventListener('click', () => {
    if (!state.watchable) return;
    const { id, scriptId: script } = state.watchable;
    T.trackClick('camera_watch_take', screen);
    setMessage('');
    openTakes({ scriptId: script, playing: id });
  });

  /** The reader waits while takes are looked at. */
  function openTakes(options) {
    if (reader?.isPlaying?.()) reader.pause();
    openTakesSheet({ ...options, onClose: () => reader?.resume?.() });
  }
  barEl.record.addEventListener('click', () => {
    const kind = state.panel === 'camera' ? 'camera' : 'audio';
    if (isRecording()) {
      T.trackClick(`${kind}_stop`, screen);
      void stopTake();
      if (syncs() && reader.isPlaying()) reader.pause();
    } else {
      T.trackClick(`${kind}_record`, screen);
      void startTake().then(() => {
        if (isRecording() && syncs() && !reader.isPlaying()) reader.play();
      });
    }
  });
  barEl.pause.addEventListener('click', () => {
    if (isPaused()) {
      resumeTake();
      if (syncs() && !reader.isPlaying()) reader.play();
    } else {
      pauseTake();
      if (syncs() && reader.isPlaying()) reader.pause();
    }
  });

  // A device plugged in or out changes what the gear lists; the one in use
  // going away ends its stream, so it's opened again.
  const onDeviceChange = () => {
    if (!state.panel || isRecording()) return;
    const ended = state.stream?.getTracks().some((track) => track.readyState === 'ended');
    if (ended || !state.stream) void startStream();
  };
  navigator.mediaDevices?.addEventListener?.('devicechange', onDeviceChange);

  return {
    /** Recording Options, for the reader's top bar. */
    buttons,
    /** The message and recording time, and the controls, for its bottom. */
    status,
    bar,
    isRecording,
    /** The camera or the audio recorder is open. */
    isOpen: () => Boolean(state.panel),

    /** The reader started playing: with the camera following it, so does the take. */
    readerPlayed() {
      if (!syncs()) return;
      if (!isRecording()) void startTake();
      else if (isPaused()) resumeTake();
    },

    readerPaused() {
      if (syncs() && isRecording() && !isPaused()) pauseTake();
    },

    restyle,

    /** The reader is closing: any take is finished and kept. */
    async close() {
      await setPanel(null);
    },
  };
}
