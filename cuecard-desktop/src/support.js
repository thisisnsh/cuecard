/**
 * Emails to support: what the sender writes, over what CueCard knows about
 * the app, the computer and what went wrong. Never anything from a script, a
 * file's name or the name of a device. The sender sees it all in the email.
 */

import * as T from './tauri.js';

const SUPPORT = 'support@cuecard.dev';
const PROBLEM_KEY = 'support_last_problem';
/** Older than this, a problem isn't likely to be what's being reported. */
const PROBLEM_LIFETIME = 24 * 60 * 60 * 1000;

/** Windows says which version it is only here: 13 and up is Windows 11. */
async function windowsVersion() {
  try {
    const { platformVersion, architecture } = await navigator.userAgentData.getHighEntropyValues(['platformVersion', 'architecture']);
    const major = Number.parseInt(platformVersion, 10);
    return `Windows ${major >= 13 ? 11 : 10} (${platformVersion}) · ${architecture}`;
  } catch {
    return 'Windows';
  }
}

/** Of an error, only its kind and code: its message can name files. */
function describe(error) {
  if (!error) return '';
  const code = /os error \d+/.exec(String(error?.message ?? error))?.[0];
  const name = typeof error === 'object' ? error.reason || error.name : '';
  return [name, code].filter(Boolean).join(' ');
}

/** Remember something that went wrong, for a report sent soon after, even if
 *  the app was closed in between. */
export function recordProblem(what, error = null) {
  const detail = describe(error);
  void T.setStored(PROBLEM_KEY, { what: detail ? `${what} (${detail})` : what, at: Date.now() });
}

/** The last thing that went wrong in the past day, and how long ago. */
async function lastProblem() {
  const problem = await T.getStored(PROBLEM_KEY);
  const age = Date.now() - (problem?.at ?? 0);
  if (!problem?.what || age < 0 || age >= PROBLEM_LIFETIME) return null;
  const minutes = Math.floor(age / 60_000);
  return `Last error: ${problem.what}, ${minutes < 60 ? `${minutes} min ago` : `${Math.floor(minutes / 60)} h ago`}`;
}

/**
 * Open an email to support. `details` go a line each under `body`, then the
 * last error and what CueCard is allowed to use, when asked for, and the app
 * and computer.
 */
export async function emailSupport(subject, { body = '', details = [], withProblem = false, withPermissions = false } = {}) {
  const [version, computer, problem] = await Promise.all([T.appVersion(), T.supportDetails(), withProblem ? lastProblem() : null]);
  const system = computer?.system || (T.isMac ? 'macOS' : await windowsVersion());
  const footer = [...details, withPermissions ? computer?.permissions : null, problem, `CueCard ${version} · ${system}`].filter(Boolean);
  const text = `${body}\n\n—\n${footer.join('\n')}`;
  await T.openUrl(`mailto:${SUPPORT}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(text)}`);
}
