#!/usr/bin/env node
// Connects to Antigravity's local Chrome DevTools Protocol port, injects patch.js
// into every Hub window (on load and on hot-reload when patch.js changes),
// and exits cleanly when Antigravity closes.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.AGY_CDP_PORT || 9333);
const BASE_URL = `http://127.0.0.1:${PORT}`;
const PATCH_PATH = path.join(__dirname, 'patch.js');
const LOG_PATH = path.join(__dirname, 'injector.log');
const PID_PATH = path.join(__dirname, 'injector.pid');

function log(...args) {
  const line = `[${new Date().toISOString()}] ${args.join(' ')}\n`;
  try {
    fs.appendFileSync(LOG_PATH, line);
  } catch {}
}

// Single-instance guard
try {
  if (fs.existsSync(PID_PATH)) {
    const oldPid = Number(fs.readFileSync(PID_PATH, 'utf8').trim());
    if (oldPid && oldPid !== process.pid) {
      try {
        process.kill(oldPid, 0);
        // Existing injector is still alive — exit quietly.
        process.exit(0);
      } catch {
        // Stale PID file, continue.
      }
    }
  }
  fs.writeFileSync(PID_PATH, String(process.pid));
} catch {}

function cleanupPid() {
  try {
    if (fs.existsSync(PID_PATH) && Number(fs.readFileSync(PID_PATH, 'utf8').trim()) === process.pid) {
      fs.unlinkSync(PID_PATH);
    }
  } catch {}
}
process.on('exit', cleanupPid);
process.on('SIGINT', () => process.exit(0));
process.on('SIGTERM', () => process.exit(0));

function readPatchSource() {
  return fs.readFileSync(PATCH_PATH, 'utf8');
}

function isHubTarget(t) {
  if (!t || !t.webSocketDebuggerUrl) return false;
  if (t.type !== 'page' && t.type !== 'webview') return false;
  const url = t.url || '';
  if (!url || url === 'about:blank' || url.startsWith('data:') || url.startsWith('devtools://')) {
    return false;
  }
  // Hub UI is served from localhost / 127.0.0.1
  return url.startsWith('http://127.0.0.1:') || url.startsWith('http://localhost:') || url.startsWith('https://127.0.0.1:') || url.startsWith('https://localhost:');
}

class CdpClient {
  constructor(target) {
    this.target = target;
    this.id = target.id;
    this.nextMsgId = 1;
    this.pending = new Map();
    this.scriptId = null;
    this.ws = null;
    this.closed = false;
  }

  connect() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(this.target.webSocketDebuggerUrl);
      this.ws = ws;
      ws.addEventListener('open', () => resolve());
      ws.addEventListener('error', (err) => reject(err));
      ws.addEventListener('close', () => {
        this.closed = true;
        for (const { reject: rej } of this.pending.values()) {
          rej(new Error('WebSocket closed'));
        }
        this.pending.clear();
      });
      ws.addEventListener('message', (event) => {
        try {
          const msg = JSON.parse(String(event.data));
          if (msg.id && this.pending.has(msg.id)) {
            const { resolve: res, reject: rej } = this.pending.get(msg.id);
            this.pending.delete(msg.id);
            if (msg.error) rej(new Error(msg.error.message || JSON.stringify(msg.error)));
            else res(msg.result);
          }
        } catch {}
      });
    });
  }

  send(method, params = {}) {
    if (this.closed || !this.ws || this.ws.readyState !== WebSocket.OPEN) {
      return Promise.reject(new Error('CDP socket not open'));
    }
    const id = this.nextMsgId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  async applyPatch(source) {
    await this.send('Page.enable');
    if (this.scriptId) {
      try {
        await this.send('Page.removeScriptToEvaluateOnNewDocument', { identifier: this.scriptId });
      } catch {}
    }
    const added = await this.send('Page.addScriptToEvaluateOnNewDocument', { source });
    this.scriptId = added?.identifier || null;
    await this.send('Runtime.evaluate', { expression: source, awaitPromise: false });
    log(`Injected patch into target ${this.id} (${this.target.url})`);
  }

  close() {
    this.closed = true;
    try {
      this.ws?.close();
    } catch {}
  }
}

const clients = new Map();
let everConnected = false;
let consecutiveFailures = 0;

async function fetchTargets() {
  const res = await fetch(`${BASE_URL}/json/list`, { signal: AbortSignal.timeout(2000) });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return await res.json();
}

async function pollTargets() {
  try {
    const targets = await fetchTargets();
    everConnected = true;
    consecutiveFailures = 0;

    const activeIds = new Set();
    const source = readPatchSource();

    for (const t of targets) {
      if (!isHubTarget(t)) continue;
      activeIds.add(t.id);
      if (clients.has(t.id) && !clients.get(t.id).closed) continue;

      const client = new CdpClient(t);
      clients.set(t.id, client);
      try {
        await client.connect();
        await client.applyPatch(source);
      } catch (err) {
        log(`Failed to attach to target ${t.id}:`, err.message || String(err));
        client.close();
        clients.delete(t.id);
      }
    }

    for (const [id, client] of clients.entries()) {
      if (!activeIds.has(id) || client.closed) {
        client.close();
        clients.delete(id);
      }
    }
  } catch {
    consecutiveFailures++;
    // Exit if Antigravity never came up after 45s, or closed after being connected for 10s.
    if ((!everConnected && consecutiveFailures >= 45) || (everConnected && consecutiveFailures >= 10)) {
      log('CDP endpoint gone — exiting injector.');
      process.exit(0);
    }
  }
}

// Hot-reload patch.js into all connected windows on edit
let reloadTimer = null;
fs.watch(PATCH_PATH, () => {
  clearTimeout(reloadTimer);
  reloadTimer = setTimeout(async () => {
    try {
      const source = readPatchSource();
      for (const client of clients.values()) {
        if (!client.closed) {
          await client.applyPatch(source).catch((err) => log('Hot-reload error:', err.message));
        }
      }
    } catch (err) {
      log('Failed reading patch.js on change:', err.message);
    }
  }, 150);
});

log(`Starting injector on ${BASE_URL} (PID ${process.pid})`);
setInterval(pollTargets, 1000);
pollTargets();
