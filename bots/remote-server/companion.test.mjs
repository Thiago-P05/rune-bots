import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const TOKEN = 'test-token-0123456789abcdef';
const home = fs.mkdtempSync(path.join(os.tmpdir(), 'bots-remote-test-'));
const configDir = path.join(home, '.config', 'opencode');
let base = '';
let child = null;

const b64 = (s) => Buffer.from(s, 'utf8').toString('base64');
function call(method, p, body, token) {
  const headers = { 'content-type': 'application/json' };
  if (token !== null) headers['x-bots-token'] = token || TOKEN;
  return fetch(base + p, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
}

before(async () => {
  const serverFile = fileURLToPath(new URL('./bots-remote-server.mjs', import.meta.url));
  child = spawn(process.execPath, [serverFile], {
    env: { ...process.env, BOTS_REMOTE_TOKEN: TOKEN, BOTS_REMOTE_PORT: '0', BOTS_HOME: home },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  base = await new Promise((resolve, reject) => {
    let buf = '';
    const timer = setTimeout(() => reject(new Error('server did not start: ' + buf)), 15000);
    child.stdout.on('data', (d) => {
      buf += d;
      const m = buf.match(/127\.0\.0\.1:(\d+)/);
      if (m) { clearTimeout(timer); resolve('http://127.0.0.1:' + m[1]); }
    });
    child.stderr.on('data', (d) => { buf += d; });
    child.on('exit', (code) => { clearTimeout(timer); reject(new Error('server exited ' + code + ': ' + buf)); });
  });
});

after(() => {
  if (child) child.kill();
  fs.rmSync(home, { recursive: true, force: true });
});

test('health requires the token and reports server paths', async () => {
  assert.equal((await call('GET', '/health', undefined, 'wrong-token-xxxxx')).status, 401);
  assert.equal((await call('GET', '/health', undefined, null)).status, 401);
  const r = await call('GET', '/health');
  assert.equal(r.status, 200);
  const j = await r.json();
  assert.equal(j.ok, true);
  assert.equal(j.configDir, configDir);
  assert.equal(j.home, home);
  assert.ok(j.defaultRoot.startsWith(home));
});

test('write-pack writes memory, archive and topics; traversal is rejected', async () => {
  const pack = ['MEM\t' + b64('# Memory\n'), 'ARCHIVE\t' + b64('# Archive\n'), 'TOPIC\tdrinks.md\t' + b64('likes tea\n')].join('\n');
  assert.equal((await call('POST', '/write-pack', { botId: 'alpha', pack })).status, 200);
  const dir = path.join(configDir, 'bots', 'alpha');
  assert.equal(fs.readFileSync(path.join(dir, 'MEMORY.md'), 'utf8'), '# Memory\n');
  assert.equal(fs.readFileSync(path.join(dir, 'archive.md'), 'utf8'), '# Archive\n');
  assert.equal(fs.readFileSync(path.join(dir, 'topics', 'drinks.md'), 'utf8'), 'likes tea\n');
  assert.equal((await call('POST', '/write-pack', { botId: '../evil', pack })).status, 400);
  const evilPack = ['MEM\t' + b64('x'), 'ARCHIVE\t' + b64('y'), 'TOPIC\t../escape.md\t' + b64('z')].join('\n');
  assert.equal((await call('POST', '/write-pack', { botId: 'alpha', pack: evilPack })).status, 400);
  assert.equal(fs.existsSync(path.join(configDir, 'bots', 'escape.md')), false);
});

test('write-agent then remove deletes agent and memory files', async () => {
  assert.equal((await call('POST', '/write-agent', { agentId: 'alpha', contentBase64: b64('---\nmode: all\n') })).status, 200);
  const agent = path.join(configDir, 'agents', 'alpha.md');
  assert.equal(fs.readFileSync(agent, 'utf8'), '---\nmode: all\n');
  assert.equal((await call('POST', '/remove', { agentId: 'alpha' })).status, 200);
  assert.equal(fs.existsSync(agent), false);
  assert.equal(fs.existsSync(path.join(configDir, 'bots', 'alpha', 'MEMORY.md')), false);
});

test('ensure-dir confines to the server home', async () => {
  const inside = path.join(home, 'OpenCode Bots', 'beta');
  assert.equal((await call('POST', '/ensure-dir', { path: inside })).status, 200);
  assert.ok(fs.statSync(inside).isDirectory());
  const outside = path.join(home, '..', 'outside-bots-remote');
  assert.equal((await call('POST', '/ensure-dir', { path: outside })).status, 400);
});

test('knowledge write and read round-trip, skill write and remove', async () => {
  assert.equal((await call('POST', '/write-knowledge', { agentId: 'beta', lines: ['note.md\t' + b64('hello knowledge')] })).status, 200);
  const r = await call('GET', '/knowledge?agentId=beta');
  assert.equal(r.status, 200);
  const j = await r.json();
  assert.equal(j.docs.length, 1);
  assert.equal(j.docs[0].name, 'note.md');
  assert.equal(j.docs[0].content, 'hello knowledge');
  assert.equal((await call('POST', '/write-skill', { skillId: 'my-skill', contentBase64: b64('# Skill\n') })).status, 200);
  assert.equal(fs.readFileSync(path.join(configDir, 'skills', 'my-skill', 'SKILL.md'), 'utf8'), '# Skill\n');
  assert.equal((await call('POST', '/remove-skill', { skillId: 'my-skill' })).status, 200);
  assert.equal(fs.existsSync(path.join(configDir, 'skills', 'my-skill')), false);
});

test('unknown route is 404 and bad token on POST is 401', async () => {
  assert.equal((await call('POST', '/nope', {})).status, 404);
  assert.equal((await call('POST', '/write-pack', { botId: 'alpha', pack: '' }, 'bad-token-xxxxxxxx')).status, 401);
});
