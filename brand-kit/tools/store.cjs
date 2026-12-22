// Draws the store graphics into ../store: Apple's product page header, search
// results and universal assets, and Google Play's feature graphic. Everything
// that matters stays inside the safe areas of Apple's creative assets
// specifications. Run: node brand-kit/tools/store.cjs (needs Chrome).
// `--guides` outlines the safe area, for checking.
const { chromium } = require('../../node_modules/@playwright/test');
const fs = require('fs'), path = require('path');
const kit = path.join(__dirname, '..'), fonts = path.join(kit, '../app/assets/fonts');
const b64 = (f) => fs.readFileSync(f).toString('base64');
const mark = fs.readFileSync(path.join(kit, 'svg/lockup-horizontal-dark.svg'), 'utf8');
const guides = process.argv.includes('--guides');

// [cloth, title, Hebrew, volumes]; the cloths are the app's own shelves.
const C = { bavli: '#6E2A2A', siddur: '#22344F', yeru: '#2F4A3A', torah: '#5A3B22', mish: '#2E4E58', hal: '#4B2F4A', mach: '#6A5220' };
const lying = [
  [C.bavli, 'Berachos', 'ברכות'], [C.mish, 'Mishnayos', 'משניות'], [C.hal, 'Halachah', 'הלכה'],
  [C.torah, 'Chumash', 'חומש'], [C.siddur, 'Siddur', 'סידור'],
];
const standing = [
  [C.siddur, 'Siddur', 'סידור', 2], [C.torah, 'Bereishis', 'בראשית', 3], [C.torah, 'Shemos', 'שמות', 2], [C.torah, 'Vayikra', 'ויקרא', 2], [C.torah, 'Bamidbar', 'במדבר', 2], [C.torah, 'Devarim', 'דברים', 3],
  ...[['Berachos', 'ברכות', 2], ['Shabbos', 'שבת', 4], ['Eruvin', 'עירובין', 2], ['Pesachim', 'פסחים', 3], ['Yoma', 'יומא', 2], ['Succah', 'סוכה', 2], ['Beitzah', 'ביצה', 1], ['Taanis', 'תענית', 1], ['Megillah', 'מגילה', 1], ['Yevamos', 'יבמות', 3], ['Kesubos', 'כתובות', 3], ['Gittin', 'גיטין', 2], ['Sanhedrin', 'סנהדרין', 3], ['Chullin', 'חולין', 4], ['Niddah', 'נדה', 2]].map((x) => [C.bavli, ...x]),
  ...[['Zeraim', 'זרעים', 3], ['Moed', 'מועד', 2], ['Nashim', 'נשים', 2], ['Nezikin', 'נזיקין', 2], ['Kodashim', 'קדשים', 2], ['Taharos', 'טהרות', 3]].map((x) => [C.mish, ...x]),
  [C.hal, 'Halachah', 'הלכה', 3], [C.hal, 'Kitzur', 'קיצור', 2], [C.mach, 'Mussar', 'מוסר', 2],
];
const spine = ([c, t, h, v], i, u) => `<div class="s" style="--c:${c};width:${(30 + v * 9) * u}px;height:${(210 - ((i * 7) % 4) * 6) * u}px;font-size:${17 * u}px;border-top-width:${4 * u}px"><b>${t}</b><i>${h}</i></div>`;
const shelf = (u) => `<div class="shelf" style="gap:${3 * u}px">${standing.map((b, i) => spine(b, i, u)).join('')}</div>`;
const pile = (w, h) => `<div class="pile" style="width:${w}px">${lying.map(([c, t, he], i) => `<div class="b" style="--c:${c};height:${h}px;font-size:${h * 0.42}px;margin-right:${[0, 0.05, 0.02, 0.07, 0.03][i] * w}px"><u></u><b>${t}</b><i>${he}</i><u></u></div>`).join('')}</div>`;

// Each: size, safe area [x, y, w, h], and its picture.
const assets = {
  'apple-product-page-header': { size: [3840, 1646], safe: [1097, 493, 1646, 661],
    html: `<div class="mark" style="left:1240px;top:510px;width:1360px">${mark}</div><div class="foot">${shelf(2.75)}<hr style="height:26px"></div>` },
  'apple-search-results': { size: [3840, 2560], safe: [836, 765, 2168, 1030],
    html: `<div class="mark" style="left:1220px;top:775px;width:1400px">${mark}</div><div class="pileat" style="left:836px;top:1225px">${pile(2168, 270)}</div>` },
  'apple-universal': { size: [5244, 2950], safe: [1921, 660, 1402, 962],
    html: `<div class="mark" style="left:1951px;top:880px;width:1342px">${mark}</div><div class="foot">${shelf(4.6)}<hr style="height:44px"></div>` },
  'play-feature-graphic': { size: [1024, 500], safe: [152, 60, 720, 380],
    html: `<div class="mark" style="left:272px;top:88px;width:480px">${mark}</div><div class="foot">${shelf(1.02)}<hr style="height:9px"></div>` },
};
const css = `
@font-face{font-family:L;font-weight:700;src:url(data:font/ttf;base64,${b64(fonts + '/Literata-Bold.ttf')})}
@font-face{font-family:H;font-weight:700;src:url(data:font/ttf;base64,${b64(fonts + '/FrankRuhlLibre-Bold.ttf')})}
*{margin:0;box-sizing:border-box}body{background:#000;overflow:hidden;position:relative}
.mark{position:absolute}.mark svg{display:block;width:100%;height:auto}
.foot{position:absolute;left:0;right:0;bottom:0}.foot hr{border:0;background:#B89F74}
.shelf{display:flex;align-items:flex-end;justify-content:center;width:max-content;margin-left:50%;transform:translateX(-50%)}
.s,.b{color:#E6C983;font-family:L;font-weight:700}
.s{flex:none;border-top:solid #C9AE6E;border-radius:.2em .2em 0 0;display:flex;flex-direction:column;align-items:center;justify-content:space-between;padding:.7em 0;
 background:linear-gradient(90deg,color-mix(in srgb,var(--c),#fff 12%),var(--c) 12%,var(--c) 82%,color-mix(in srgb,var(--c),#000 32%))}
.s b{writing-mode:vertical-rl;letter-spacing:.03em}.s i,.b i{font:700 .86em H}
.pileat{position:absolute}.b{display:flex;align-items:center;gap:.7em;padding:0 .45em;margin-bottom:.05em;border-radius:.1em;color:#F8F0DC;
 background:linear-gradient(180deg,color-mix(in srgb,var(--c),#fff 12%),var(--c) 12%,var(--c) 82%,color-mix(in srgb,var(--c),#000 32%))}
.b u{align-self:stretch;width:.06em;background:#E6C983}.b b{flex:1}.b i{font-size:1.05em;color:#E6C983}
.g{position:absolute;outline:6px solid #0ff}`;
(async () => {
  const out = path.join(kit, 'store'); fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch({ channel: 'chrome' });
  await Promise.all(Object.entries(assets).map(async ([name, a]) => {
    const [w, h] = a.size, [x, y, sw, sh] = a.safe;
    const page = await browser.newPage({ viewport: { width: w, height: h } });
    await page.setContent(`<style>${css}body{width:${w}px;height:${h}px}</style>${a.html}${guides ? `<div class="g" style="left:${x}px;top:${y}px;width:${sw}px;height:${sh}px"></div>` : ''}`);
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path: path.join(guides ? require('os').tmpdir() : out, `${name}.png`) });
  }));
  await browser.close();
})();
