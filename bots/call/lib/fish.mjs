// Thin Fish Audio Voice Agents REST client. The API key never leaves this module/process.
export function fishClient({ key, api = 'https://api.fish.audio' }) {
  const h = { authorization: `Bearer ${key}` };
  const call = async (method, p, body) => {
    const r = await fetch(api + p, { method, headers: body ? { ...h, 'content-type': 'application/json' } : h, body: body ? JSON.stringify(body) : undefined });
    const data = r.status === 204 ? {} : await r.json().catch(() => ({}));
    return { status: r.status, ok: r.ok, data };
  };
  return {
    check: () => call('GET', '/v1/agent/agents'),
    createSession: (agentId, extra = {}) => call('POST', '/v1/agent/sessions', { agent_id: agentId, end_user_id: 'rune-call', ...extra }),
    endSession: (id) => call('POST', `/v1/agent/sessions/${encodeURIComponent(id)}/end`),
    agentConfig: (id) => call('GET', `/v1/agent/agents/${encodeURIComponent(id)}/config`),
    getSession: (id) => call('GET', `/v1/agent/sessions/${encodeURIComponent(id)}`),
    // The account's agents as [{ id, name }], following next_cursor for at most `pages` pages. Names only, no config.
    async listAgents(pages = 5) {
      const agents = [];
      let cursor = null;
      for (let i = 0; i < pages; i++) {
        const r = await call('GET', '/v1/agent/agents' + (cursor ? `?cursor=${encodeURIComponent(cursor)}` : ''));
        if (!r.ok) return { ok: false, status: r.status, agents: [] };
        for (const a of Array.isArray(r.data?.agents) ? r.data.agents : []) {
          if (a && typeof a.agent_id === 'string' && a.agent_id) agents.push({ id: a.agent_id, name: typeof a.name === 'string' && a.name.trim() ? a.name.trim() : a.agent_id });
        }
        if (!r.data?.has_more || typeof r.data.next_cursor !== 'string' || !r.data.next_cursor) break;
        cursor = r.data.next_cursor;
      }
      return { ok: true, status: 200, agents };
    },
    // Outbound Speech-to-Text (no tunnel / no agent webhook): POST /v1/asr with multipart audio.
    async asr(audioBuffer, { mime = 'audio/webm', filename = 'speech.webm', language } = {}) {
      const form = new FormData();
      form.append('audio', new Blob([audioBuffer], { type: mime }), filename);
      if (language === 'es' || language === 'en') form.append('language', language);
      form.append('ignore_timestamps', 'true');
      const headers = { ...h };
      if (process.env.FISH_ASR_MODEL) headers.model = process.env.FISH_ASR_MODEL;
      const r = await fetch(api + '/v1/asr', { method: 'POST', headers, body: form, signal: AbortSignal.timeout(30000) });
      const data = await r.json().catch(() => ({}));
      return { ok: r.ok, status: r.status, text: typeof data?.text === 'string' ? data.text.trim() : '', data };
    },
    // Outbound Text-to-Speech (no tunnel / no agent webhook): POST /v1/tts returning MP3 bytes.
    async tts(text, { voiceId, format = 'mp3', model } = {}) {
      const headers = { ...h, 'content-type': 'application/json' };
      const chosenModel = model || process.env.FISH_TTS_MODEL || 's1';
      if (chosenModel) headers.model = chosenModel;
      const body = { text: String(text || '').slice(0, 2000), format, latency: 'balanced' };
      if (typeof voiceId === 'string' && voiceId) body.reference_id = voiceId;
      const r = await fetch(api + '/v1/tts', { method: 'POST', headers, body: JSON.stringify(body), signal: AbortSignal.timeout(30000) });
      if (!r.ok) {
        const err = await r.text().catch(() => '');
        return { ok: false, status: r.status, audio: null, error: err.slice(0, 200) };
      }
      const audio = Buffer.from(await r.arrayBuffer());
      return { ok: true, status: r.status, audio, contentType: r.headers.get('content-type') || 'audio/mpeg' };
    },
  };
}
