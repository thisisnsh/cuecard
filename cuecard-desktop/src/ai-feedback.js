/**
 * Asked after each use of a beta AI feature, as on the iPhone: a rating from
 * one to five stars, and a way to report what went wrong.
 */

import * as T from './tauri.js';
import * as ui from './ui.js';
import { icon } from './icons.js';
import { voiceParameters } from './voice.js';

const SUPPORT = 'support@cuecard.dev';

/** Each experience: what its events start with, what's asked, and its numbers. */
function describe(experience) {
  switch (experience.kind) {
    case 'suggestions': {
      const m = experience.metrics;
      return {
        metric: m.isDeck ? 'suggestions_cards' : 'suggestions_teleprompter',
        question: 'How useful were these suggestions?',
        parameters: { mode: m.isDeck ? 'cards' : 'teleprompter', found: m.found, accepted: m.accepted, rejected: m.rejected },
        subject: 'CueCard Suggestions AI Issue',
        session: `Suggestions AI (beta) · ${m.isDeck ? 'cards' : 'teleprompter'} · ${m.found} found · ${m.accepted} accepted · ${m.rejected} rejected`,
      };
    }
    case 'voice': {
      const m = experience.metrics;
      return {
        metric: 'follow_voice',
        question: 'How well did Follow Me AI keep up?',
        parameters: voiceParameters(m),
        subject: 'CueCard Follow Me AI Issue',
        session: `Follow Me AI (beta) · ${m.mode} · ${Math.floor(m.listenedSeconds)}s listened · ${Math.round(m.progress * 100)}% of script`,
      };
    }
    default: {
      const m = experience.metrics;
      return {
        metric: 'help_ai',
        question: 'How helpful were the answers?',
        parameters: { questions: m.questions, answered: m.answered, failed: m.failed },
        subject: 'CueCard Help AI Issue',
        session: `Help AI (beta) · ${m.questions} asked · ${m.answered} answered · ${m.failed} failed`,
      };
    }
  }
}

/** Ask how `experience` went: `{ kind: 'suggestions' | 'voice' | 'help', metrics }`. */
export function askForAIFeedback(experience) {
  const about = describe(experience);
  let stars = 0;
  let responded = false;

  const sheet = ui.presentSheet({
    title: '',
    className: 'ai-feedback-sheet',
    doneLabel: 'Not Now',
    onClose: () => {
      if (responded) return;
      T.trackClick(`${about.metric}_rating_not_now`, 'ai_feedback');
      T.track(`${about.metric}_rating_skipped`, about.parameters);
    },
  });

  sheet.body.innerHTML = `
    <div class="ai-feedback">
      <span class="beta-badge">Beta</span>
      <h3 class="ai-feedback-question">${ui.escapeHtml(about.question)}</h3>
      <div class="ai-feedback-stars" role="radiogroup" aria-label="Rating">
        ${[1, 2, 3, 4, 5].map((n) => `<button class="ai-star" data-star="${n}" role="radio" aria-checked="false" aria-label="${n} of 5 stars">${icon('star', 26)}</button>`).join('')}
      </div>
      <div class="ai-feedback-actions">
        <button class="pill-btn" data-role="report">Report an Issue</button>
        <button class="filled-btn" data-role="send" disabled>Send Rating</button>
      </div>
    </div>`;

  const send = sheet.body.querySelector('[data-role="send"]');
  const starButtons = [...sheet.body.querySelectorAll('.ai-star')];
  const renderStars = () => {
    starButtons.forEach((button) => {
      const n = Number(button.dataset.star);
      button.classList.toggle('is-on', n <= stars);
      button.innerHTML = icon(n <= stars ? 'starFill' : 'star', 26);
      button.setAttribute('aria-checked', String(n === stars));
    });
    send.disabled = stars === 0;
  };
  starButtons.forEach((button) =>
    button.addEventListener('click', () => {
      stars = Number(button.dataset.star);
      T.trackClick(`${about.metric}_rating_star`, 'ai_feedback', { stars });
      renderStars();
    })
  );

  send.addEventListener('click', () => {
    T.trackClick(`${about.metric}_rating_send`, 'ai_feedback', { stars });
    T.track(`${about.metric}_rating`, { ...about.parameters, stars });
    responded = true;
    sheet.close();
  });

  sheet.body.querySelector('[data-role="report"]').addEventListener('click', async () => {
    T.trackClick(`${about.metric}_rating_report`, 'ai_feedback');
    T.track(`${about.metric}_report`, stars ? { ...about.parameters, stars } : about.parameters);
    responded = true;
    const version = await T.appVersion();
    const body = `What happened:\n\nWhat you expected:\n\n${about.session}${stars ? ` · ${stars}/5` : ''}\n—\nCueCard ${version} for ${T.isMac ? 'macOS' : 'Windows'}`;
    void T.openUrl(`mailto:${SUPPORT}?subject=${encodeURIComponent(about.subject)}&body=${encodeURIComponent(body)}`);
    sheet.close();
  });
}
