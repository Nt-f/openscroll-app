// Precomputes the daily-learning calendars into assets/data/learning.json.gzip.
//
// The schedules are @hebcal/learning's (BSD-2-Clause) — Daf Yomi, Amud Yomi,
// Mishnah Yomi, Rambam, Kitzur, Chofetz Chaim and the rest — run once over a
// span of days so every platform shows exactly what the web app showed, with
// no network and no Dart port of each schedule. Oraysa is computed in Dart.
//
//   cd tool && npm i @hebcal/core@6 @hebcal/learning@6 && node build-learning.mjs
//
// Each calendar is stored as a dictionary of distinct readings plus one index
// per day, which gzips to ~110 KB for 21 years.
import { HDate, DailyLearning } from '@hebcal/core';
import '@hebcal/learning';
import fs from 'fs';
import path from 'path';
import zlib from 'zlib';

const types = [
  'dafyomi', 'dirshuamudyomi', 'dafweekly', 'yerushalmi-schottenstein', 'mishnayomi', 'perekyomi',
  'kitzurshulchanaruch', 'chofetzchaim', 'shemirathalashon', 'rambam1', 'rambam3', 'seferhamitzvot',
];
const START = [2025, 0, 1];
const DAYS = 7670; // through 2045

const start = new Date(Date.UTC(...START));
const out = { start: start.toISOString().slice(0, 10), days: DAYS, hebrew: [], calendars: {} };
const seen = {};
for (const t of types) {
  out.calendars[t] = { dict: [], idx: [] };
  seen[t] = new Map();
}
for (let i = 0; i < DAYS; i++) {
  const utc = new Date(start.getTime() + i * 864e5);
  const hd = new HDate(new Date(utc.getUTCFullYear(), utc.getUTCMonth(), utc.getUTCDate()));
  out.hebrew.push(hd.render('ashkenazi'));
  for (const t of types) {
    let event = null;
    try {
      event = DailyLearning.lookup(t, hd, false);
    } catch {}
    const reading = event ? event.basename() : '';
    if (!seen[t].has(reading)) {
      seen[t].set(reading, out.calendars[t].dict.length);
      out.calendars[t].dict.push(reading);
    }
    out.calendars[t].idx.push(seen[t].get(reading));
  }
}
const target = path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'assets', 'data', 'learning.json.gzip');
fs.writeFileSync(target, zlib.gzipSync(JSON.stringify(out), { level: 9 }));
console.log(`wrote ${target} (${fs.statSync(target).size} bytes)`);
