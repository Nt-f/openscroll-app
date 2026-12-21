// End-to-end check of the web build against a mock ArtScroll API that speaks
// the real protocol: form-encoded, HMAC-signed requests; AES-256-CBC payloads
// keyed by the device id; gzipped base64 files. Serves the sample XML that
// ships with the web app (static/data).
//
//   flutter build web --no-web-resources-cdn
//   node tool/e2e/mock_e2e.mjs build/web ../static/data <screenshot-dir>
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
import { startMock, newPage } from './mock_server.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');

const [webDir, dataDir, outDir] = process.argv.slice(2);
fs.mkdirSync(outDir, { recursive: true });
const files = {
  'ksae-000.xml': fs.readFileSync(path.join(dataDir, 'sample1.xml')),
  'ksae-001.xml': fs.readFileSync(path.join(dataDir, 'sample2.xml')),
  'tal-bav-eng-pesachim-099b.xml': fs.readFileSync(path.join(dataDir, '342f3c64b8a54d52aafa4fdceea75113.xml')),
};
const toc = {
  KSA1EI: [
    { toc_name1: 'Kelalim', toc_name2: 'Introduction', filename: 'ksae-000.xml', seq: '1', page_type: 'xml', tractate_name: '' },
    { toc_name1: 'Siman 1 - The Laws Of Early Morning', toc_name2: '', filename: 'ksae-001.xml', seq: '2', page_type: 'xml', tractate_name: '' },
  ],
  TPE3EI: [
    { toc_name1: 'Chapter Ten', toc_name2: 'pg99b', filename: 'tal-bav-eng-pesachim-099b.xml', seq: '1', page_type: 'xml', tractate_name: 'Pesachim' },
  ],
};
const mock = await startMock({ webDir, file: (n) => files[n], toc });
const calls = mock.calls;

const browser = await chromium.launch();
async function shot(name, url, { width = 1280, height = 860, dark = false, actions, settings } = {}) {
  const { context, page, errors } = await newPage(browser, { width, height, dark, settings });
  await page.goto(`http://localhost:8099/${url}`);
  await page.waitForTimeout(4500);
  if (actions) await actions(page);
  await page.screenshot({ path: path.join(outDir, `${name}.png`) });
  if (errors.length) console.log(name, 'errors:', errors.slice(0, 5));
  await context.close();
}

await shot('01-home', '');
await shot('02-home-phone', '', { width: 390, height: 844 });
await shot('03-book', '#/library/halachah/kitzur-shulchan-aruch');
await shot('04-reader-interlinear', '#/read/KSA1EI?file=ksae-001.xml&cat=halachah');
await shot('05-reader-phone', '#/read/KSA1EI?file=ksae-001.xml&cat=halachah', { width: 390, height: 844 });
await shot('06-daf-translation', '#/read/TPE3EI?file=tal-bav-eng-pesachim-099b.xml&cat=talmud-bavli', { dark: true });
await shot('07-tap-phrase', '#/read/KSA1EI?file=ksae-001.xml&cat=halachah', {
  actions: async (page) => {
    await page.mouse.click(700, 720);
    await page.waitForTimeout(800);
  },
});
await shot('08-hebrew', '#/read/KSA1EI?file=ksae-001.xml&cat=halachah', { settings: { viewModes: { halachah: 'hebrew' } } });
await shot('09-side-by-side', '#/read/KSA1EI?file=ksae-001.xml&cat=halachah', { width: 1440, settings: { viewModes: { halachah: 'both' } } });
await shot('10-notes-and-ref', '#/read/TPE3EI?file=tal-bav-eng-pesachim-099b.xml&cat=talmud-bavli', {
  width: 1300,
  settings: { viewModes: { 'talmud-bavli': 'translation' } },
  actions: async (page) => {
    await page.mouse.click(1176, 30); // notes
    await page.waitForTimeout(1200);
  },
});
console.log('API calls:', [...new Set(calls)].join(', '), `(${calls.length} total)`);
await browser.close();
mock.close();
