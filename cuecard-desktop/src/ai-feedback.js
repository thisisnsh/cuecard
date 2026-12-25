/**
 * Asked after each use of an AI feature, as on the iPhone: a rating from
 * one to five stars, and a way to report what went wrong.
 */

import { t } from './i18n.js';
import * as T from './tauri.js';
import * as ui from './ui.js';
import { icon } from './icons.js';
import { voiceParameters } from './voice.js';
import { emailSupport } from './support.js';

/** Each experience: what its events start with, what's asked, its numbers, and
 *  what a report says about it, a line each. The stars go after the first. */
function describe(experience) {
  switch (experience.kind) {
    case 'suggestions': {
      const m = experience.metrics;
      return {
        metric: m.isDeck ? 'suggestions_cards' : 'suggestions_teleprompter',
        question: t('How useful were these suggestions?'),
        parameters: { mode: m.isDeck ? 'cards' : 'teleprompter', found: m.found, accepted: m.accepted, rejected: m.rejected },
        subject: 'CueCard Suggestions AI Issue',
        session: [`Suggestions AI · ${m.isDeck ? 'cards' : 'teleprompter'} · ${m.found} found · ${m.accepted} accepted · ${m.rejected} rejected`, m.scriptLanguage && `Script in ${m.scriptLanguage}`],
        withProblem: true,
      };
    }
    case 'voice': {
      const m = experience.metrics;
      return {
        metric: 'follow_voice',
        question: t('How well did Voice Control keep up?'),
        parameters: voiceParameters(m),
        subject: 'CueCard Voice Control Issue',
        session: [
          `Voice Control · ${m.mode} · ${Math.floor(m.listenedSeconds)}s listened · ${Math.round(m.progress * 100)}% of script`,
          // Windows doesn't say.
          m.scriptLanguage && `Script in ${m.scriptLanguage} · listening in ${m.listeningLanguage || '?'}`,
          `${m.microphone ? `Microphone ${m.microphone} · ` : ''}${m.usedRecorder ? 'camera or audio recorder open' : 'camera and audio recorder closed'}`,
          `Most words heard at once ${m.wordsHeard} · script moved ${m.moves} times`,
          m.problems.length && `Stopped by: ${m.problems.join(', ')}`,
        ],
      };
    }
    default: {
      const m = experience.metrics;
      return {
        metric: 'help_ai',
        question: t('How helpful were the answers?'),
        parameters: { questions: m.questions, answered: m.answered, failed: m.failed },
        subject: 'CueCard Help AI Issue',
        // The sender sees the question in the email, and can take it out.
        session: [
          `Help AI · ${m.questions} asked · ${m.failed} failed`,
          m.lastQuestion && `Last question: ${m.lastQuestion.slice(0, 500)}`,
          m.lastAnswer && `Answer: ${m.lastAnswer.slice(0, 1000)}`,
        ],
        withProblem: true,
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
    doneLabel: t('Not Now'),
    onClose: () => {
      if (responded) return;
      T.trackClick(`${about.metric}_rating_not_now`, 'ai_feedback');
      T.track(`${about.metric}_rating_skipped`, about.parameters);
    },
  });

  sheet.body.innerHTML = `
    <div class="ai-feedback">
      <h3 class="ai-feedback-question">${ui.escapeHtml(about.question)}</h3>
      <div class="ai-feedback-stars" role="radiogroup" aria-label="${t('Rating')}">
        ${[1, 2, 3, 4, 5].map((n) => `<button class="ai-star" data-star="${n}" role="radio" aria-checked="false" aria-label="${n} of 5 stars">${icon('star', 26)}</button>`).join('')}
      </div>
      <div class="ai-feedback-actions">
        <button class="pill-btn" data-role="report">${t('Report an Issue')}</button>
        <button class="filled-btn" data-role="send" disabled>${t('Send Rating')}</button>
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

  sheet.body.querySelector('[data-role="report"]').addEventListener('click', () => {
    T.trackClick(`${about.metric}_rating_report`, 'ai_feedback');
    T.track(`${about.metric}_report`, stars ? { ...about.parameters, stars } : about.parameters);
    responded = true;
    const [first, ...rest] = about.session;
    void emailSupport(about.subject, {
      body: t('What happened:\n\nWhat you expected:\n'),
      details: [stars ? `${first} · ${stars}/5` : first, ...rest],
      withProblem: about.withProblem,
    });
    sheet.close();
  });
}
