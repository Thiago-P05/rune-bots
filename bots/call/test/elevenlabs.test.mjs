import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  ELEVEN_VOICES,
  elevenVoices,
  buildOverrides,
  agentBody,
  elevenClient,
} from '../lib/elevenlabs.mjs';

const VOICES = JSON.parse(readFileSync(new URL('../voices.json', import.meta.url), 'utf8'));
const KEY = 'test-key-000'; // gitleaks:allow

/** Fake fetch: records requests and answers with the given response-like object. */
function fakeFetch({ status = 200, body = '{}' } = {}) {
  const seen = [];
  const fn = async (url, init) => {
    seen.push({ url, init });
    return {
      ok: status >= 200 && status < 300,
      status,
      text: async () => body,
    };
  };
  return { fn, seen };
}

// 1. Voice map covers every catalog id with a premade ElevenLabs voice id.
assert.equal(Object.keys(ELEVEN_VOICES).length, VOICES.length);
for (const v of VOICES) {
  assert.equal(typeof ELEVEN_VOICES[v.id], 'string', `missing mapping for ${v.name}`);
  assert.match(ELEVEN_VOICES[v.id], /^[A-Za-z0-9]{20}$/);
}
assert.equal(ELEVEN_VOICES['933563129e564b19a115bedd57b7406a'], 'EXAVITQu4vr4xnSDxMaL'); // Sarah
assert.equal(ELEVEN_VOICES['e3cd384158934cc9a01029cd7d278634'], 'FGY2WhTYpPnrIDTdsKH5'); // Laura
assert.equal(ELEVEN_VOICES['8f0d80aa445544ff82d1237bbba7e270'], 'pNInz6obpgDQGcFmaJgB'); // Adam
assert.equal(ELEVEN_VOICES['0b74ead073f2474a904f69033535b98e'], 'onwK4e9ZLuTAKqWW03F9'); // Calm
assert.equal(ELEVEN_VOICES['692eb1e1023242219dc8caae8c56fb12'], 'cgSgspJ2msm6clMCkdW9'); // Verity
assert.equal(ELEVEN_VOICES['c11e80c135c3432a95d54519f43a2519'], 'hpp4J3VqNfWAUOO0d1Us'); // Vale
assert.equal(ELEVEN_VOICES['a07c76649e39469e900195450f39eaf9'], 'CwhRBWXzGAHq8TQ4Fs17'); // Félix
assert.equal(ELEVEN_VOICES['5e503fc64ded446a9f8636b6009db547'], 'nPczCjzI2devNBz1zQrb'); // Verity (man)

// 2. elevenVoices returns the entries unchanged and drops ids with no mapping.
const catalog = elevenVoices(VOICES);
assert.equal(catalog.length, VOICES.length);
assert.deepEqual(catalog.map((v) => v.id), VOICES.map((v) => v.id));
assert.equal(new Set(Object.values(ELEVEN_VOICES)).size, VOICES.length, 'every catalog voice maps to a DISTINCT ElevenLabs voice');
const mixed = elevenVoices([...VOICES, { id: 'unknown-id', lang: 'en', name: 'Ghost', gender: 'f', desc: '' }]);
assert.equal(mixed.length, VOICES.length);
assert.deepEqual(mixed.map((v) => v.id), VOICES.map((v) => v.id));
assert.deepEqual(elevenVoices([]), []);

// 3. buildOverrides: exact startSession overrides shape.
const persona = { system_prompt: 'Eres Bonni-E. Sé breve.', first_message: '¡Hola! Soy Bonni-E.' };
const overrides = buildOverrides({ persona, lang: 'es', voice: 'c11e80c135c3432a95d54519f43a2519' });
assert.deepEqual(overrides, {
  agent: {
    prompt: { prompt: persona.system_prompt },
    language: 'es',
  },
  tts: { voiceId: 'hpp4J3VqNfWAUOO0d1Us' },
});
const en = buildOverrides({ persona, lang: 'en', voice: '933563129e564b19a115bedd57b7406a' });
assert.equal(en.agent.language, 'en');
assert.equal(en.tts.voiceId, 'EXAVITQu4vr4xnSDxMaL');

// 4. Unknown voice throws and names no key.
let threw = null;
try {
  buildOverrides({ persona, lang: 'en', voice: 'nope' });
} catch (e) {
  threw = e;
}
assert.ok(threw instanceof Error);
assert.match(threw.message, /nope/);
assert.ok(!threw.message.includes(KEY));

// 5. agentBody: name, llm override, agent prompt block, end_call, think webhook tool.
const body = agentBody({ toolUrl: 'https://tunnel.test/fish/tools/think_with_opencode', toolToken: 'bt-SECRET' });
assert.equal(body.name, 'Rune call agent');
assert.equal(agentBody({ toolUrl: 'u', toolToken: 't', name: 'Other', llm: 'gpt-4o' }).conversation_config.agent.prompt.llm, 'gpt-4o');
const cfg = body.conversation_config;
assert.equal(cfg.agent.first_message, '{{rune_first}}');
assert.equal(cfg.agent.language, 'es');
assert.equal(cfg.agent.prompt.prompt, 'You are a voice assistant.');
assert.equal(cfg.agent.prompt.llm, 'gpt-4o-mini');
assert.equal(cfg.agent.prompt.built_in_tools.language_detection, undefined);
assert.deepEqual(cfg.agent.prompt.built_in_tools.end_call, {
  type: 'system',
  name: 'end_call',
  params: { system_tool_type: 'end_call' },
  description: 'End the call when the user says goodbye or has nothing left to do.',
});
assert.deepEqual(cfg.agent.dynamic_variables, { dynamic_variable_placeholders: { rune_sid: 'none', rune_first: 'Hola' } });
assert.deepEqual(cfg.tts, { model_id: 'eleven_v4_turbo', voice_id: 'EXAVITQu4vr4xnSDxMaL' });

// 6. agentBody: conversation settings.
assert.equal(cfg.conversation.max_duration_seconds, 1800);
assert.deepEqual(cfg.conversation.client_events, [
  'audio',
  'user_transcript',
  'agent_response',
  'agent_response_correction',
  'interruption',
  'agent_tool_response',
]);

// 7. agentBody: the THINK webhook tool.
const tools = cfg.agent.prompt.tools;
assert.equal(tools.length, 1);
const tool = tools[0];
assert.equal(tool.type, 'webhook');
assert.equal(tool.name, 'think_with_opencode');
assert.match(tool.description, /ALWAYS/i);
assert.match(tool.description, /short/i);
assert.match(tool.description, /summary/i);
assert.match(tool.description, /same language/i);
assert.match(tool.api_schema.request_body_schema.properties.question.description, /language/i);
assert.equal(tool.api_schema.url, 'https://tunnel.test/fish/tools/think_with_opencode');
assert.equal(tool.api_schema.method, 'POST');
assert.equal(tool.api_schema.request_headers.Authorization, 'Bearer bt-SECRET');
assert.equal(tool.api_schema.request_body_schema.type, 'object');
assert.deepEqual(Object.keys(tool.api_schema.request_body_schema.properties), [
  'question',
  'context',
  'fish_session_id',
]);
assert.equal(tool.api_schema.request_body_schema.properties.fish_session_id.dynamic_variable, 'rune_sid');
assert.deepEqual(tool.api_schema.request_body_schema.required, ['question']);
assert.equal(tool.execution_mode, 'immediate');
assert.equal(tool.pre_tool_speech, 'force');
assert.equal(tool.interruption_mode, 'disable_during_tool');
assert.equal(tool.response_timeout_secs, 300);
assert.equal(tool.tool_error_handling_mode, 'summarized');

// 8. agentBody: platform settings keep auth and allow exactly the per-call overrides we send.
assert.deepEqual(body.platform_settings, {
  auth: { enable_auth: true },
  overrides: {
    conversation_config_override: {
      agent: { prompt: { prompt: true }, language: true },
      tts: { voice_id: true, model_id: true },
    },
  },
});

// 9. conversationToken: URL, method, key header and response parsing.
{
  const { fn, seen } = fakeFetch({
    status: 200,
    body: JSON.stringify({ token: 'jwt-abc', conversation_id: 'conv_123' }),
  });
  const res = await elevenClient({ key: KEY, fetch: fn }).conversationToken('agent 1/2');
  assert.equal(seen.length, 1);
  assert.equal(
    seen[0].url,
    'https://api.elevenlabs.io/v1/convai/conversation/token?agent_id=agent%201%2F2',
  );
  assert.equal(seen[0].init.method, 'GET');
  assert.equal(seen[0].init.headers['xi-api-key'], KEY);
  assert.deepEqual(res, { ok: true, status: 200, token: 'jwt-abc', conversationId: 'conv_123', error: null });
  assert.ok(!JSON.stringify(res).includes(KEY));
}

// 10. conversationToken: custom base and missing conversation_id.
{
  const { fn, seen } = fakeFetch({ status: 200, body: JSON.stringify({ token: 'jwt' }) });
  const res = await elevenClient({ key: KEY, fetch: fn, base: 'https://proxy.test' }).conversationToken('a');
  assert.equal(seen[0].url, 'https://proxy.test/v1/convai/conversation/token?agent_id=a');
  assert.equal(res.token, 'jwt');
  assert.equal(res.conversationId, null);
}

// 11. conversationToken: error path truncates, redacts and returns no token.
{
  const body = `bad key ${KEY} ` + 'x'.repeat(1000);
  const { fn } = fakeFetch({ status: 401, body });
  const res = await elevenClient({ key: KEY, fetch: fn }).conversationToken('a');
  assert.equal(res.ok, false);
  assert.equal(res.status, 401);
  assert.equal(res.token, null);
  assert.equal(res.conversationId, null);
  assert.ok(res.error.length > 0 && res.error.length <= 300);
  assert.ok(!res.error.includes(KEY));
  assert.ok(!JSON.stringify(res).includes(KEY));
}

// 12. createAgent: URL, PATCH-less POST, JSON body, agent_id parsing.
{
  const { fn, seen } = fakeFetch({ status: 201, body: JSON.stringify({ agent_id: 'agent_abc' }) });
  const res = await elevenClient({ key: KEY, fetch: fn }).createAgent(body);
  assert.equal(seen[0].url, 'https://api.elevenlabs.io/v1/convai/agents/create');
  assert.equal(seen[0].init.method, 'POST');
  assert.equal(seen[0].init.headers['xi-api-key'], KEY);
  assert.equal(seen[0].init.headers['content-type'], 'application/json');
  assert.deepEqual(JSON.parse(seen[0].init.body), body);
  assert.deepEqual(res, { ok: true, status: 201, agentId: 'agent_abc', error: null });
}

// 13. createAgent: error path is redacted and carries no agent id.
{
  const { fn } = fakeFetch({ status: 422, body: `invalid ${KEY}` });
  const res = await elevenClient({ key: KEY, fetch: fn }).createAgent(body);
  assert.equal(res.ok, false);
  assert.equal(res.status, 422);
  assert.equal(res.agentId, null);
  assert.ok(!res.error.includes(KEY));
  assert.ok(res.error.includes('[redacted]'));
}

// 14. updateAgent: PATCHes the agent route with an encoded id.
{
  const { fn, seen } = fakeFetch({ status: 200, body: JSON.stringify({ agent_id: 'agent_abc' }) });
  const res = await elevenClient({ key: KEY, fetch: fn }).updateAgent('agent abc/1', { name: 'X' });
  assert.equal(seen[0].url, 'https://api.elevenlabs.io/v1/convai/agents/agent%20abc%2F1');
  assert.equal(seen[0].init.method, 'PATCH');
  assert.equal(seen[0].init.headers['xi-api-key'], KEY);
  assert.deepEqual(JSON.parse(seen[0].init.body), { name: 'X' });
  assert.deepEqual(res, { ok: true, status: 200, agentId: 'agent_abc', error: null });
}

// 15. updateAgent: error keeps the requested id, never the key.
{
  const { fn } = fakeFetch({ status: 400, body: `no agent (${KEY})` });
  const res = await elevenClient({ key: KEY, fetch: fn }).updateAgent('agent_abc', {});
  assert.equal(res.ok, false);
  assert.equal(res.agentId, 'agent_abc');
  assert.ok(!res.error.includes(KEY));
}

console.log('OK elevenlabs.test.mjs: 15 blocks passed');
