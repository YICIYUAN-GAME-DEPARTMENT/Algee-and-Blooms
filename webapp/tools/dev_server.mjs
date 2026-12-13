import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { onRequestPost } from '../functions/api/telemetry.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '..');
const useDist = process.argv.includes('--dist');
const portArg = process.argv.find((arg) => arg.startsWith('--port='));
const port = portArg ? Number(portArg.split('=')[1]) : 8788;
const staticRoot = useDist ? path.join(root, 'dist') : root;
const wasmFallbackRoot = path.join(
  root,
  'wasm',
  'bin',
  'Release',
  'net10.0',
  'publish',
  'wwwroot',
);

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.wav': 'audio/wav',
  '.ttf': 'font/ttf',
  '.txt': 'text/plain; charset=utf-8',
};

const mockRows = [];
const seenIds = new Set();
const mockDb = {
  prepare() {
    return {
      args: [],
      bind(...args) {
        this.args = args;
        return this;
      },
    };
  },
  async batch(stmts) {
    for (const stmt of stmts) {
      const eventId = stmt.args[0];
      if (!seenIds.has(eventId)) {
        seenIds.add(eventId);
        mockRows.push({
          event_id: stmt.args[0],
          event_name: stmt.args[2],
          ts: stmt.args[3],
          attempt_id: stmt.args[6],
          seed: stmt.args[9],
          tier: stmt.args[10],
          algorithm_score: stmt.args[11],
          player_score: stmt.args[12],
          steps: stmt.args[13],
          result: stmt.args[14],
          payload: JSON.parse(stmt.args[15]),
        });
      }
    }
    return stmts.map(() => ({ success: true }));
  },
};

function resolveFile(urlPath) {
  const rel = urlPath === '/' ? 'index.html' : urlPath.replace(/^\/+/, '');
  const primary = path.join(staticRoot, rel);
  if (primary.startsWith(staticRoot) && fs.existsSync(primary) && !fs.statSync(primary).isDirectory()) {
    return primary;
  }
  if (!useDist && rel.startsWith('_framework/')) {
    const fallback = path.join(wasmFallbackRoot, rel);
    if (fallback.startsWith(wasmFallbackRoot) && fs.existsSync(fallback)) {
      return fallback;
    }
  }
  return null;
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', `http://127.0.0.1:${port}`);

  if (url.pathname === '/api/telemetry' && req.method === 'POST') {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    const webReq = new Request(url.toString(), {
      method: 'POST',
      headers: req.headers,
      body,
    });
    const webRes = await onRequestPost({
      request: webReq,
      env: { TELEMETRY_DB: mockDb },
    });
    res.writeHead(webRes.status, Object.fromEntries(webRes.headers.entries()));
    res.end(await webRes.text());
    return;
  }

  if (url.pathname === '/api/telemetry/debug' && req.method === 'GET') {
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify({ count: mockRows.length, events: mockRows }));
    return;
  }

  const filePath = resolveFile(decodeURIComponent(url.pathname));
  if (!filePath) {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not Found');
    return;
  }

  const ext = path.extname(filePath).toLowerCase();
  res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
  fs.createReadStream(filePath).pipe(res);
});

server.listen(port, '127.0.0.1', () => {
  console.log(`DEV_SERVER_READY http://127.0.0.1:${port} (root=${staticRoot})`);
});
