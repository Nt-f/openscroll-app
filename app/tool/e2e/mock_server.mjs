// A mock ArtScroll API speaking the real protocol, plus a static server for
// the web build. Shared by the end-to-end check and the corpus screenshots.
//
// Requests are form-encoded and HMAC-signed with the device id; every
// signature is verified exactly as the server would. Responses are AES-256-CBC
// payloads keyed by the device id; files travel gzipped and base64-encoded.
import crypto from 'crypto';
import fs from 'fs';
import http from 'http';
import path from 'path';
import zlib from 'zlib';

export const DEVICE = '0123456789abcdef0123456789abcdef';

const seal = (obj) => {
  const c = crypto.createCipheriv('aes-256-cbc', Buffer.from(DEVICE), Buffer.alloc(16));
  return Buffer.concat([c.update(JSON.stringify(obj)), c.final()]).toString('base64');
};

const types = {
  '.js': 'text/javascript', '.mjs': 'text/javascript', '.html': 'text/html', '.json': 'application/json',
  '.wasm': 'application/wasm', '.ttf': 'font/ttf', '.otf': 'font/otf', '.png': 'image/png', '.gz': 'application/gzip',
};

/**
 * @param {object} o
 * @param {string} o.webDir  the Flutter web build
 * @param {(name: string) => Buffer | undefined} o.file  file contents by name
 * @param {Record<string, object[]>} o.toc  contents rows by sku
 * @param {number} [o.port]
 */
export async function startMock({ webDir, file, toc, port = 8099 }) {
  const calls = [];
  const api = (body) => {
    const p = Object.fromEntries(new URLSearchParams(body));
    const { _signature, ...rest } = p;
    const sorted = Object.entries(rest).sort(([a], [b]) => a.localeCompare(b));
    sorted.push(['_secret', DEVICE]);
    const expected = crypto.createHmac('sha256', DEVICE).update(new URLSearchParams(sorted).toString()).digest('hex');
    calls.push(`${p._method}${_signature === expected ? '' : ' BAD-SIGNATURE'}`);
    if (_signature !== expected) return { error: 'bad signature' };
    switch (p._method) {
      case 'register':
        return { data: seal({ token: 'session-token' }) };
      case 'page': {
        // Paged like the real API: `start`/`limit` select a window, `total` counts all.
        const all = toc[p.sku] ?? [];
        const start = Number(p.start ?? 0), limit = Number(p.limit ?? 20);
        return { data: seal({ pages: all.slice(start, start + limit), total: all.length, start, limit }) };
      }
      case 'file': {
        const bytes = file(p.filename);
        if (!bytes) return { error: 'not owned' };
        return { data: seal({ files: [{ filename: p.filename, base64: zlib.gzipSync(bytes).toString('base64') }], total: 1, limit: 1 }) };
      }
    }
    return { error: 'unknown method' };
  };

  const server = http.createServer((req, res) => {
    if (req.url.startsWith('/api/')) {
      let body = '';
      req.on('data', (c) => (body += c));
      req.on('end', () => {
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify(api(body)));
      });
      return;
    }
    const target = path.join(webDir, decodeURIComponent(req.url.split('?')[0]).replace(/^\/$/, '/index.html'));
    fs.readFile(target, (err, data) => {
      if (err) {
        res.writeHead(404);
        res.end();
        return;
      }
      res.writeHead(200, { 'content-type': types[path.extname(target)] ?? 'application/octet-stream' });
      res.end(data);
    });
  });
  await new Promise((r) => server.listen(port, r));
  return { calls, url: `http://localhost:${port}`, close: () => server.close() };
}

/** A browser context with the device id (and optionally settings) preset. */
export async function newPage(browser, { width = 1280, height = 860, dark = false, settings } = {}) {
  const context = await browser.newContext({ viewport: { width, height }, colorScheme: dark ? 'dark' : 'light', deviceScaleFactor: 1 });
  await context.addInitScript(
    ([id, settings]) => {
      localStorage.setItem('flutter.openscroll.device-id', JSON.stringify(id));
      if (settings) localStorage.setItem('flutter.openscroll.settings.v2', JSON.stringify(JSON.stringify(settings)));
    },
    [DEVICE, settings],
  );
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  return { context, page, errors };
}
