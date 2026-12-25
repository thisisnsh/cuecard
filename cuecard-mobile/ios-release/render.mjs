import { webkit } from 'playwright';
import { PNG } from 'pngjs';
import { readFileSync, writeFileSync, mkdirSync, readdirSync, unlinkSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('.', import.meta.url)));
const titles = JSON.parse(readFileSync('headlines.json'));
const styles = readFileSync('design.css', 'utf8');
const sizes = { iphone: [1320, 2868], ipad: [2064, 2752], watch: [416, 496], mac: [2560, 1600] };
const args = process.argv.slice(2);
const targets = args.length ? args : Object.keys(sizes);
const browser = await webkit.launch();
const page = await browser.newPage();
const base = 'https://art.test/';
await page.route('**/*', route => {
  const path = route.request().url().slice(base.length);
  if (!/^(captures|output)\/[\w/-]+\.png$/.test(path)) return route.abort();
  return route.fulfill({ path });
});
function source(locale, device, shot) {
  const path = 'captures/' + locale + '/' + device + '/' + shot + '.png';
  if (device !== 'mac') {
    const png = readFileSync(path);
    const [width, height] = shot === 'float' ? [1280, 720] : sizes[device];
    if (png.readUInt32BE(16) !== width || png.readUInt32BE(20) !== height)
      throw Error('Unexpected capture size ' + path);
  }
  return path;
}
function body(locale, device, shot) {
  const image = (file, cls = '') => '<img class="' + cls + '" src="' + base + file + '">';
  if (device === 'mac') {
    const slide = shot === 'slides' ? '<div class="slide">Film workshop<strong>Accidental<br>cinema</strong>01 &nbsp; / &nbsp; 12</div>' : '';
    return slide + image(source(locale, device, shot), 'window');
  }
  const content = shot === 'float'
    ? image(source('en-US', device, 'home')) + image(source(locale, device, shot), 'pip')
    : image(source(locale, device, shot === 'watch' ? 'cards' : shot));
  const watch = shot === 'watch' ? '<div class="wrist">' + image(source('en-US', 'watch', 'cards')) + '</div>' : '';
  return '<div class="frame"><div class="screen">' + content + '</div></div>' + watch;
}
async function load(html) {
  await page.setContent(html);
  await page.evaluate(async () => {
    await Promise.all([...document.images].map(i => i.decode()));
    await document.fonts.ready;
    const h = document.querySelector('h1');
    if (h) {
      const container = h.parentElement;
      let size = parseFloat(getComputedStyle(h).fontSize);
      while (h.offsetWidth > container.clientWidth * .91 || h.offsetHeight > container.clientHeight * .84) {
        h.style.fontSize = --size + 'px';
        if (size < 68) throw Error('Shorten headline ' + h.innerText);
      }
    }
  });
}
function rgb(bytes, path, [width, height]) {
  const pixels = PNG.sync.read(bytes);
  if (pixels.width !== width || pixels.height !== height) throw Error('Wrong dimensions for ' + path);
  writeFileSync(path, PNG.sync.write(pixels, { colorType: 2, deflateLevel: 6 }));
}
const rows = [];
try {
  for (const device of targets) {
    const [width, height] = sizes[device];
    await page.setViewportSize({ width, height });
    for (const locale of device === 'iphone' ? Object.keys(titles).filter(l => l !== 'mac') : ['en-US']) {
      const dir = 'output/' + locale + '/' + device;
      mkdirSync(dir, { recursive: true });
      const headlines = device === 'watch' ? { cards: [], remote: [], decks: [] }
        : titles[device === 'mac' ? device : locale];
      const files = [];
      for (const [shot, [line, accent]] of Object.entries(headlines)) {
        if (shot === 'watch' && device !== 'iphone') continue;
        const path = dir + '/' + String(files.length + 1).padStart(2, '0') + '-' + shot + '.png';
        if (device === 'watch') {
          rgb(readFileSync(source(locale, device, shot)), path, sizes[device]);
        } else {
          await load(`<!doctype html><meta charset="utf-8"><style>${styles}</style>
            <body class="${device} ${shot}"><header><h1>${line} <em>${accent}</em></h1></header>
            ${body(locale, device, shot)}</body>`);
          rgb(await page.screenshot(), path, sizes[device]);
        }
        files.push(path);
      }
      // Remove old numbered exports if scenes have been reordered or retired.
      for (const name of readdirSync(dir)) {
        const path = dir + '/' + name;
        if (/^\d{2}-[a-z]+\.png$/.test(name) && !files.includes(path)) unlinkSync(path);
      }
      rows.push({ device, locale, files });
      console.log(dir, files.length);
    }
  }

  // One review sheet per language, kept outside the upload folders.
  for (const locale of new Set(rows.map(r => r.locale))) {
    await page.setViewportSize({ width: 1680, height: 600 });
    const html = rows.filter(r => r.locale === locale).map(({ device, files }) => {
      const columns = device === 'mac' ? 3 : device === 'watch' ? 7 : files.length;
      return `<h2>${device} &nbsp; · &nbsp; ${sizes[device].join(' × ')}</h2>
        <section style="grid-template-columns:repeat(${columns},1fr)">${files.map(p => '<img src="' + base + p + '">').join('')}</section>`;
    }).join('');
    await load(`<!doctype html><style>
      body{margin:32px;background:#f2f4f6;color:#142c2a;font:14px -apple-system}
      h2{margin:24px 0 12px;text-transform:uppercase;letter-spacing:1px;font-weight:650}
      section{display:grid;gap:14px}img{width:100%;display:block}
      </style>${html}`);
    await page.screenshot({ fullPage: true, path: 'output/review-' + locale + '.png' });
  }
} finally { await browser.close(); }
