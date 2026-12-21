// Screenshots of the traditional page zooming like a map, at phone size
// (390×844, touch) and desktop size (1280×860, mouse), against the mock
// ArtScroll API: fit, a double-tap/-click zoom, a diagonal drag, a pinch or
// ctrl+wheel zoom, a tapped phrase, the next amud, and back to fit.
//
//   flutter build web --no-web-resources-cdn
//   CORPUS=~/artscroll-corpus/files node tool/e2e/flyzoom_shots.mjs build/web <outdir>
//
// The Vilna pages are read in place from CORPUS, never copied.
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
import { startMock, DEVICE } from './mock_server.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const [webDir, outDir] = process.argv.slice(2);
fs.mkdirSync(outDir, { recursive: true });
const corpus = process.env.CORPUS;
if (!corpus) throw new Error('CORPUS=<dir of decrypted files> is needed for the Vilna pages');

const amudim = ['099b', '100a', '100b'];
const files = {};
for (const a of amudim) {
  for (const n of [`tal-bav-eng-pesachim-${a}.xml`, `tal-bav-vil-pesachim-${a}.pdf`, `tal-bav-vil-pesachim-${a}.xml`]) {
    const f = path.join(corpus, n);
    if (fs.existsSync(f)) files[n] = fs.readFileSync(f);
  }
}
const toc = {
  TPE3EI: amudim.map((a, i) => ({ toc_name1: 'Chapter Ten', toc_name2: `pg${a}`, filename: `tal-bav-eng-pesachim-${a}.xml`, seq: String(i + 1), page_type: 'xml', tractate_name: 'Pesachim' })),
};
const mock = await startMock({ webDir, file: (n) => files[n], toc, port: Number(process.env.PORT || 8099) });
const browser = await chromium.launch();
const DAF = '#/read/TPE3EI?file=tal-bav-eng-pesachim-099b.xml&cat=talmud-bavli';

async function open({ width, height, touch, extra = {} }) {
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 1, hasTouch: touch, isMobile: touch });
  await context.addInitScript(
    ([id, settings]) => {
      localStorage.setItem('flutter.openscroll.device-id', JSON.stringify(id));
      localStorage.setItem('flutter.openscroll.settings.v2', JSON.stringify(JSON.stringify(settings)));
    },
    [DEVICE, { viewModes: { 'talmud-bavli': 'tzurasHadaf' }, ...extra }],
  );
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  const cdp = await context.newCDPSession(page);
  return { context, page, errors, cdp };
}

/** Touches as a phone sends them: each finger a path of points. */
async function touch(cdp, paths, steps = 14, ms = 16) {
  const at = (k) => paths.map((p, id) => ({ x: p[0].x + (p[1].x - p[0].x) * k, y: p[0].y + (p[1].y - p[0].y) * k, id }));
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: at(0) });
  for (let i = 1; i <= steps; i++) {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: at(i / steps) });
    await new Promise((r) => setTimeout(r, ms));
  }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
}

async function tapTouch(cdp, x, y) {
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y, id: 0 }] });
  await new Promise((r) => setTimeout(r, 40));
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
}

async function run(tag, dims) {
  const { context, page, errors, cdp } = await open(dims);
  const shot = async (name) => {
    await page.waitForTimeout(700);
    await page.screenshot({ path: path.join(outDir, `${tag}-${name}.png`) });
  };
  await page.goto(`${mock.url}/${DAF}`);
  await page.waitForTimeout(5000);
  await shot('1-fit');
  const { width: w, height: h } = dims;
  const cx = w / 2, cy = h * 0.45;
  if (dims.touch) {
    await tapTouch(cdp, cx, cy);
    await page.waitForTimeout(90);
    await tapTouch(cdp, cx, cy);
  } else {
    await page.mouse.dblclick(cx, cy);
  }
  await page.waitForTimeout(500);
  await shot('2-doubletap');
  if (dims.touch) {
    await touch(cdp, [[{ x: cx + 80, y: cy + 120 }, { x: cx - 60, y: cy - 60 }]]);
  } else {
    await page.mouse.move(cx + 120, cy + 140);
    await page.mouse.down();
    await page.mouse.move(cx - 100, cy - 80, { steps: 14 });
    await page.mouse.up();
  }
  await page.waitForTimeout(900);
  await shot('3-dragged');
  if (dims.touch) {
    // Two fingers spreading apart about a point.
    await touch(cdp, [
      [{ x: cx - 40, y: cy - 30 }, { x: cx - 100, y: cy - 80 }],
      [{ x: cx + 40, y: cy + 30 }, { x: cx + 100, y: cy + 80 }],
    ]);
  } else {
    await page.mouse.move(cx, cy);
    await page.keyboard.down('Control');
    for (let i = 0; i < 4; i++) {
      await page.mouse.wheel(0, -120);
      await page.waitForTimeout(80);
    }
    await page.keyboard.up('Control');
    await page.waitForTimeout(300);
    await shot('4a-wheelzoom');
    // The plain wheel then moves the page.
    for (let i = 0; i < 3; i++) {
      await page.mouse.wheel(60, 120);
      await page.waitForTimeout(60);
    }
  }
  await page.waitForTimeout(500);
  await shot('4-zoomed-more');
  // A phrase, wherever the page now is under the middle of the screen.
  if (dims.touch) await tapTouch(cdp, cx - 20, cy + 40);
  else await page.mouse.click(cx - 20, cy + 40);
  await page.waitForTimeout(900);
  await shot('5-tapped');
  // The next amud, from the viewer's arrow: the first of the column of
  // controls in the bottom corner (44 points each, 6 apart, 14 above the
  // zoom buttons, 14 from the foot).
  const next = { x: w - 10 - 22, y: h - 14 - 44 * 3 - 12 - 14 - 22 };
  if (dims.touch) await tapTouch(cdp, next.x, next.y);
  else await page.mouse.click(next.x, next.y);
  await page.waitForTimeout(4000);
  await shot('6-next-amud');
  if (dims.touch) {
    await tapTouch(cdp, cx, cy - 100);
    await page.waitForTimeout(90);
    await tapTouch(cdp, cx, cy - 100);
  } else {
    // Off the arrow first: a tooltip showing takes Esc for itself.
    await page.mouse.move(cx, cy);
    await page.waitForTimeout(300);
    await page.keyboard.press('Escape');
  }
  await page.waitForTimeout(900);
  await shot('7-fit-again');
  if (errors.length) console.log(tag, 'errors:', errors.slice(0, 5));
  await context.close();
}

/** The whole-amud panel beside the zoomed page: an entry tapped there pans
 * the viewer to its phrase. */
async function panel() {
  const { context, page, errors } = await open({ width: 1280, height: 860, touch: false, extra: { wholeAmud: true, dafZoomHintSeen: true } });
  const shot = async (name) => {
    await page.waitForTimeout(800);
    await page.screenshot({ path: path.join(outDir, `panel-${name}.png`) });
  };
  await page.goto(`${mock.url}/${DAF}`);
  await page.waitForTimeout(5000);
  await page.mouse.dblclick(450, 300);
  await page.waitForTimeout(600);
  await shot('1-zoomed');
  // Entries further down the panel: their phrases are off screen.
  await page.mouse.move(1100, 500);
  await page.mouse.wheel(0, 1600);
  await page.waitForTimeout(600);
  await page.mouse.click(1100, 600);
  await page.waitForTimeout(600);
  await shot('2-entry-tapped');
  if (errors.length) console.log('panel errors:', errors.slice(0, 5));
  await context.close();
}

/** The keyboard on the zoomed page, reader-mode stepping, coming back to
 * fit far down the page, and Learn's glosses under the zoom. */
async function keys() {
  const { context, page, errors } = await open({ width: 1280, height: 860, touch: false, extra: { dafZoomHintSeen: true, learnOnDaf: true } });
  const shot = async (name) => {
    await page.waitForTimeout(800);
    await page.screenshot({ path: path.join(outDir, `keys-${name}.png`) });
  };
  await page.goto(`${mock.url}/${DAF}`);
  await page.waitForTimeout(5000);
  await page.mouse.dblclick(640, 400);
  await page.waitForTimeout(600);
  await shot('1-zoomed-glosses');
  for (let i = 0; i < 4; i++) await page.keyboard.press('ArrowDown');
  await shot('2-arrowdown');
  await page.keyboard.press('Control+Equal');
  await page.keyboard.press('Control+Equal');
  await shot('3-ctrl-plus');
  await page.keyboard.press('Control+Minus');
  await shot('4-ctrl-minus');
  // Far down the page, then out: the list keeps that part in view.
  for (let i = 0; i < 30; i++) await page.keyboard.press('ArrowDown');
  await page.waitForTimeout(400);
  await shot('5-far-down');
  await page.keyboard.press('Control+Digit0');
  await shot('6-ctrl-0-fit');
  // Zoomed again, reader mode by a long press, then stepping on.
  await page.mouse.dblclick(640, 400);
  await page.waitForTimeout(600);
  await page.mouse.move(640, 500);
  await page.mouse.down();
  await page.waitForTimeout(700);
  await page.mouse.up();
  await page.waitForTimeout(500);
  for (let i = 0; i < 12; i++) {
    await page.keyboard.press('ArrowRight');
    await page.waitForTimeout(120);
  }
  await shot('7-reader-mode-stepped');
  if (errors.length) console.log('keys errors:', errors.slice(0, 5));
  await context.close();
}

/** On a phone, the top bar hidden by scrolling comes back with the zoom. */
async function bar() {
  const { context, page, errors, cdp } = await open({ width: 390, height: 844, touch: true, extra: { dafZoomHintSeen: true } });
  await page.goto(`${mock.url}/${DAF}`);
  await page.waitForTimeout(5000);
  await touch(cdp, [[{ x: 200, y: 700 }, { x: 200, y: 450 }]], 12, 30);
  await page.waitForTimeout(800);
  await page.screenshot({ path: path.join(outDir, 'bar-1-scrolled.png') });
  await tapTouch(cdp, 200, 400);
  await page.waitForTimeout(90);
  await tapTouch(cdp, 200, 400);
  await page.waitForTimeout(900);
  await page.screenshot({ path: path.join(outDir, 'bar-2-zoomed.png') });
  if (errors.length) console.log('bar errors:', errors.slice(0, 5));
  await context.close();
}

await keys();
await bar();
await panel();
await run('phone', { width: 390, height: 844, touch: true });
await run('desktop', { width: 1280, height: 860, touch: false });
await browser.close();
mock.close();
console.log('done', mock.calls?.length ?? '');
