// ElevenLabs Agents wiring for Rune calls: voice map, per-session overrides, agent definition and a thin
// management client. The API key stays in this module/process and is never echoed back to a caller.
//
// Agent schema note: the field names below (tool shape, `platform_settings.overrides`, `dynamic_variables`, ...)
// are a best effort assembled from the documented agent/tool references. They are NOT verified against the live
// API, so the first real reply from POST /v1/convai/agents/create may require adjusting `agentBody()`.
import { readFileSync } from 'node:fs';

const VOICES = JSON.parse(readFileSync(new URL('../voices.json', import.meta.url), 'utf8'));

/**
 * Fish voice id -> ElevenLabs premade voice id.
 * UNVERIFIED: these premade ids were picked by gender/language and may need changing after a real call.
 */
export const ELEVEN_VOICES = {
  // English (4 women, 4 men)
  '933563129e564b19a115bedd57b7406a': 'EXAVITQu4vr4xnSDxMaL', // Sarah
  'e3cd384158934cc9a01029cd7d278634': 'FGY2WhTYpPnrIDTdsKH5', // Laura
  'b347db033a6549378b48d00acb0d06cd': 'Xb7hH8MSUJpSbSDYk0k2', // Alice
  'f48d143a59a946ab87c0130fd081f349': 'pFZP5JQG7iQjIQuC4Bku', // Lily
  '8f0d80aa445544ff82d1237bbba7e270': 'pNInz6obpgDQGcFmaJgB', // Adam
  '0b74ead073f2474a904f69033535b98e': 'onwK4e9ZLuTAKqWW03F9', // Daniel
  '536d3a5e000945adb7038665781a4aca': 'IKne3meq5aSn9XLyUdCD', // Charlie
  'bf322df2096a46f18c579d0baa36f41d': 'JBFqnCBsd6RMkjVDRZzb', // George
  // Spanish (4 women, 4 men)
  '692eb1e1023242219dc8caae8c56fb12': 'cgSgspJ2msm6clMCkdW9', // Jessica
  'c11e80c135c3432a95d54519f43a2519': 'hpp4J3VqNfWAUOO0d1Us', // Bella
  '70fb19852a484f3eb1d040423e2a8be7': 'XrExE9yKIg1WjnnlVkGX', // Matilda
  'bfed5c0810a347dbb62e8ccce7f59c48': 'SAz9YHcvj6GT2YYXdXww', // River (ES)
  'a07c76649e39469e900195450f39eaf9': 'CwhRBWXzGAHq8TQ4Fs17', // Roger
  '5e503fc64ded446a9f8636b6009db547': 'nPczCjzI2devNBz1zQrb', // Brian
  'a1fe2e1b6f324e27929d5088f2d09be3': 'cjVigY5qzO86Huf0OWal', // Eric
  'def180b161a3498db94025d5124fcb2a': 'iP95p4xoKVk53GoZ742B', // Chris
};
/** Names shown in the picker (ElevenLabs voice names, so what you hear matches the label). */
const ELEVEN_NAMES = {
  EXAVITQu4vr4xnSDxMaL: 'Sarah',
  FGY2WhTYpPnrIDTdsKH5: 'Laura',
  Xb7hH8MSUJpSbSDYk0k2: 'Alice',
  pFZP5JQG7iQjIQuC4Bku: 'Lily',
  pNInz6obpgDQGcFmaJgB: 'Adam',
  onwK4e9ZLuTAKqWW03F9: 'Daniel',
  IKne3meq5aSn9XLyUdCD: 'Charlie',
  JBFqnCBsd6RMkjVDRZzb: 'George',
  cgSgspJ2msm6clMCkdW9: 'Jessica',
  hpp4J3VqNfWAUOO0d1Us: 'Bella',
  XrExE9yKIg1WjnnlVkGX: 'Matilda',
  SAz9YHcvj6GT2YYXdXww: 'River',
  CwhRBWXzGAHq8TQ4Fs17: 'Roger',
  nPczCjzI2devNBz1zQrb: 'Brian',
  cjVigY5qzO86Huf0OWal: 'Eric',
  iP95p4xoKVk53GoZ742B: 'Chris',
};

/**
 * The catalog entries ElevenLabs can actually speak (name = the ElevenLabs voice name), in their original order.
 * @param {Array<object>} [list] voices.json-shaped entries
 * @returns {Array<object>}
 */
export function elevenVoices(list = VOICES) {
  return list.filter((v) => Object.hasOwn(ELEVEN_VOICES, v.id)).map((v) => ({ ...v, name: ELEVEN_NAMES[ELEVEN_VOICES[v.id]] || v.name }));
}

/**
 * `overrides` object for the browser SDK `Conversation.startSession()` call.
 * @param {{persona:{system_prompt:string, first_message:string}, lang:'es'|'en', voice:string, ttsModel?:string}} o
 * @returns {object}
 */
export function buildOverrides({ persona = {}, lang = 'es', voice, ttsModel } = {}) {
  const voiceId = ELEVEN_VOICES[voice];
  if (!voiceId) throw new Error(`Unknown voice id: ${String(voice)}`);
  return {
    agent: {
      prompt: { prompt: persona.system_prompt },
      language: lang,
    },
    // A chosen TTS model rides along; without one the agent's own model stays in charge.
    tts: typeof ttsModel === 'string' && ttsModel !== '' ? { voiceId, model_id: ttsModel } : { voiceId },
  };
}

/** Reasoning tool: the agent speaks one short line first, thinks via opencode, then speaks only the summary. */
function thinkTool({ toolUrl, toolToken }) {
  return {
    type: 'webhook',
    name: 'think_with_opencode',
    description:
      'Use this when a request needs research, files, tools or multi-step work. ' +
      'ALWAYS write question and context in the exact same language the user is speaking (never translate Spanish requests into English). ' +
      'BEFORE calling it you MUST ALWAYS say one short, natural sentence out loud telling the user what you are ' +
      'about to check. AFTER the tool returns, speak only the returned summary, briefly: never read out the JSON, ' +
      'the tool name, the whole result or your intermediate steps.',
    api_schema: {
      url: toolUrl,
      method: 'POST',
      request_headers: { Authorization: 'Bearer ' + toolToken },
      request_body_schema: {
        type: 'object',
        properties: {
          question: { type: 'string', description: 'The user request, verbatim, in the user\'s language.' },
          context: { type: 'string', description: 'Short summary of the conversation in the user\'s language, 3000 chars max.' },
          fish_session_id: { type: 'string', dynamic_variable: 'rune_sid' },
        },
        required: ['question'],
      },
    },
    execution_mode: 'immediate',
    pre_tool_speech: 'force',
    interruption_mode: 'disable_during_tool',
    response_timeout_secs: 300,
    tool_error_handling_mode: 'summarized',
  };
}

/**
 * Body for POST /v1/convai/agents/create.
 * Best effort: the exact schema names are not verified, so the first live response may need adjusting.
 * @param {{toolUrl:string, toolToken:string, llm?:string, name?:string}} o
 * @returns {object}
 */
export function agentBody({
  toolUrl,
  toolToken,
  llm = 'gpt-4o-mini',
  name = 'Rune call agent',
} = {}) {
  return {
    name,
    conversation_config: {
      agent: {
        first_message: '{{rune_first}}', // per-call greeting arrives as a dynamic variable (the first_message override is rejected at runtime)
        language: 'es',
        prompt: {
          prompt: 'You are a voice assistant.',
          llm,
          built_in_tools: {
            end_call: {
              type: 'system',
              name: 'end_call',
              params: { system_tool_type: 'end_call' }, // verified against the live API
              description: 'End the call when the user says goodbye or has nothing left to do.',
            },
          },
          tools: [thinkTool({ toolUrl, toolToken })],
        },
        dynamic_variables: {
          dynamic_variable_placeholders: { rune_sid: 'none', rune_first: 'Hola' },
        },
      },
      language_presets: { en: { overrides: { agent: { language: 'en' } } }, es: { overrides: { agent: { language: 'es' } } } },
      tts: {
        model_id: 'eleven_v4_turbo',
        voice_id: ELEVEN_VOICES['933563129e564b19a115bedd57b7406a'],
      },
      conversation: {
        max_duration_seconds: 1800,
        client_events: [
          'audio',
          'user_transcript',
          'agent_response',
          'agent_response_correction',
          'interruption',
          'agent_tool_response',
        ],
      },
    },
    platform_settings: {
      auth: { enable_auth: true },
      overrides: {
        conversation_config_override: {
          agent: {
            prompt: { prompt: true },
            language: true,
          },
          tts: { voice_id: true, model_id: true },
        },
      },
    },
  };
}

const ERROR_LIMIT = 300;

function parseJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

/**
 * Minimal Agents management client (token mint, agent create/update).
 * @param {{key:string, fetch?:Function, base?:string}} o
 * @returns {{conversationToken:(agentId:string)=>Promise<object>, createAgent:(body:object)=>Promise<object>, updateAgent:(agentId:string, body:object)=>Promise<object>, listAgents:(pages?:number)=>Promise<object>}}
 */
export function elevenClient({
  key,
  fetch = globalThis.fetch,
  base = 'https://api.elevenlabs.io',
} = {}) {
  // Belt and braces: an upstream body must never be able to echo the key back out.
  const redact = (text) => {
    const s = String(text ?? '');
    return (key ? s.split(key).join('[redacted]') : s).slice(0, ERROR_LIMIT);
  };

  return {
    async conversationToken(agentId) {
      const r = await fetch(
        base + '/v1/convai/conversation/token?agent_id=' + encodeURIComponent(agentId),
        { method: 'GET', headers: { 'xi-api-key': key } },
      );
      const text = await r.text();
      if (!r.ok) {
        return { ok: false, status: r.status, token: null, conversationId: null, error: redact(text) };
      }
      const data = parseJson(text) || {};
      return {
        ok: true,
        status: r.status,
        token: typeof data.token === 'string' ? data.token : null,
        conversationId: data.conversation_id ?? null,
        error: null,
      };
    },

    async createAgent(body) {
      const r = await fetch(base + '/v1/convai/agents/create', {
        method: 'POST',
        headers: { 'xi-api-key': key, 'content-type': 'application/json' },
        body: JSON.stringify(body),
      });
      const text = await r.text();
      if (!r.ok) return { ok: false, status: r.status, agentId: null, error: redact(text) };
      const data = parseJson(text) || {};
      return { ok: true, status: r.status, agentId: data.agent_id ?? null, error: null };
    },

    async updateAgent(agentId, body) {
      const r = await fetch(base + '/v1/convai/agents/' + encodeURIComponent(agentId), {
        method: 'PATCH',
        headers: { 'xi-api-key': key, 'content-type': 'application/json' },
        body: JSON.stringify(body),
      });
      const text = await r.text();
      if (!r.ok) return { ok: false, status: r.status, agentId, error: redact(text) };
      const data = parseJson(text) || {};
      return { ok: true, status: r.status, agentId: data.agent_id ?? agentId, error: null };
    },

    // The account's agents as [{ id, name }], following next_cursor for at most `pages` pages.
    async listAgents(pages = 5) {
      const agents = [];
      let cursor = null;
      for (let i = 0; i < pages; i++) {
        const r = await fetch(
          base + '/v1/convai/agents?page_size=100' + (cursor ? '&cursor=' + encodeURIComponent(cursor) : ''),
          { method: 'GET', headers: { 'xi-api-key': key } },
        );
        const text = await r.text();
        if (!r.ok) return { ok: false, status: r.status, agents: [], error: redact(text) };
        const data = parseJson(text) || {};
        for (const a of Array.isArray(data.agents) ? data.agents : []) {
          if (a && typeof a.agent_id === 'string' && a.agent_id) agents.push({ id: a.agent_id, name: typeof a.name === 'string' && a.name.trim() ? a.name.trim() : a.agent_id });
        }
        if (!data.has_more || typeof data.next_cursor !== 'string' || !data.next_cursor) break;
        cursor = data.next_cursor;
      }
      return { ok: true, status: 200, agents, error: null };
    },
  };
}
