// xAI Grok Voice Agent (Realtime API) wiring for Rune calls: voice aliases, the `session.update` object and a thin
// client that mints short-lived client secrets. The API key stays in this module/process and is never echoed back.
import { readFileSync } from 'node:fs';
import { THINK_TOOL, END_TOOL } from './openai.mjs';

const VOICES = JSON.parse(readFileSync(new URL('../voices.json', import.meta.url), 'utf8'));

/** Fish voice id -> xAI built-in voice name (the five voices the Realtime API ships). */
export const GROK_VOICES = {
  // English (4 women, 4 men)
  '933563129e564b19a115bedd57b7406a': 'Ara', // Sarah
  'e3cd384158934cc9a01029cd7d278634': 'Eve', // Laura
  'b347db033a6549378b48d00acb0d06cd': 'Ara', // Selene
  'f48d143a59a946ab87c0130fd081f349': 'Eve', // Polo
  '8f0d80aa445544ff82d1237bbba7e270': 'Rex', // Adam
  '0b74ead073f2474a904f69033535b98e': 'Sal', // Calm
  '536d3a5e000945adb7038665781a4aca': 'Leo', // Ethan
  'bf322df2096a46f18c579d0baa36f41d': 'Rex', // Adrian
  // Spanish (4 women, 4 men)
  '692eb1e1023242219dc8caae8c56fb12': 'Ara', // Verity
  'c11e80c135c3432a95d54519f43a2519': 'Eve', // Vale
  '70fb19852a484f3eb1d040423e2a8be7': 'Ara', // Nagi
  'bfed5c0810a347dbb62e8ccce7f59c48': 'Eve', // Sofía
  'a07c76649e39469e900195450f39eaf9': 'Leo', // Félix
  '5e503fc64ded446a9f8636b6009db547': 'Sal', // Verity (man)
  'a1fe2e1b6f324e27929d5088f2d09be3': 'Rex', // Valentino
  'def180b161a3498db94025d5124fcb2a': 'Leo', // Néstor
};

/**
 * The catalog as xAI voices: same entries, `name` replaced by the xAI voice name, `desc` kept.
 * @param {Array<object>} [list] voices.json-shaped entries
 * @returns {Array<object>}
 */
export function grokVoices(list = VOICES) {
  return list.map((v) => ({ ...v, name: GROK_VOICES[v.id] || v.name }));
}

/**
 * `session` object for the xAI Realtime `session.update` event.
 * @param {{persona:{system_prompt:string}, lang:'es'|'en', voice:string, model?:string}} o
 * @returns {object}
 */
export function buildGrokSession({ persona = {}, lang = 'es', voice, model } = {}) {
  const grokVoice = GROK_VOICES[voice];
  if (!grokVoice) throw new Error(`Unknown voice id: ${String(voice)}`);
  return {
    model: model || 'grok-voice-latest',
    modalities: ['text', 'audio'],
    instructions: persona.system_prompt,
    voice: grokVoice.toLowerCase(),
    turn_detection: { type: 'server_vad' },
    input_audio_format: 'pcm16',
    output_audio_format: 'pcm16',
    tools: [THINK_TOOL, END_TOOL],
    tool_choice: 'auto',
  };
}

const ERROR_LIMIT = 300;

/**
 * Minimal xAI client: an ephemeral client secret for the browser and a key check for Settings.
 * @param {{key:string, api?:string, fetch?:Function}} o
 * @returns {{createClientSecret:()=>Promise<object>, check:()=>Promise<object>}}
 */
export function grokClient({ key, api = 'https://api.x.ai', fetch = globalThis.fetch } = {}) {
  // Belt and braces: an upstream body must never be able to echo the key back out.
  const redact = (text) => {
    const s = String(text ?? '');
    return (key ? s.split(key).join('[redacted]') : s).slice(0, ERROR_LIMIT);
  };

  return {
    async createClientSecret() {
      let r;
      try {
        r = await fetch(api + '/v1/realtime/client_secrets', {
          method: 'POST',
          headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json' },
          body: JSON.stringify({ expires_after: { seconds: 300 } }),
        });
      } catch (e) {
        return { ok: false, status: 0, secret: '', error: redact(e?.message || e) };
      }
      const text = await r.text().catch(() => '');
      if (!r.ok) return { ok: false, status: r.status, secret: '', error: redact(text) };
      let data = {};
      try { data = JSON.parse(text); } catch { data = {}; }
      const secret = typeof data?.value === 'string' ? data.value : (typeof data?.client_secret?.value === 'string' ? data.client_secret.value : '');
      return { ok: true, status: r.status, secret, error: null };
    },

    async check() {
      let r;
      try {
        r = await fetch(api + '/v1/models', { headers: { authorization: `Bearer ${key}` }, signal: AbortSignal.timeout(8000) });
      } catch (e) {
        return { ok: false, status: 0, error: redact(e?.message || e) };
      }
      const text = r.ok ? '' : await r.text().catch(() => '');
      return { ok: r.ok, status: r.status, error: r.ok ? null : redact(text) };
    },
  };
}
