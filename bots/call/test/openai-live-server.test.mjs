// node test/openai-live-server.test.mjs — the real server against a fake OpenAI API (OPENAI_API_BASE).
// Its own temp Rune database, .env and settings: never reads the real call/.env or Rune's data, no key needed.
import http from 'node:http';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

const KEY = 'sk-fake-LIVE-0123456789';
const seen = [];
const fake = http.createServer((req, res) => {
  const chunks = [];
  req.on('data', (c) => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks).toString('utf8');
    seen.push({ method: req.method, url: req.url, auth: req.headers.authorization, type: req.headers['content-type'] || '', body });
    if (req.url === '/v1/live/sessions') {
      res.statusCode = 201; res.setHeader('content-type', 'application/json');
      return res.end(JSON.stringify({ session: { id: 'live_123' }, transport: { type: 'webrtc', sdp: 'v=0 live-answer' } }));
    }
    if (req.url === '/v1/realtime/calls') { res.statusCode = 201; res.setHeader('location', '/v1/realtime/calls/rtc_9'); return res.end('v=0 rt-answer'); }
    if (req.url === '/v1/realtime/calls/rtc_9/hangup') { res.statusCode = 200; return res.end(''); }
    res.statusCode = 404; res.end('{}');
  });
});
await new Promise((r) => fake.listen(0, '127.0.0.1', r));

const tmp = mkdtempSync(path.join(tmpdir(), 'rune-call-live-test-'));
const db = new DatabaseSync(path.join(tmp, 'opencode.sqlite'));
db.exec('CREATE TABLE state (name TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (name, key))');
db.prepare('INSERT INTO state (name, key, value) VALUES (?, ?, ?)').run('plugin.bots', 'bots', JSON.stringify({ 'bot-live': { id: 'bot-live', name: 'Lumi', model: 'opencode/x' } }));
db.close();
writeFileSync(path.join(tmp, '.env'), '');
process.env.RUNE_OPENCODE_DIR = tmp;
process.env.RUNE_CALL_ENV_FILE = path.join(tmp, '.env');
process.env.RUNE_CALL_SETTINGS_FILE = path.join(tmp, 'callsettings.json');
for (const k of ['ELEVENLABS_API_KEY', 'ELEVENLABS_AGENT_ID', 'XAI_API_KEY', 'OPENAI_LIVE_BACKEND_MODEL']) delete process.env[k];
process.env.FISH_API_KEY = 'k'; process.env.FISH_AGENT_ID = 'ag'; process.env.FISH_API_BASE = 'http://127.0.0.1:9';
process.env.OPENAI_API_KEY = KEY;
process.env.OPENAI_API_BASE = `http://127.0.0.1:${fake.address().port}`;

const { server } = await import('../server.mjs');
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const base = `http://127.0.0.1:${server.address().port}`;
const H = { 'x-rune-call': '1', 'content-type': 'application/json' };
const post = async (p, body) => { const r = await fetch(base + p, { method: 'POST', headers: H, body: JSON.stringify(body) }); const text = await r.text(); return { status: r.status, text, json: JSON.parse(text || '{}') }; };
const OFFER = 'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n';

// 1. GPT-Live: JSON { session, transport } to /v1/live/sessions, tools under delegation.responses.tools, never session.tools.
const r1 = await post('/api/openai/call', { runeBotId: 'bot-live', voiceId: 'openai-luciernaga', voiceModel: 'gpt-live-1.1', sdp: OFFER });
assert.equal(r1.status, 200, r1.text);
assert.equal(r1.json.mode, 'live');
assert.equal(r1.json.sdp, 'v=0 live-answer');
assert.match(r1.json.session_id, /^live_[0-9a-f]{16}$/);
assert.ok(!r1.text.includes(KEY), 'the key never reaches the page');
const up = seen.at(-1);
assert.equal(up.method, 'POST'); assert.equal(up.url, '/v1/live/sessions');
assert.equal(up.auth, `Bearer ${KEY}`); assert.match(up.type, /^application\/json/);
const sent = JSON.parse(up.body);
assert.deepEqual(Object.keys(sent).sort(), ['session', 'transport']);
assert.deepEqual(sent.transport, { type: 'webrtc', sdp: OFFER });
assert.ok(!('tools' in sent.session), 'no session.tools (400 unknown_parameter)');
assert.equal(sent.session.model, 'gpt-live-1.1');
assert.deepEqual(sent.session.audio, { output: { voice: 'luciernaga' } });
assert.match(sent.session.instructions, /Lumi/);
assert.equal(sent.session.delegation.type, 'responses');
assert.equal(sent.session.delegation.responses.model, 'gpt-6-luna');
assert.deepEqual(sent.session.delegation.responses.tools.map((t) => t.name), ['think_with_opencode', 'end_call']);
assert.equal(sent.session.input[0].role, 'developer', 'greeting as a startup developer message');

// 2. Backend model override from the environment.
process.env.OPENAI_LIVE_BACKEND_MODEL = 'gpt-5.6-terra';
const r2 = await post('/api/openai/call', { runeBotId: 'bot-live', voiceId: 'openai-luciernaga', sdp: OFFER });
assert.equal(r2.json.mode, 'live');
assert.equal(JSON.parse(seen.at(-1).body).session.delegation.responses.model, 'gpt-5.6-terra');
delete process.env.OPENAI_LIVE_BACKEND_MODEL;

// 3. Hanging up a live session makes no upstream call (the browser sends session.close on the data channel).
const before = seen.length;
const e1 = await post(`/api/end/${r1.json.session_id}`, {});
assert.equal(e1.status, 200);
assert.equal(seen.length, before, 'no HTTP hangup for GPT-Live WebRTC');

// 4. Realtime path unchanged: multipart to /v1/realtime/calls with session.tools, hangup upstream.
const r3 = await post('/api/openai/call', { runeBotId: 'bot-live', voiceId: '692eb1e1023242219dc8caae8c56fb12', voiceModel: 'gpt-realtime-2.1', sdp: OFFER });
assert.equal(r3.status, 200, r3.text);
assert.equal(r3.json.mode, 'realtime');
assert.equal(r3.json.sdp, 'v=0 rt-answer');
const rt = seen.at(-1);
assert.equal(rt.url, '/v1/realtime/calls'); assert.match(rt.type, /^multipart\/form-data/);
assert.match(rt.body, /"tools":\[/);
await post(`/api/end/${r3.json.session_id}`, {});
assert.equal(seen.at(-1).url, '/v1/realtime/calls/rtc_9/hangup');

for (const s of seen) assert.equal(s.auth, `Bearer ${KEY}`);
console.log('OK openai-live-server:', seen.length, 'fake OpenAI calls; live body shape, backend override, no live HTTP hangup, realtime unchanged');
server.close(); fake.close(); rmSync(tmp, { recursive: true, force: true });
