import { webkit } from 'playwright';
import { readFileSync, mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { resolve, sep } from 'node:path';
import { randomUUID } from 'node:crypto';

process.chdir(fileURLToPath(new URL('.', import.meta.url)));
const src = resolve('../../cuecard-desktop/src');
const dir = 'captures/en-US/mac';
mkdirSync(dir, { recursive: true });
const stories = JSON.parse(readFileSync('stories.json'));
const notes = stories.notes.map(([title, collection, text], i) => {
  const date = new Date(Date.now() - (i + 1) * 3600000).toISOString();
  return { id: randomUUID().toUpperCase(), title, collection, createdAt: date, updatedAt: date,
    mode: text === 'cards' ? 'cards' : 'teleprompter',
    content: text === 'cards' ? stories.cards.join('\n[separator]\n') : stories[text] || text };
});
const draft = n => ({ text: n.content, noteId: n.id, collection: n.collection });
const spots = Array.from(readFileSync(src + '/main.js', 'utf8').matchAll(/spot: '([^']+)'/g), m => m[1]);
const tips = ['home', 'cards', 'teleprompter'].flatMap(screen =>
  spots.flatMap(spot => [1, 2, 3].map(v => screen + '|' + spot + '|' + v)));

const browser = await webkit.launch();
try {
  for (const shot of ['slides', 'library', 'reader', 'cards', 'theme', 'camera']) {
    const camera = shot === 'camera';
    const page = await browser.newPage({
      viewport: shot === 'slides' ? { width: 530, height: 420 } : camera ? { width: 610, height: 710 } : { width: 1050, height: 630 },
      deviceScaleFactor: 2, colorScheme: camera || shot === 'reader' ? 'dark' : 'light',
    });
    page.setDefaultTimeout(8000);
    page.on('pageerror', err => console.error(err.message));
    // Serve the checked-out front end in isolation, without network or a real native store.
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      if (url.origin !== 'https://cuecard.test') return route.abort();
      if (url.pathname === '/studio.png') return route.fulfill({ path: 'assets/studio.png' });
      const path = resolve(src, '.' + url.pathname);
      return path.startsWith(src + sep) ? route.fulfill({ path }) : route.abort();
    });
    await page.addInitScript(data => {
      window.__TAURI__ = {
        store: { Store: { load: async () => ({
          get: k => data[k], set: (k, v) => { data[k] = v; }, save: () => {},
        }) } },
        core: { invoke: async cmd => ({ native_capabilities: { voice: true }, folder_check: true, folder_list: [], folder_images_list: [] })[cmd] ?? null },
      };
      // A static test stream replaces the camera. No camera or microphone is opened.
      Object.defineProperty(navigator, 'mediaDevices', { value: {
        enumerateDevices: async () => [],
        getUserMedia: async () => {
          const image = new Image();
          image.src = '/studio.png';
          await image.decode();
          const canvas = document.createElement('canvas');
          canvas.width = image.width;
          canvas.height = image.height;
          const stream = canvas.captureStream(1);
          const paint = () => canvas.getContext('2d').drawImage(image, 0, 0);
          paint();
          setInterval(paint, 400);
          return stream;
        }
      } });
    }, {
      library_started: true, notes_folder_path: '/Demo/Scripts', library_mode: shot === 'cards' ? 'cards' : 'teleprompter',
      saved_notes: notes, library_collections: [...new Set(notes.map(n => n.collection))],
      library_drafts: { teleprompter: draft(notes[camera ? 2 : 0]), cards: draft(notes[1]) },
      walkthrough_seen_tips: tips, settings_timer_minutes: 3, settings_font_size: camera || shot === 'slides' ? 32 : 43,
      settings_editor_font_size: 22, settings_cards_editor_font_size: 23,
      settings_theme_id: shot === 'theme' ? 'ocean' : 'classic',
    });
    await page.goto('https://cuecard.test/index.html');
    await page.waitForFunction(() => document.querySelector('#btn-play')?.hasAttribute('title'));
    if (shot === 'reader' || shot === 'slides' || camera) await page.click('#btn-play');
    if (camera) {
      await page.click('[aria-label="Recording Options"]:visible');
      await page.getByText('Record Video', { exact: true }).first().click();
      await page.waitForFunction(() => document.querySelector('#screen-prompter video').videoWidth > 0);
    }
    if (shot === 'theme') {
      await page.click('#btn-settings');
      await page.click('#btn-theme');
    }
    await page.mouse.move(0, 0);
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(900);
    await page.screenshot({ path: dir + '/' + shot + '.png', omitBackground: true });
    console.log('mac', shot);
    await page.close();
  }
} finally { await browser.close(); }
