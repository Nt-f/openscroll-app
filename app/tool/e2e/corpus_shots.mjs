// Screenshots every file of a corpus, in every view mode its shelf offers,
// at desktop and phone widths, in the Print and Modern looks.
//
//   flutter build web --no-web-resources-cdn
//   node tool/e2e/corpus_shots.mjs --web build/web --corpus ../corpus --out /tmp/shots \
//       [--shelf talmud-bavli] [--match 099b] [--modes interlinear,both] [--widths 1280,390] \
//       [--looks print,modern] [--scroll 0,1500] [--dark] [--port 8099]
//
// The corpus is laid out by shelf: corpus/<shelf-id>/<file>. Each shelf is
// served as one volume, sku CORPUS-<SHELF>, its files in name order, so the
// reader opens on a file with its neighbours loaded around it exactly as in a
// real volume. Companion files (PDFs, images, tal-{bav,yer}-vil-*.xml) are served
// by name but not listed in the contents. Output names are
// <shelf>__<file>__<mode>__<look>__<width>[__<scroll>].png.
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
import { startMock, newPage } from './mock_server.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');

const args = process.argv.slice(2);
const opt = (name, fallback) => {
  const i = args.indexOf(`--${name}`);
  return i === -1 ? fallback : args[i + 1];
};
const webDir = opt('web', 'build/web');
const corpus = opt('corpus', '../corpus');
const out = opt('out', '/tmp/corpus-shots');
const onlyShelf = opt('shelf', '');
const match = opt('match', '');
const widths = opt('widths', '1280,390').split(',').map(Number);
const looks = opt('looks', 'print').split(',');
const scrolls = opt('scroll', '0').split(',').map(Number);
const dark = args.includes('--dark');
fs.mkdirSync(out, { recursive: true });

// View modes per shelf, as in lib/core/catalog.dart.
const shelfModes = {
  siddur: ['hebrew'],
  'torah-chumash': ['hebrew', 'translation', 'both', 'interlinear'],
  'talmud-bavli': ['translation', 'interlinear', 'both', 'tzurasHadaf'],
  'talmud-yerushalmi': ['translation', 'interlinear', 'both'],
  mishnios: ['hebrew', 'translation', 'both', 'interlinear'],
  halachah: ['hebrew', 'translation', 'both', 'interlinear'],
  'jewish-thought': ['hebrew', 'translation', 'both', 'interlinear'],
  'daily-dose-of-torah': ['hebrew', 'translation'],
  rambam: ['translation', 'interlinear', 'both'],
  ebooks: ['hebrew', 'translation'],
};
const modesArg = opt('modes', '');

const byName = new Map();
const toc = {};
const jobs = [];
for (const shelf of fs.readdirSync(corpus).sort()) {
  const dir = path.join(corpus, shelf);
  if (!fs.statSync(dir).isDirectory()) continue;
  const names = fs.readdirSync(dir).filter((n) => fs.statSync(path.join(dir, n)).isFile()).sort();
  for (const n of names) byName.set(n, path.join(dir, n));
  const readable = names.filter((n) => /\.(xml|xhtml|html|pdf)$/i.test(n) && !/^tal-(bav|yer)-vil-/.test(n));
  const sku = `CORPUS-${shelf.toUpperCase()}`;
  toc[sku] = readable.map((n, i) => {
    const daf = n.match(/-(\d+)([ab])\.xml$/);
    const tractate = n.match(/^tal-bav-(?:eng|heb)-([a-z-]+)-\d+[ab]\.xml$/)?.[1] ?? '';
    return {
      toc_name1: n.replace(/\.[^.]+$/, ''),
      toc_name2: daf ? `pg${Number(daf[1])}${daf[2]}` : '',
      filename: n,
      seq: String(i + 1),
      page_type: n.endsWith('.pdf') ? 'pdf' : 'xml',
      tractate_name: tractate ? tractate[0].toUpperCase() + tractate.slice(1) : '',
    };
  });
  if (onlyShelf && shelf !== onlyShelf) continue;
  for (const n of readable) if (!match || n.includes(match)) jobs.push({ shelf, sku, file: n });
}

const mock = await startMock({
  webDir,
  file: (name) => (byName.has(name) ? fs.readFileSync(byName.get(name)) : undefined),
  toc,
  port: Number(opt('port', '8099')),
});
const browser = await chromium.launch();
let count = 0;
for (const job of jobs) {
  const modes = modesArg ? modesArg.split(',') : shelfModes[job.shelf] ?? ['interlinear'];
  for (const mode of modes) {
    for (const look of looks) {
      for (const width of widths) {
        const settings = { viewModes: { [job.shelf]: mode }, look };
        const { context, page, errors } = await newPage(browser, { width, height: width < 600 ? 844 : 900, dark, settings });
        await page.goto(`${mock.url}/#/read/${job.sku}?file=${encodeURIComponent(job.file)}&cat=${job.shelf}`);
        // Wait for the reader to settle: the mock API quiet for 1.5 s (a big
        // shelf's contents and neighbouring sections take longer than any
        // fixed delay), then a beat for layout and fonts. Capped at 30 s.
        await page.waitForTimeout(1500);
        let quiet = 0;
        for (let seen = mock.calls.length, t = 0; quiet < 1500 && t < 30000; t += 250) {
          await page.waitForTimeout(250);
          if (mock.calls.length === seen) quiet += 250;
          else (seen = mock.calls.length), (quiet = 0);
        }
        if (quiet < 1500) console.log(job.file, mode, look, width, 'WARNING: still loading after 30 s; the shot may show a spinner');
        await page.waitForTimeout(1000);
        for (const y of scrolls) {
          if (y) {
            await page.mouse.move(width / 2, 400);
            await page.mouse.wheel(0, y);
            await page.waitForTimeout(900);
          }
          const name = [job.shelf, job.file, mode, look, width, ...(y ? [y] : [])].join('__');
          await page.screenshot({ path: path.join(out, `${name}.png`) });
          count++;
        }
        if (errors.length) console.log(job.file, mode, look, width, 'errors:', errors.slice(0, 3));
        await context.close();
      }
    }
  }
}
await browser.close();
mock.close();
const bad = mock.calls.filter((c) => c.includes('BAD'));
console.log(`${count} screenshots in ${out}; ${mock.calls.length} API calls${bad.length ? `, ${bad.length} with bad signatures` : ''}`);
