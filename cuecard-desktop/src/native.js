/**
 * What the computer itself does for the window: speech recognition for
 * Voice Control, and on a Mac with Apple Intelligence, the on-device model for
 * Suggestions AI and Help AI. Results come back as `native-event`s; each kind
 * goes to whoever is listening for it.
 */

import { t } from './i18n.js';
import { invoke, isMac, listen } from './tauri.js';

const handlers = new Map();
let listening = null;

function ensureListening() {
  if (listening || !listen) return;
  listening = listen('native-event', ({ payload }) => {
    if (!payload || typeof payload !== 'object') return;
    for (const handler of handlers.get(payload.type) || []) handler(payload);
  });
}

/** Call `handler` with every native event of `type`. Returns a way to stop. */
export function onNative(type, handler) {
  ensureListening();
  if (!handlers.has(type)) handlers.set(type, new Set());
  handlers.get(type).add(handler);
  return () => handlers.get(type)?.delete(handler);
}

const call = (command, args) => (invoke ? invoke(command, args) : Promise.reject(new Error('No backend')));

// =============================================================================
// WHAT THIS COMPUTER CAN DO
// =============================================================================

let capabilities = { voice: false };
let ai = { status: 'unsupported' };

/** Ask once at start-up, and again whenever the window is come back to: Apple
 *  Intelligence may have been turned on, or finished getting ready. */
export async function loadCapabilities() {
  try {
    capabilities = (await call('native_capabilities')) || capabilities;
  } catch {
    capabilities = { voice: false };
  }
  await refreshAIAvailability();
}

export async function refreshAIAvailability() {
  try {
    ai = (await call('ai_availability')) || { status: 'unsupported' };
  } catch {
    ai = { status: 'unsupported' };
  }
  return ai;
}

/** Voice Control can listen on this computer. */
export const canFollowVoice = () => Boolean(capabilities.voice);

/**
 * Apple Intelligence, as Suggestions AI and Help AI see it:
 * - `available`: ready to use.
 * - `unavailable`: this Mac has it, with `reason` saying what to do.
 * - `unsupported`: nothing to offer here (Windows, or an older Mac).
 */
export const aiAvailability = () => ai;
export const aiSupported = () => ai.status !== 'unsupported';
export const aiReady = () => ai.status === 'available';
/** What the model's context holds, in tokens, for sizing what's sent to it. */
export const aiContextSize = () => ai.contextSize || 4096;

/** Where the on-device model's features are, for Settings and Help to name. */
export const aiName = isMac ? 'Apple Intelligence' : t('on-device AI');

// =============================================================================
// VOICE CONTROL
// =============================================================================

export const voiceStart = (text) => call('voice_start', { text }).catch(() => {});
export const voiceStop = () => call('voice_stop').catch(() => {});

// =============================================================================
// THE ON-DEVICE MODEL
// =============================================================================

let nextId = 0;
const newId = () => `${Date.now().toString(36)}-${(nextId += 1)}`;

/**
 * Read `script` for suggestions. `onFound` gets each passage's as they come;
 * the promise settles once they're all in, with the script's language. `cardLimit` is the characters a
 * card holds, for a deck. Returns `{ promise, cancel }`.
 */
export function findSuggestions(script, { cardLimit = null, onFound } = {}) {
  const id = newId();
  let stops = [];
  const finish = () => stops.forEach((stop) => stop());
  const promise = new Promise((resolve, reject) => {
    stops = [
      onNative('suggestions', (event) => event.id === id && onFound?.(event.items || [])),
      onNative('suggestions-done', (event) => {
        if (event.id !== id) return;
        finish();
        if (event.error) reject(Object.assign(new Error(t(event.error)), { reason: event.detail || '' }));
        else resolve(event.scriptLanguage);
      }),
    ];
    call('suggestions_start', { id, script, cardLimit }).catch((error) => {
      finish();
      reject(error);
    });
  });
  return {
    promise,
    cancel() {
      finish();
      void call('ai_cancel', { id }).catch(() => {});
    },
  };
}

/**
 * Answer `question` from `instructions`. `onText` gets the answer so far as
 * it's written. The promise settles with the whole answer, or `{ tooLong }`
 * when the instructions don't fit.
 */
export function askModel(instructions, question, { onText } = {}) {
  const id = newId();
  let stops = [];
  let text = '';
  const finish = () => stops.forEach((stop) => stop());
  const promise = new Promise((resolve, reject) => {
    stops = [
      onNative('answer', (event) => {
        if (event.id !== id) return;
        text = event.text || '';
        onText?.(text);
      }),
      onNative('answer-done', (event) => {
        if (event.id !== id) return;
        finish();
        if (event.tooLong) resolve({ tooLong: true });
        else if (event.error) reject(Object.assign(new Error(t(event.error)), { reason: event.detail || '' }));
        else resolve({ text });
      }),
    ];
    call('ai_answer', { id, instructions, question }).catch((error) => {
      finish();
      reject(error);
    });
  });
  return {
    promise,
    cancel() {
      finish();
      void call('ai_cancel', { id }).catch(() => {});
    },
  };
}
