// node test/openai-provider.test.mjs  (fake WebRTC/DOM, no browser, no server)
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const tick = (ms = 20) => new Promise((r) => setTimeout(r, ms));

// ---------- fake browser -------------------------------------------------------
const gum = [];
const micTrack = { kind: 'audio', enabled: true, stop() { this.stopped = true; } };
const micStream = { getAudioTracks: () => [micTrack], getTracks: () => [micTrack] };
const audioEls = [];
const order = []; // "dc" / "offer" to prove the data channel exists before the offer
const calls = [];
let sidSeq = 0;
let thinkStatus = 200;
let thinkBody = { status: 'done', summary: 'S1', note: 'N1' };
let callMode; // 'live' makes /api/openai/call answer like a GPT-Live session

class FakeDC {
  constructor(label) { this.label = label; this.readyState = 'connecting'; this.sent = []; this.onmessage = null; this.onopen = null; }
  send(raw) { if (this.readyState !== 'open') throw new Error('data channel is not open'); this.sent.push(JSON.parse(raw)); }
  close() { this.readyState = 'closed'; }
  open() { this.readyState = 'open'; this.onopen?.(); }
  deliver(ev) { this.onmessage?.({ data: JSON.stringify(ev) }); }
}
class FakePC {
  constructor() {
    FakePC.last = this;
    this.iceGatheringState = 'new'; this.connectionState = 'new';
    this.localDescription = null; this.remoteDescription = null;
    this.sentTracks = []; this.dc = null; this.ontrack = null; this.onconnectionstatechange = null;
    this.listeners = {};
  }
  createDataChannel(label) { order.push('dc'); this.dc = new FakeDC(label); return this.dc; }
  addTrack(t, s) { this.sentTracks.push({ track: t, stream: s }); }
  addEventListener(type, fn) { (this.listeners[type] ||= []).push(fn); }
  removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter((f) => f !== fn); }
  async createOffer() { order.push('offer'); return { type: 'offer', sdp: 'v=0 fake-offer' }; }
  async setLocalDescription(d) {
    this.localDescription = d; this.iceGatheringState = 'gathering';
    setTimeout(() => { this.iceGatheringState = 'complete'; for (const f of this.listeners.icegatheringstatechange || []) f(); }, 5);
  }
  async setRemoteDescription(d) { this.remoteDescription = d; this.connectionState = 'connected'; this.onconnectionstatechange?.(); }
  close() { this.connectionState = 'closed'; }
}

const define = (k, v) => Object.defineProperty(globalThis, k, { value: v, configurable: true, writable: true });
// Must extend Event: node's EventTarget only dispatches real Event instances.
define('CustomEvent', class CustomEvent extends Event { constructor(type, init = {}) { super(type); this.detail = init.detail; } });
define('navigator', { mediaDevices: { getUserMedia: async (c) => { gum.push(c); return micStream; } } });
define('MediaStream', class MediaStream { constructor(tracks) { this.tracks = tracks; } getAudioTracks() { return this.tracks; } });
define('RTCPeerConnection', FakePC);
define('document', {
  body: { appendChild(el) { audioEls.push(el); } },
  createElement(tag) {
    return {
      tagName: tag, dataset: {}, autoplay: false, hidden: false, srcObject: null,
      play() { return Promise.resolve(); }, pause() {},
      remove() { const i = audioEls.indexOf(this); if (i >= 0) audioEls.splice(i, 1); },
    };
  },
  querySelectorAll() { return audioEls.slice(); },
});
define('fetch', async (url, init = {}) => {
  calls.push({ url, method: init.method || 'GET', headers: init.headers || {}, body: init.body ? JSON.parse(init.body) : undefined });
  const reply = (o, status = 200) => ({ ok: status < 400, status, json: async () => o });
  if (url === '/api/openai/call') return reply({ session_id: `sid${++sidSeq}`, sdp: 'v=0 fake-answer', first_message: 'Hi there', ...(callMode ? { mode: callMode } : {}) });
  if (url.startsWith('/api/openai/think/')) return reply(thinkStatus === 200 ? thinkBody : { error: 'boom' }, thinkStatus);
  if (url.startsWith('/api/end/')) return reply({ ok: true });
  if (url.startsWith('/api/answers/')) return reply([]);
  if (url.startsWith('/api/approvals/')) return reply([]);
  return reply({});
});

const { OpenAIClient } = await import('../public/openai-provider.mjs');
const EVENTS = ['state', 'agentState', 'transcript', 'track', 'event', 'answer', 'approval', 'approvals', 'ended', 'error'];
const watch = (client) => { const log = []; for (const t of EVENTS) client.addEventListener(t, (e) => log.push({ type: t, detail: e.detail })); return log; };
const of = (log, type) => log.filter((e) => e.type === type).map((e) => e.detail);
const call = (url) => calls.find((c) => c.url === url);

// ---------- start: offer POST body ---------------------------------------------
const client = new OpenAIClient();
const log = watch(client);
assert.equal(client.active, false);
assert.equal(typeof client.runebots, 'function');
await client.start({ runeBotId: 'bot-1', model: 'model-x', voiceId: 'voice-y', instructions: 'be nice' });
assert.equal(client.active, true, 'active while the call is up');
const pc = FakePC.last;
const dc = pc.dc;
assert.equal(dc.label, 'oai-events', 'data channel name');
assert.ok(order.indexOf('dc') < order.indexOf('offer'), 'data channel created before the offer');
assert.deepEqual(gum[0], { audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
assert.deepEqual(pc.sentTracks, [{ track: micTrack, stream: micStream }], 'mic track added');
assert.deepEqual(pc.remoteDescription, { type: 'answer', sdp: 'v=0 fake-answer' });
const offerCall = call('/api/openai/call');
assert.equal(offerCall.method, 'POST');
assert.deepEqual(offerCall.body, { runeBotId: 'bot-1', model: 'model-x', voiceId: 'voice-y', instructions: 'be nice', sdp: 'v=0 fake-offer' });
assert.equal(offerCall.headers['x-rune-call'], '1');
assert.equal(offerCall.headers['content-type'], 'application/json');

const micTracks = of(log, 'track').filter((t) => t.kind === 'mic');
assert.equal(micTracks.length, 1);
assert.equal(micTracks[0].track, micTrack);
assert.deepEqual(of(log, 'state'), ['connecting'], 'connected waits for the channel');

// agent audio: hidden autoplay element, one per call even if triggered twice
const agentTrack = { kind: 'audio' };
pc.ontrack({ track: agentTrack });
pc.ontrack({ track: agentTrack });
assert.equal(audioEls.length, 1, 'duplicate agent track guarded');
assert.equal(audioEls[0].dataset.agent, '1');
assert.equal(audioEls[0].autoplay, true);
assert.equal(audioEls[0].hidden, true);
const agentTracks = of(log, 'track').filter((t) => t.kind === 'agent');
assert.equal(agentTracks.length, 1);
assert.equal(agentTracks[0].track, agentTrack);

// ---------- greeting on open ---------------------------------------------------
dc.open();
await tick();
assert.deepEqual(of(log, 'state'), ['connecting', 'connected']);
assert.deepEqual(dc.sent[0], {
  type: 'response.create',
  response: { instructions: 'Say exactly this sentence and nothing else: "Hi there"', tools: [], tool_choice: 'none' },
});

// ---------- event mapping ------------------------------------------------------
dc.deliver({ type: 'input_audio_buffer.speech_started' });
dc.deliver({ type: 'input_audio_buffer.speech_stopped' });
dc.deliver({ type: 'conversation.item.input_audio_transcription.completed', transcript: 'hola' });
dc.deliver({ type: 'conversation.item.input_audio_transcription.completed', transcript: '  ' });
dc.deliver({ type: 'response.created' });
dc.deliver({ type: 'output_audio_buffer.started' });
dc.deliver({ type: 'output_audio_buffer.stopped' });
dc.deliver({ type: 'response.output_audio_transcript.done', transcript: 'Hola!' });
dc.deliver({ type: 'output_audio_buffer.cleared' });
dc.deliver({ type: 'error', error: { message: 'boom' } });
dc.onmessage({ data: '{ not json' }); // malformed frames are ignored
await tick();
assert.deepEqual(of(log, 'agentState'), ['listening', 'thinking', 'thinking', 'speaking', 'listening', 'listening']);
assert.deepEqual(of(log, 'transcript'), [{ who: 'you', text: 'hola' }, { who: 'agent', text: 'Hola!' }], 'empty transcription dropped');
assert.deepEqual(of(log, 'error'), ['boom']);
assert.equal(of(log, 'event').length, 10, 'every parsed event is forwarded raw');
assert.deepEqual(of(log, 'event').at(-1), { type: 'error', error: { message: 'boom' } });

// ---------- think round-trip: /api/openai/think -> output -> gated response ---
dc.sent.length = 0;
dc.deliver({ type: 'response.created' }); // a response is now active
dc.deliver({ type: 'response.function_call_arguments.done', name: 'think_with_opencode', call_id: 'c1', arguments: JSON.stringify({ question: 'Q?', context: 'C' }) });
await tick(30);
assert.deepEqual(call('/api/openai/think/sid1').body, { question: 'Q?', context: 'C', call_id: 'c1' });
assert.deepEqual(dc.sent.map((m) => m.type), ['session.update', 'session.update', 'conversation.item.create'], 'restore + output before the response');
assert.deepEqual(dc.sent[0], {
  type: 'session.update',
  session: { type: 'realtime', audio: { input: { turn_detection: { type: 'semantic_vad', eagerness: 'low', create_response: false, interrupt_response: false } } } },
}, 'turn detection silenced while the tool runs');
assert.deepEqual(dc.sent[1], {
  type: 'session.update',
  session: { type: 'realtime', audio: { input: { turn_detection: { type: 'semantic_vad', eagerness: 'low', create_response: true, interrupt_response: true } } } },
}, 'turn detection restored before the answer');
assert.deepEqual(dc.sent[2], {
  type: 'conversation.item.create',
  item: { type: 'function_call_output', call_id: 'c1', output: JSON.stringify({ status: 'done', summary: 'S1', note: 'N1' }) },
});
assert.ok(!dc.sent.some((m) => m.type === 'response.create'), 'response.create gated while a response is active');
dc.deliver({ type: 'response.done' });
await tick();
assert.deepEqual(dc.sent.map((m) => m.type), ['session.update', 'session.update', 'conversation.item.create', 'response.create'], 'queued response.create flushed on response.done');

// failed think POST -> failed output, then response.create
thinkStatus = 500;
dc.sent.length = 0;
dc.deliver({ type: 'response.function_call_arguments.done', name: 'think_with_opencode', call_id: 'c2', arguments: '{"question":"Q2"}' });
await tick(30);
const failed = dc.sent.find((m) => m.type === 'conversation.item.create');
assert.deepEqual(JSON.parse(failed.item.output), { status: 'failed', summary: 'I could not do that right now.' });
assert.ok(dc.sent.some((m) => m.type === 'response.create'), 'still answers after a failed tool');
thinkStatus = 200;

// ---------- sendText ------------------------------------------------------------
dc.sent.length = 0;
dc.deliver({ type: 'response.created' });
client.sendText('hola');
await tick();
assert.deepEqual(dc.sent.map((m) => m.type), ['conversation.item.create']);
assert.deepEqual(dc.sent[0], { type: 'conversation.item.create', item: { type: 'message', role: 'user', content: [{ type: 'input_text', text: 'hola' }] } });
dc.deliver({ type: 'response.done' });
await tick();
assert.deepEqual(dc.sent.map((m) => m.type), ['conversation.item.create', 'response.create'], 'sendText response gated too');

// ---------- mute -----------------------------------------------------------------
client.setMuted(true);
assert.equal(micTrack.enabled, false);
client.setMuted(false);
assert.equal(micTrack.enabled, true);

// ---------- stop ------------------------------------------------------------------
await client.stop();
assert.equal(client.active, false);
assert.equal(call('/api/end/sid1').method, 'POST');
assert.equal(audioEls.length, 0, 'agent audio elements removed');
assert.equal(micTrack.stopped, true, 'mic track stopped');
assert.equal(of(log, 'ended').length, 0, 'stop() itself never emits ended');
assert.deepEqual(of(log, 'state').at(-1), 'idle');

// ---------- end_call -> ended {agent_hangup} --------------------------------------
const second = new OpenAIClient();
const log2 = watch(second);
await second.start({ runeBotId: 'bot-2' });
const pc2 = FakePC.last;
pc2.ontrack({ track: { kind: 'audio' } });
pc2.dc.open();
await tick();
assert.equal(of(log2, 'state').at(-1), 'connected');
pc2.dc.sent.length = 0;
pc2.dc.deliver({ type: 'response.created' });
pc2.dc.deliver({ type: 'response.function_call_arguments.done', name: 'end_call', call_id: 'bye1', arguments: '{}' });
await tick();
const bye = pc2.dc.sent.find((m) => m.type === 'conversation.item.create');
assert.equal(bye.item.call_id, 'bye1');
assert.ok(!pc2.dc.sent.some((m) => m.type === 'response.create'), 'end_call does not create a response');
assert.equal(of(log2, 'ended').length, 0, 'waits for the goodbye');
pc2.dc.deliver({ type: 'response.done' });
await tick();
assert.deepEqual(of(log2, 'ended'), [{ reason: 'agent_hangup' }]);
assert.equal(call('/api/end/sid2').method, 'POST');
assert.equal(audioEls.length, 0);
assert.deepEqual(of(log2, 'state').at(-1), 'idle');

// ---------- connection lost -------------------------------------------------------
const third = new OpenAIClient();
const log3 = watch(third);
await third.start({ runeBotId: 'bot-3' });
const pc3 = FakePC.last;
pc3.dc.open();
await tick();
pc3.connectionState = 'disconnected';
pc3.onconnectionstatechange?.();
await tick(3400);
assert.deepEqual(of(log3, 'ended'), [{ reason: 'connection_lost' }]);
assert.equal(call('/api/end/sid3').method, 'POST');

// ---------- GPT-Live mode (mode: 'live' from the server) ----------------------------
// Docs: developers.openai.com/api/docs/guides/live-conversations and /live-delegation.
callMode = 'live';
const lv = new OpenAIClient();
const logL = watch(lv);
await lv.start({ runeBotId: 'bot-4', voiceModel: 'gpt-live-1.1' });
const dcL = FakePC.last.dc;
dcL.open();
await tick();
assert.deepEqual(dcL.sent, [], 'no response.create greeting in live mode (the greeting is a startup developer message)');
assert.deepEqual(of(logL, 'state'), ['connecting'], 'connected waits for session.started');
dcL.deliver({ type: 'session.started', session: { id: 'live_1', model: 'gpt-live-1.1' } });
await tick();
assert.deepEqual(of(logL, 'state'), ['connecting', 'connected']);
assert.deepEqual(dcL.sent, [], 'nothing sent on session.started');

// captions: deltas -> interim captions, committed after a pause
dcL.deliver({ type: 'session.input_transcript.delta', delta: 'Hola', start_ms: 0, end_ms: 200 });
dcL.deliver({ type: 'session.input_transcript.delta', delta: ' amigo', start_ms: 200, end_ms: 400 });
dcL.deliver({ type: 'session.output_transcript.delta', delta: 'Hola!', start_ms: 500, end_ms: 700 });
await tick();
assert.deepEqual(of(logL, 'transcript'), [
  { who: 'you', text: 'Hola', interim: true },
  { who: 'you', text: 'Hola amigo', interim: true },
  { who: 'agent', text: 'Hola!', interim: true },
]);
await tick(1300);
assert.deepEqual(of(logL, 'transcript').filter((t) => !t.interim), [{ who: 'you', text: 'Hola amigo' }, { who: 'agent', text: 'Hola!' }]);
assert.deepEqual(of(logL, 'agentState'), ['listening', 'speaking', 'listening']);

// think_with_opencode via Responses delegation: nested response.output_item.done -> response.item.create + response.create
dcL.sent.length = 0;
dcL.deliver({ type: 'session.delegation.created', offset_ms: 900, delegation: { id: 'item_1', type: 'delegation', target: 'responses' }, response_id: 'resp_1' });
assert.equal(of(logL, 'agentState').at(-1), 'thinking');
dcL.deliver({ type: 'response.event', delegation_id: 'item_1', event: { type: 'response.function_call_arguments.done', item_id: 'fc_1', arguments: '{"question":"ignored"}' } });
await tick(30);
assert.equal(call('/api/openai/think/sid4'), undefined, 'arguments-done alone does not identify the call');
dcL.deliver({ type: 'response.event', delegation_id: 'item_1', event: { type: 'response.output_item.done', output_index: 0, item: { type: 'function_call', id: 'fc_1', call_id: 'call_9', name: 'think_with_opencode', arguments: JSON.stringify({ question: 'Q live', context: 'C live' }) } } });
await tick(30);
assert.deepEqual(call('/api/openai/think/sid4').body, { question: 'Q live', context: 'C live', call_id: 'call_9' });
assert.deepEqual(dcL.sent, [
  { type: 'response.item.create', item: { type: 'function_call_output', call_id: 'call_9', output: JSON.stringify({ status: 'done', summary: 'S1', note: 'N1' }) } },
  { type: 'response.create' },
], 'no session.update / conversation.item.create in live mode');

// typed text -> session.thinking.append with a reply request
dcL.sent.length = 0;
lv.sendText('hola "x"');
assert.deepEqual(dcL.sent, [{ type: 'session.thinking.append', delegation_id: null, content: 'The caller typed "hola \\"x\\"". Reply aloud now.' }]);

// user hang-up: session.close, wait for session.closed, then /api/end
dcL.sent.length = 0;
const stopping = lv.stop();
await tick();
assert.deepEqual(dcL.sent, [{ type: 'session.close' }]);
assert.equal(call('/api/end/sid4'), undefined, 'waits for session.closed first');
dcL.deliver({ type: 'session.closed', reason: 'close_requested', usage: { seconds: 12 } });
await stopping;
assert.equal(call('/api/end/sid4').method, 'POST');
assert.equal(of(logL, 'ended').length, 0, 'our own close is not reported as ended');
assert.equal(of(logL, 'state').at(-1), 'idle');

// end_call in live mode: output sent, waits for the farewell to stop, then closes
const lv2 = new OpenAIClient();
const logL2 = watch(lv2);
await lv2.start({ runeBotId: 'bot-5' });
const dcL2 = FakePC.last.dc;
dcL2.open();
dcL2.deliver({ type: 'session.started', session: { id: 'live_2' } });
await tick();
dcL2.sent.length = 0;
dcL2.deliver({ type: 'session.output_transcript.delta', delta: 'Adios!' });
dcL2.deliver({ type: 'response.event', delegation_id: 'item_2', event: { type: 'response.output_item.done', item: { type: 'function_call', call_id: 'bye9', name: 'end_call', arguments: '{}' } } });
await tick();
assert.deepEqual(dcL2.sent, [{ type: 'response.item.create', item: { type: 'function_call_output', call_id: 'bye9', output: JSON.stringify({ status: 'done', summary: 'Call ended.' }) } }]);
assert.equal(of(logL2, 'ended').length, 0, 'waits for the farewell');
await tick(1300);
assert.deepEqual(of(logL2, 'ended'), [{ reason: 'agent_hangup' }]);
assert.deepEqual(dcL2.sent.at(-1), { type: 'session.close' });
dcL2.deliver({ type: 'session.closed', reason: 'close_requested' });
await tick();
assert.equal(call('/api/end/sid5').method, 'POST');
assert.ok(of(logL2, 'transcript').some((t) => !t.interim && t.who === 'agent' && t.text === 'Adios!'));

// server-side close (expired): ended without sending session.close
const lv3 = new OpenAIClient();
const logL3 = watch(lv3);
await lv3.start({ runeBotId: 'bot-6' });
const dcL3 = FakePC.last.dc;
dcL3.open();
dcL3.deliver({ type: 'session.started', session: { id: 'live_3' } });
await tick();
dcL3.sent.length = 0;
dcL3.deliver({ type: 'session.closed', reason: 'expired' });
await tick();
assert.deepEqual(of(logL3, 'ended'), [{ reason: 'conversation_timeout' }]);
assert.deepEqual(dcL3.sent, [], 'no session.close after the server already closed');
assert.equal(call('/api/end/sid6').method, 'POST');
callMode = undefined;

// ---------- no key, no Authorization ---------------------------------------------
const src = readFileSync(new URL('../public/openai-provider.mjs', import.meta.url), 'utf8');
assert.ok(!/authorization/i.test(src), 'no Authorization anywhere in the provider');
assert.ok(!/OPENAI_API_KEY|sk-[A-Za-z0-9]{8}|apiKey\s*[:=]/i.test(src), 'no API key material in the provider');
assert.ok(!/^\s*import\s/m.test(src), 'no external imports');
for (const c of calls) for (const k of Object.keys(c.headers)) assert.ok(!/auth/i.test(k), `no auth header on ${c.url}`);
assert.ok(!JSON.stringify(calls).match(/authorization|sk-[A-Za-z0-9]{8}/i), 'no credentials in any request');

console.log('OK openai-provider: offer body, track/event mapping, think round-trip + gating, sendText, stop -> /api/end, end_call, connection_lost, GPT-Live (session.started, captions, delegated tools, session.close), no auth');
