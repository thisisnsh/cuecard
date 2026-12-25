import { execFileSync } from 'node:child_process';
import { mkdirSync, copyFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { setTimeout as wait } from 'node:timers/promises';

process.chdir(fileURLToPath(new URL('.', import.meta.url)));
const sim = (...args) => execFileSync('xcrun', ['simctl', ...args], { encoding: 'utf8' }).trim();
const owned = [];
function create(type, os = 'iOS-26-5') {
  const id = sim('create', 'CueCard Release ' + type, 'com.apple.CoreSimulator.SimDeviceType.' + type,
    'com.apple.CoreSimulator.SimRuntime.' + os);
  owned.push(id);
  return id;
}
function cleanup() {
  for (const id of owned.reverse()) {
    try { sim('delete', id); } catch { console.warn('Could not remove simulator', id); }
  }
  owned.length = 0;
}
process.on('exit', cleanup);
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => process.exit(1));

const bundle = 'com.thisisnsh.cuecard.ios';
const products = '.work/DerivedData/Build/Products/Debug-';
const languages = { 'en-US': 'en', 'fr-FR': 'fr', 'es-MX': 'es', 'pt-BR': 'pt-BR', ru: 'ru' };
async function capture(device, id) {
  const watch = device === 'watch';
  const app = watch ? bundle + '.watch' : bundle;
  sim('bootstatus', id, '-b');
  if (!watch) sim('status_bar', id, 'override', '--time', '9:41',
    '--wifiBars', '3', '--cellularBars', '4', '--batteryState', 'charged', '--batteryLevel', '100');
  sim('install', id, products + (watch ? 'watchsimulator/CueCardWatch.app' : 'iphonesimulator/CueCard.app'));
  const data = sim('get_app_container', id, app, 'data');
  await wait(watch ? 2000 : 10000);
  if (!watch) {
    copyFileSync('assets/studio.png', data + '/Documents/studio.png');
  }
  const shots = watch ? ['cards', 'remote', 'decks'] : ['reader', 'camera', 'cards', 'library', 'theme'];
  for (const [locale, language] of Object.entries(languages)) {
    if (device !== 'iphone' && locale !== 'en-US') continue;
    const dir = 'captures/' + locale + '/' + device;
    mkdirSync(dir, { recursive: true });
    if (!watch && locale === 'en-US') {
      sim('io', id, 'screenshot', '--type=png', dir + '/home.png');
    }
    for (const shot of shots) {
      console.log(device, locale, shot);
      process.env.SIMCTL_CHILD_SHOT = shot;
      sim('launch', '--terminate-running-process', id, app, '-AppleLanguages', '(' + language + ')',
        '-AppleLocale', locale.replace('-', '_'));
      await wait(shot === shots[0] ? 3700 : 2300);
      if (shot === 'reader') copyFileSync(data + '/Documents/overlay.png', dir + '/float.png');
      sim('io', id, 'screenshot', '--type=png', dir + '/' + shot + '.png');
    }
  }
  sim('shutdown', id);
}

const args = process.argv.slice(2);
const requested = name => !args.length || args.includes(name);
if (requested('iphone') || requested('watch')) {
  const phone = create('iPhone-17-Pro-Max');
  const watch = requested('watch') && create('Apple-Watch-Series-11-46mm', 'watchOS-26-5');
  if (watch) sim('pair', watch, phone);
  if (requested('iphone')) await capture('iphone', phone);
  if (watch) await capture('watch', watch);
}
if (requested('ipad')) await capture('ipad', create('iPad-Pro-13-inch-M5-12GB'));
