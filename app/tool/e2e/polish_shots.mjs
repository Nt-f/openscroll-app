// Screenshots of the reader's menus, sheets and selection states, at phone
// (390×844) and desktop (1280×860) sizes, light and dark, against the mock
// ArtScroll API. For judging the chrome by eye.
//
//   flutter build web --no-web-resources-cdn
//   node tool/e2e/polish_shots.mjs build/web ../static/data <outdir> [filter]
//
// Taps go through Flutter's semantics tree (switched on first), so buttons
// are found by where they are rather than guessed pixel offsets.
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
import { startMock, newPage } from './mock_server.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');

const [webDir, dataDir, outDir, filter = ''] = process.argv.slice(2);
fs.mkdirSync(outDir, { recursive: true });
const files = {
  'ksae-000.xml': fs.readFileSync(path.join(dataDir, 'sample1.xml')),
  'ksae-001.xml': fs.readFileSync(path.join(dataDir, 'sample2.xml')),
  'tal-bav-eng-pesachim-099b.xml': fs.readFileSync(path.join(dataDir, '342f3c64b8a54d52aafa4fdceea75113.xml')),
};
// The traditional page needs the daf's Vilna companions, which the sample
// data lacks: with CORPUS=<dir of decrypted files> they are served from it
// (read in place, never copied).
if (process.env.CORPUS) {
  for (const n of ['tal-bav-vil-pesachim-099b.pdf', 'tal-bav-vil-pesachim-099b.xml']) {
    const f = path.join(process.env.CORPUS, n);
    if (fs.existsSync(f)) files[n] = fs.readFileSync(f);
  }
}
const toc = {
  KSA1EI: [
    { toc_name1: 'Kelalim', toc_name2: 'Introduction', filename: 'ksae-000.xml', seq: '1', page_type: 'xml', tractate_name: '' },
    { toc_name1: 'Siman 1 - The Laws Of Early Morning', toc_name2: '', filename: 'ksae-001.xml', seq: '2', page_type: 'xml', tractate_name: '' },
  ],
  TPE3EI: [{ toc_name1: 'Chapter Ten', toc_name2: 'pg99b', filename: 'tal-bav-eng-pesachim-099b.xml', seq: '1', page_type: 'xml', tractate_name: 'Pesachim' }],
};
const mock = await startMock({ webDir, file: (n) => files[n], toc, port: Number(process.env.PORT || 8099) });
const browser = await chromium.launch();

const KITZUR = '#/read/KSA1EI?file=ksae-001.xml&cat=halachah';
const DAF = '#/read/TPE3EI?file=tal-bav-eng-pesachim-099b.xml&cat=talmud-bavli';
const PHONE = { width: 390, height: 844 };
const DESKTOP = { width: 1280, height: 860 };

/** Switches on Flutter's semantics so its nodes are in the DOM. */
async function semantics(page) {
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForTimeout(500);
}

/** The top bar's buttons, left to right. */
async function barButtons(page) {
  return page.evaluate(() =>
    [...document.querySelectorAll('flt-semantics[role=button]')]
      .map((e) => e.getBoundingClientRect())
      .filter((r) => r.top < 56 && r.width <= 56 && r.width > 0)
      .map((r) => ({ x: r.x + r.width / 2, y: r.y + r.height / 2 }))
      .sort((a, b) => a.x - b.x),
  );
}

/** Rectangles of semantics nodes whose label matches. */
async function boxes(page, re) {
  return page.evaluate(
    (src) =>
      [...document.querySelectorAll('flt-semantics')]
        .filter((e) => new RegExp(src).test(e.getAttribute('aria-label') || e.textContent || ''))
        .map((e) => {
          const r = e.getBoundingClientRect();
          return { label: e.getAttribute('aria-label') || e.textContent, x: r.x, y: r.y, w: r.width, h: r.height };
        })
        .filter((r) => r.w > 0),
    re.source,
  );
}

async function clickBar(page, fromEnd, { rtl = false } = {}) {
  const b = await barButtons(page);
  const t = rtl ? b[fromEnd] : b[b.length - 1 - fromEnd];
  if (!t) return console.log('no top bar buttons to tap');
  await page.mouse.click(t.x, t.y);
  await page.waitForTimeout(900);
}

const jobs = [];
// No siyum: the mock's one-daf volume is finished as soon as it opens.
const job = (name, url, opts) => jobs.push({ name, url, ...opts, settings: { celebrateSiyum: false, celebrateFinish: false, ...opts.settings } });

for (const [size, dims] of [['phone', PHONE], ['desktop', DESKTOP]]) {
  for (const dark of [false, true]) {
    const tag = `${size}-${dark ? 'dark' : 'light'}`;
    // The display sheet: the button just left of bookmark/overflow.
    job(`display-${tag}`, KITZUR, { ...dims, dark, act: async (p) => clickBar(p, 1) });
    job(`display-daf-${tag}`, DAF, { ...dims, dark, settings: { viewModes: { 'talmud-bavli': 'translation' } }, act: async (p) => clickBar(p, 1) });
    job(`display-learn-${tag}`, KITZUR, { ...dims, dark, settings: { viewModes: { halachah: 'learn' } }, act: async (p) => clickBar(p, 1) });
    job(`overflow-${tag}`, KITZUR, { ...dims, dark, act: async (p) => clickBar(p, 0) });
    job(`overflow-daf-${tag}`, DAF, { ...dims, dark, settings: { viewModes: { 'talmud-bavli': 'translation' } }, act: async (p) => clickBar(p, 0) });
    if (process.env.CORPUS) {
      job(`display-th-${tag}`, DAF, { ...dims, dark, settings: { viewModes: { 'talmud-bavli': 'tzurasHadaf' } }, act: async (p) => { await p.waitForTimeout(3000); await clickBar(p, 1); } });
    }
  }
  // A phrase selected, in each reflowed view.
  // Points inside §1 in each view (its first lines sit lower on a phone).
  const taps = {
    interlinear: size === 'phone' ? [200, 790] : [700, 640],
    hebrew: size === 'phone' ? [200, 780] : [700, 640],
    learn: size === 'phone' ? [150, 790] : [500, 560],
    translation: size === 'phone' ? [200, 790] : [700, 640],
  };
  for (const [mode, at] of Object.entries(taps)) {
    for (const dark of size === 'phone' ? [false, true] : [false]) {
      job(`select-${mode}-${size}${dark ? '-dark' : ''}`, KITZUR, {
        ...dims,
        dark,
        settings: { viewModes: { halachah: mode } },
        act: async (p) => {
          await p.mouse.click(...at);
          await p.waitForTimeout(900);
        },
      });
    }
  }
  job(`calibrate-${size}`, '#/learn/calibrate', {
    ...dims,
    act: async (p, shot) => {
      await shot('0');
      const chips = await p.evaluate(() =>
        [...document.querySelectorAll('flt-semantics')]
          .map((e) => e.getBoundingClientRect())
          .filter((r) => r.y > 150 && r.y < 700 && r.width > 30 && r.width < 200 && r.height < 70)
          .map((r) => ({ x: r.x, y: r.y, w: r.width, h: r.height })),
      );
      console.log('chips before', JSON.stringify(chips));
      for (const c of chips.slice(0, 3)) {
        await p.mouse.click(c.x + c.w / 2, c.y + c.h / 2);
        await p.waitForTimeout(150);
      }
      await p.waitForTimeout(600);
      const after = await p.evaluate(() =>
        [...document.querySelectorAll('flt-semantics')]
          .map((e) => e.getBoundingClientRect())
          .filter((r) => r.y > 150 && r.y < 700 && r.width > 30 && r.width < 200 && r.height < 70)
          .map((r) => ({ x: r.x, y: r.y, w: r.width, h: r.height })),
      );
      console.log('chips after ', JSON.stringify(after));
      console.log('calibrate moved:', JSON.stringify(chips) !== JSON.stringify(after));
    },
  });
}

/** Taps the semantics node whose label matches. */
async function tapLabel(page, re) {
  // The innermost match: a container's text includes all its children's.
  const [b] = (await boxes(page, re)).sort((x, y) => x.w * x.h - y.w * y.h);
  if (!b) return console.log('nothing labelled', re);
  await page.mouse.click(b.x + b.w / 2, b.y + b.h / 2);
  await page.waitForTimeout(700);
}

/** The selection's action buttons, left to right (below the top bar). */
async function actionButtons(page) {
  return page.evaluate(() =>
    [...document.querySelectorAll('flt-semantics[role=button]')]
      .map((e) => e.getBoundingClientRect())
      .filter((r) => r.top > 70 && r.width >= 36 && r.width <= 44 && r.height >= 36 && r.height <= 44)
      .map((r) => ({ x: r.x + r.width / 2, y: r.y + r.height / 2 }))
      .sort((a, b) => a.x - b.x),
  );
}

// Operating things, not just opening them.
job('act-highlight-desktop', KITZUR, {
  ...DESKTOP,
  settings: { viewModes: { halachah: 'interlinear' } },
  act: async (p) => {
    await p.mouse.click(700, 640);
    await p.waitForTimeout(900);
    const [highlight] = await actionButtons(p);
    if (highlight) await p.mouse.click(highlight.x, highlight.y);
    await p.waitForTimeout(900);
  },
});
job('act-copy-phone', KITZUR, {
  ...PHONE,
  settings: { viewModes: { halachah: 'interlinear' } },
  act: async (p) => {
    await p.mouse.click(200, 790);
    await p.waitForTimeout(900);
    const b = await actionButtons(p);
    if (b.length) await p.mouse.click(b[b.length - 1].x, b[b.length - 1].y);
    await p.waitForTimeout(500);
  },
});
job('act-live-desktop', KITZUR, {
  ...DESKTOP,
  act: async (p, shot) => {
    await clickBar(p, 1);
    await tapLabel(p, /^Hebrew$/);
    // The size slider, most of the way up.
    const sliders = await p.evaluate(() => [...document.querySelectorAll('flt-semantics')].map((e) => [e.getAttribute('role'), e.getBoundingClientRect()]).filter(([r]) => r === 'slider').map(([, r]) => ({ x: r.x, y: r.y, w: r.width, h: r.height })));
    if (sliders[0]) await p.mouse.click(sliders[0].x + sliders[0].w * 0.6, sliders[0].y + sliders[0].h / 2);
    await p.waitForTimeout(900);
  },
});
job('act-sheet-phone', DAF, {
  ...PHONE,
  settings: { viewModes: { 'talmud-bavli': 'tzurasHadaf' } },
  act: async (p, shot) => {
    await p.waitForTimeout(3000);
    await clickBar(p, 1);
    await p.mouse.move(195, 700);
    await p.mouse.wheel(0, 900);
    await p.waitForTimeout(800);
    await shot('scrolled');
    // The first foldable group's header (Study aids).
    const header = await p.evaluate(() => {
      const r = document.querySelector('flt-semantics[aria-expanded]')?.getBoundingClientRect();
      return r && { x: r.x + r.width / 2, y: r.y + r.height / 2 };
    });
    if (header) await p.mouse.click(header.x, header.y);
    else console.log('no foldable group header');
    await p.waitForTimeout(700);
    await shot('folded');
    // Closed and opened again: still folded.
    await p.keyboard.press('Escape');
    await p.waitForTimeout(800);
    await clickBar(p, 1);
    await p.mouse.move(195, 700);
    await p.mouse.wheel(0, 900);
    await p.waitForTimeout(800);
  },
});
job('act-daf-tap-desktop', DAF, {
  ...DESKTOP,
  settings: { viewModes: { 'talmud-bavli': 'tzurasHadaf' } },
  act: async (p) => {
    await p.waitForTimeout(3000);
    await p.mouse.click(650, 480);
    await p.waitForTimeout(1200);
  },
});
job('display-hebrew-ui-phone', DAF, { ...PHONE, settings: { uiLanguage: 'he', viewModes: { 'talmud-bavli': 'tzurasHadaf' } }, act: async (p) => { await p.waitForTimeout(3000); await clickBar(p, 1, { rtl: true }); } });
job('overflow-hebrew-ui-phone', KITZUR, { ...PHONE, settings: { uiLanguage: 'he' }, act: async (p) => clickBar(p, 0, { rtl: true }) });
job('reader-mode-desktop', KITZUR, {
  ...DESKTOP,
  act: async (p) => {
    await p.mouse.click(700, 640);
    await p.waitForTimeout(600);
    await p.keyboard.press('ArrowRight');
    await p.waitForTimeout(900);
  },
});

for (const j of jobs) {
  if (filter && !j.name.includes(filter)) continue;
  const { context, page, errors } = await newPage(browser, { width: j.width, height: j.height, dark: j.dark, settings: j.settings });
  await page.goto(`${mock.url}/${j.url}`);
  await page.waitForTimeout(4500);
  await semantics(page);
  const shot = (suffix) => page.screenshot({ path: path.join(outDir, `${j.name}${suffix ? `-${suffix}` : ''}.png`) });
  if (j.act) await j.act(page, shot);
  await shot('');
  if (errors.length) console.log(j.name, 'errors:', errors.slice(0, 3));
  await context.close();
}
await browser.close();
mock.close();
