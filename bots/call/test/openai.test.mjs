import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { OPENAI_VOICES, OPENAI_EXTRA_VOICES, THINK_TOOL, END_TOOL, LIVE_THINK_TOOL, LIVE_END_TOOL, LIVE_BACKEND_MODEL, openaiVoices, buildSession, buildLiveSession, openaiClient } from '../lib/openai.mjs';

const VOICES = JSON.parse(readFileSync(new URL('../voices.json', import.meta.url), 'utf8'));
const KEY = 'test-key-000'; // gitleaks:allow

/** Fake fetch: records requests and answers with the given response-like object. */
function fakeFetch({ status = 201, body = 'v=0\r\n', location = null } = {}) {
  const seen = [];
  const fn = async (url, init) => {
    seen.push({ url, init });
    const headers = new Map(location ? [['location', location]] : []);
    return {
      ok: status >= 200 && status < 300,
      status,
      headers: { get: (h) => headers.get(String(h).toLowerCase()) ?? null },
      text: async () => body,
    };
  };
  return { fn, seen };
}

// 1. Voice map covers every catalog id and uses the OpenAI built-in names.
assert.equal(Object.keys(OPENAI_VOICES).length, VOICES.length);
for (const v of VOICES) assert.equal(typeof OPENAI_VOICES[v.id], 'string', `missing mapping for ${v.name}`);
assert.equal(OPENAI_VOICES['933563129e564b19a115bedd57b7406a'], 'marin'); // Sarah
assert.equal(OPENAI_VOICES['e3cd384158934cc9a01029cd7d278634'], 'coral'); // Laura
assert.equal(OPENAI_VOICES['8f0d80aa445544ff82d1237bbba7e270'], 'cedar'); // Adam
assert.equal(OPENAI_VOICES['0b74ead073f2474a904f69033535b98e'], 'echo'); // Calm
assert.equal(OPENAI_VOICES['692eb1e1023242219dc8caae8c56fb12'], 'marin'); // Verity
assert.equal(OPENAI_VOICES['c11e80c135c3432a95d54519f43a2519'], 'shimmer'); // Vale
assert.equal(OPENAI_VOICES['a07c76649e39469e900195450f39eaf9'], 'echo'); // Félix
assert.equal(OPENAI_VOICES['5e503fc64ded446a9f8636b6009db547'], 'ash'); // Verity (man)

// 2. openaiVoices swaps the name, keeps the description and the rest, and appends the GPT-Live voices.
const catalog = openaiVoices(VOICES);
assert.equal(catalog.length, VOICES.length + OPENAI_EXTRA_VOICES.length);
assert.deepEqual(
  catalog.map((v) => v.name),
  ['marin', 'coral', 'shimmer', 'sage', 'cedar', 'echo', 'ash', 'verse', 'marin', 'shimmer', 'coral', 'ballad', 'echo', 'ash', 'cedar', 'alloy', 'Luciérnaga'],
);
assert.deepEqual(catalog.slice(0, VOICES.length).map((v) => v.desc), VOICES.map((v) => v.desc));
assert.equal(catalog[0].lang, 'en');
assert.deepEqual(catalog.at(-1), { id: 'openai-luciernaga', name: 'Luciérnaga', lang: 'es', gender: 'f', desc: 'Mexican Spanish (gpt-live)' });
assert.equal(openaiVoices().length, VOICES.length + 1);

// 3. Tool schemas.
assert.equal(THINK_TOOL.type, 'function');
assert.equal(THINK_TOOL.name, 'think_with_opencode');
assert.equal(THINK_TOOL.parameters.required[0], 'question');
assert.equal(THINK_TOOL.parameters.additionalProperties, false);
assert.deepEqual(Object.keys(THINK_TOOL.parameters.properties), ['question', 'context']);
assert.match(THINK_TOOL.description, /ALWAYS/i);
assert.match(THINK_TOOL.description, /12 words/i);
assert.match(THINK_TOOL.description, /summary/i);
assert.equal(END_TOOL.type, 'function');
assert.equal(END_TOOL.name, 'end_call');
assert.equal(END_TOOL.parameters.additionalProperties, false);

// 4. Session shape.
const persona = { system_prompt: 'Eres Bonni-E. Sé breve.' };
const session = buildSession({ persona, lang: 'en', voice: 'e3cd384158934cc9a01029cd7d278634' });
assert.equal(session.type, 'realtime');
assert.equal(session.model, 'gpt-realtime-2.1');
assert.equal(session.instructions, persona.system_prompt);
assert.deepEqual(session.output_modalities, ['audio']);
assert.equal(session.audio.input.turn_detection.type, 'semantic_vad');
assert.equal(session.audio.input.turn_detection.eagerness, 'low');
assert.equal(session.audio.input.turn_detection.create_response, true);
assert.equal(session.audio.input.turn_detection.interrupt_response, true);
assert.deepEqual(session.audio.input.transcription, { model: 'gpt-4o-mini-transcribe', language: 'en' });
assert.deepEqual(session.audio.input.noise_reduction, { type: 'near_field' });
assert.deepEqual(session.audio.output, { voice: 'coral' });
assert.ok(!('format' in session.audio) && !('format' in session.audio.output));
assert.equal(session.tools.length, 2);
assert.equal(session.tools[0].name, 'think_with_opencode');
assert.equal(session.tools[1].name, 'end_call');
assert.equal(session.tool_choice, 'auto');
assert.equal(session.max_output_tokens, 4096);
assert.equal(buildSession({ persona, lang: 'es', voice: '5e503fc64ded446a9f8636b6009db547', model: 'x' }).model, 'x');

// 4b. GPT-Live session shape: live model, Luciérnaga voice, tools under delegation.responses.tools.
// The live API rejects `session.tools` (400 unknown_parameter): only documented MediaSessionConfig keys are allowed.
const live = buildLiveSession({ persona: { ...persona, first_message: 'Hola, soy Bonni-E.' }, lang: 'es', voice: 'openai-luciernaga' });
assert.deepEqual(Object.keys(live).sort(), ['audio', 'delegation', 'input', 'instructions', 'model']);
assert.ok(!('tools' in live) && !('tool_choice' in live) && !('type' in live), 'no Realtime-only fields in a live session');
assert.ok(!('format' in live.audio) && !('input' in live.audio), 'WebRTC negotiates the format; no turn detection/transcription');
assert.equal(live.model, 'gpt-live-1.1');
assert.ok(live.instructions.startsWith(persona.system_prompt), 'persona first');
assert.match(live.instructions, /Delegation policy/);
assert.match(live.instructions, /12 words/);
assert.match(live.instructions, /hang up/i);
assert.deepEqual(live.audio, { output: { voice: 'luciernaga' } });
assert.equal(live.delegation.type, 'responses');
const rsp = live.delegation.responses;
assert.equal(rsp.model, LIVE_BACKEND_MODEL);
assert.equal(LIVE_BACKEND_MODEL, 'gpt-6-luna');
assert.deepEqual(rsp.tools.map((t) => t.name), ['think_with_opencode', 'end_call']);
assert.deepEqual(rsp.tools, [LIVE_THINK_TOOL, LIVE_END_TOOL]);
for (const t of rsp.tools) {
  assert.deepEqual(Object.keys(t).sort(), ['description', 'name', 'parameters', 'type'], 'Responses FunctionTool fields only');
  assert.equal(t.type, 'function');
}
assert.deepEqual(LIVE_THINK_TOOL.parameters, THINK_TOOL.parameters, 'same arguments as the Realtime tool');
assert.deepEqual(LIVE_END_TOOL.parameters, END_TOOL.parameters);
assert.equal(rsp.tool_choice, 'auto');
assert.equal(rsp.parallel_tool_calls, false);
assert.deepEqual(rsp.reasoning, { effort: 'low' });
assert.match(rsp.instructions, /think_with_opencode/);
assert.match(rsp.instructions, /end_call/);
assert.match(rsp.instructions, /Spanish/);
assert.deepEqual(live.input, [{
  type: 'message',
  role: 'developer',
  content: [{ type: 'input_text', text: 'Greet the caller now. Say exactly this sentence and nothing else: "Hola, soy Bonni-E." Then pause and listen.' }],
}], 'greeting as a startup developer message');
assert.ok(!('input' in buildLiveSession({ persona, voice: 'openai-luciernaga' })), 'no greeting message without a first_message');
assert.match(buildLiveSession({ persona, lang: 'en', voice: 'openai-luciernaga' }).delegation.responses.instructions, /English/);
const custom = buildLiveSession({ persona, voice: 'openai-luciernaga', backendModel: ' gpt-5.6-terra ' }).delegation.responses;
assert.equal(custom.model, 'gpt-5.6-terra', 'backend model override (OPENAI_LIVE_BACKEND_MODEL)');
assert.ok(!('reasoning' in custom), 'reasoning only for the known default backend');
assert.equal(buildLiveSession({ persona, voice: 'openai-luciernaga', backendModel: '  ' }).delegation.responses.model, LIVE_BACKEND_MODEL);
assert.equal(buildLiveSession({ persona, voice: 'openai-luciernaga', model: 'gpt-live-1' }).model, 'gpt-live-1');
assert.equal(buildLiveSession({ persona, voice: 'e3cd384158934cc9a01029cd7d278634' }).audio.output.voice, 'coral');
assert.equal(buildLiveSession({ persona, voice: 'e3cd384158934cc9a01029cd7d278634', model: 'gpt-realtime-2.1' }).model, 'gpt-live-1.1');
assert.equal(buildLiveSession().model, 'gpt-live-1.1');
assert.equal(buildLiveSession().audio.output.voice, 'marin');

let threw = null;
try {
  buildSession({ persona, lang: 'en', voice: 'nope' });
} catch (e) {
  threw = e;
}
assert.ok(threw instanceof Error);
assert.match(threw.message, /nope/);
assert.ok(!threw.message.includes(KEY));

// 6. createCall: URL, auth header, multipart fields, callId from a bare Location.
{
  const { fn, seen } = fakeFetch({ status: 201, body: 'v=0 answer', location: 'rtc_abc' });
  const client = openaiClient({ key: KEY, fetch: fn });
  const res = await client.createCall('v=0 offer', session);
  assert.equal(seen.length, 1);
  assert.equal(seen[0].url, 'https://api.openai.com/v1/realtime/calls');
  assert.equal(seen[0].init.method, 'POST');
  assert.equal(seen[0].init.headers.authorization, `Bearer ${KEY}`);
  assert.ok(seen[0].init.body instanceof FormData);
  assert.equal(seen[0].init.body.get('sdp'), 'v=0 offer');
  assert.deepEqual(JSON.parse(seen[0].init.body.get('session')), session);
  assert.deepEqual(res, { ok: true, status: 201, sdp: 'v=0 answer', callId: 'rtc_abc', error: null });
}

// 7. callId from a full path, and a custom base.
{
  const { fn, seen } = fakeFetch({ status: 200, body: 'v=0', location: '/v1/realtime/calls/rtc_abc' });
  const res = await openaiClient({ key: KEY, fetch: fn, base: 'https://proxy.test' }).createCall('sdp', session);
  assert.equal(seen[0].url, 'https://proxy.test/v1/realtime/calls');
  assert.equal(res.callId, 'rtc_abc');
}

// 8. Error path: no sdp, truncated body, key never echoed even if upstream repeats it.
{
  const body = `invalid api key ${KEY} ` + 'x'.repeat(1000);
  const { fn } = fakeFetch({ status: 401, body, location: 'ignored' });
  const res = await openaiClient({ key: KEY, fetch: fn }).createCall('sdp', session);
  assert.equal(res.ok, false);
  assert.equal(res.status, 401);
  assert.equal(res.sdp, '');
  assert.equal(res.callId, null);
  assert.ok(res.error.length > 0 && res.error.length <= 300);
  assert.ok(!res.error.includes(KEY));
  assert.ok(!JSON.stringify(res).includes(KEY));
}

// 9. hangup URL encodes the id and hits the hangup route.
{
  const { fn, seen } = fakeFetch({ status: 204, body: '' });
  const res = await openaiClient({ key: KEY, fetch: fn }).hangup('rtc abc/1');
  assert.equal(seen[0].url, 'https://api.openai.com/v1/realtime/calls/rtc%20abc%2F1/hangup');
  assert.equal(seen[0].init.method, 'POST');
  assert.equal(seen[0].init.headers.authorization, `Bearer ${KEY}`);
  assert.deepEqual(res, { ok: true, status: 204 });
}

// 10. createLiveCall: JSON body to /v1/live/sessions, sdp/session read back.
{
  // Documented 201 body: { session: { id }, transport: { type: 'webrtc', sdp } }.
  const body = JSON.stringify({ session: { id: 'live_abc' }, transport: { type: 'webrtc', sdp: 'v=0 answer' } });
  const { fn, seen } = fakeFetch({ status: 201, body });
  const client = openaiClient({ key: KEY, fetch: fn });
  const res = await client.createLiveCall('v=0 offer', live);
  assert.equal(seen.length, 1);
  assert.equal(seen[0].url, 'https://api.openai.com/v1/live/sessions');
  assert.equal(seen[0].init.method, 'POST');
  assert.equal(seen[0].init.headers.authorization, `Bearer ${KEY}`);
  assert.equal(seen[0].init.headers['content-type'], 'application/json');
  const sent = JSON.parse(seen[0].init.body);
  assert.deepEqual(sent, { session: live, transport: { type: 'webrtc', sdp: 'v=0 offer' } });
  assert.deepEqual(Object.keys(sent).sort(), ['session', 'transport']);
  assert.ok(!('tools' in sent.session), 'never session.tools (the 400 this fixes)');
  assert.deepEqual(sent.session.delegation.responses.tools.map((t) => t.name), ['think_with_opencode', 'end_call']);
  assert.deepEqual(res, { ok: true, status: 201, sdp: 'v=0 answer', callId: 'live_abc', error: null });
}

// 11. createLiveCall error path: no sdp, truncated, key never echoed.
{
  const { fn } = fakeFetch({ status: 401, body: `invalid api key ${KEY} ` + 'x'.repeat(1000) });
  const res = await openaiClient({ key: KEY, fetch: fn }).createLiveCall('sdp', live);
  assert.equal(res.ok, false);
  assert.equal(res.status, 401);
  assert.equal(res.sdp, '');
  assert.equal(res.callId, null);
  assert.ok(res.error.length > 0 && res.error.length <= 300);
  assert.ok(!JSON.stringify(res).includes(KEY));
}

console.log('OK openai.test.mjs: 11 blocks passed');
