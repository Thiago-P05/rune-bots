// Direct zero-tunnel voice client: browser mic (VAD) -> Fish ASR (outbound) -> local OpenCode bot -> Fish TTS (outbound).
// Same EventTarget contract as CallClient / OpenAIClient / ElevenLabsClient (events: state, agentState, transcript, answer, approval, track, error).
const POST = { 'x-rune-call': '1', 'content-type': 'application/json' };
const SPEECH_RMS = 0.012;
const SILENCE_RMS = 0.008;
const SPEECH_HOLD_MS = 140;
const SILENCE_END_MS = 900;
const MAX_UTTERANCE_MS = 22000;

function blobToBase64(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onloadend = () => {
      const s = String(reader.result || '');
      const i = s.indexOf(',');
      resolve(i >= 0 ? s.slice(i + 1) : '');
    };
    reader.onerror = () => reject(reader.error || new Error('read failed'));
    reader.readAsDataURL(blob);
  });
}

function pickMime() {
  if (typeof MediaRecorder === 'undefined') return '';
  for (const m of ['audio/webm;codecs=opus', 'audio/webm', 'audio/ogg;codecs=opus', 'audio/mp4']) {
    if (MediaRecorder.isTypeSupported(m)) return m;
  }
  return '';
}

export class DirectOpenCodeClient extends EventTarget {
  #sid = null;
  #stream = null;
  #ctx = null;
  #analyser = null;
  #vadTimer = null;
  #pollTimer = null;
  #recorder = null;
  #chunks = [];
  #audioEl = null;
  #muted = false;
  #busy = false;
  #recording = false;
  #speechStart = 0;
  #silenceStart = 0;
  #recordStart = 0;
  #after = 0;
  #seenApprovals = new Set();
  #abort = null;

  #emit(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  async #api(url, body) {
    const r = await fetch(url, body ? { method: 'POST', headers: POST, body: JSON.stringify(body), signal: this.#abort?.signal } : { signal: this.#abort?.signal });
    const data = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(data?.error || `HTTP ${r.status}`);
    return data;
  }

  async start({ runeBotId, model, voiceId, voiceModel, instructions } = {}) {
    if (this.#sid) return;
    this.#abort = new AbortController();
    this.#emit('state', 'connecting');
    try {
      const started = await this.#api('/api/direct/start', { runeBotId, model, voiceId, voiceModel, instructions });
      this.#sid = started.session_id;
      this.#after = 0;
      this.#seenApprovals.clear();
      this.#muted = false;
      this.#busy = false;

      const stream = await navigator.mediaDevices.getUserMedia({
        audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
      });
      if (!this.#sid) {
        for (const t of stream.getTracks()) t.stop();
        return;
      }
      this.#stream = stream;
      const track = stream.getAudioTracks()[0];
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      this.#ctx = new AudioCtx();
      if (this.#ctx.state === 'suspended') await this.#ctx.resume().catch(() => {});
      const src = this.#ctx.createMediaStreamSource(stream);
      const analyser = this.#ctx.createAnalyser();
      analyser.fftSize = 1024;
      src.connect(analyser);
      this.#analyser = analyser;

      if (track) this.#emit('track', { kind: 'user', track });
      this.#emit('state', 'connected');
      this.#emit('agentState', 'listening');
      this.#startVad();
      this.#startPoll();
    } catch (err) {
      await this.#cleanup();
      throw err;
    }
  }

  #rms() {
    if (!this.#analyser) return 0;
    const buf = new Float32Array(this.#analyser.fftSize);
    this.#analyser.getFloatTimeDomainData(buf);
    let sum = 0;
    for (let i = 0; i < buf.length; i++) sum += buf[i] * buf[i];
    return Math.sqrt(sum / buf.length);
  }

  #startVad() {
    clearInterval(this.#vadTimer);
    this.#vadTimer = setInterval(() => {
      if (!this.#sid || this.#muted || this.#busy) return;
      const level = this.#rms();
      const now = Date.now();
      if (!this.#recording) {
        if (level >= SPEECH_RMS) {
          if (!this.#speechStart) this.#speechStart = now;
          if (now - this.#speechStart >= SPEECH_HOLD_MS) {
            this.#beginCapture();
          }
        } else {
          this.#speechStart = 0;
        }
      } else {
        if (level < SILENCE_RMS) {
          if (!this.#silenceStart) this.#silenceStart = now;
          if (now - this.#silenceStart >= SILENCE_END_MS) {
            this.#finishCapture();
          }
        } else {
          this.#silenceStart = 0;
        }
        if (now - this.#recordStart >= MAX_UTTERANCE_MS) {
          this.#finishCapture();
        }
      }
    }, 80);
  }

  #beginCapture() {
    if (!this.#stream || this.#recording || this.#busy) return;
    const mime = pickMime();
    try {
      const rec = mime ? new MediaRecorder(this.#stream, { mimeType: mime }) : new MediaRecorder(this.#stream);
      this.#chunks = [];
      this.#recording = true;
      this.#recordStart = Date.now();
      this.#silenceStart = 0;
      rec.ondataavailable = (e) => { if (e.data && e.data.size > 0) this.#chunks.push(e.data); };
      rec.onstop = () => {
        const chunks = this.#chunks;
        this.#chunks = [];
        this.#recording = false;
        this.#speechStart = 0;
        this.#silenceStart = 0;
        if (!this.#sid || chunks.length === 0) return;
        const blob = new Blob(chunks, { type: rec.mimeType || mime || 'audio/webm' });
        if (blob.size < 800) return;
        this.#runAudioTurn(blob);
      };
      rec.start(250);
      this.#recorder = rec;
    } catch (err) {
      this.#recording = false;
      this.#emit('error', err);
    }
  }

  #finishCapture() {
    if (!this.#recording || !this.#recorder) return;
    try {
      if (this.#recorder.state !== 'inactive') this.#recorder.stop();
    } catch {
      this.#recording = false;
    }
  }

  async #runAudioTurn(blob) {
    if (!this.#sid || this.#busy) return;
    this.#busy = true;
    this.#emit('agentState', 'thinking');
    try {
      const audioBase64 = await blobToBase64(blob);
      const res = await this.#api('/api/direct/turn', {
        sessionId: this.#sid,
        audioBase64,
        mime: blob.type || 'audio/webm',
      });
      await this.#handleTurnResult(res);
    } catch (err) {
      if (this.#sid && err?.name !== 'AbortError') this.#emit('error', err);
    } finally {
      this.#busy = false;
      if (this.#sid) this.#emit('agentState', 'listening');
    }
  }

  async sendText(text) {
    const clean = String(text || '').trim();
    if (!this.#sid || !clean || this.#busy) return;
    this.#busy = true;
    this.#emit('agentState', 'thinking');
    try {
      const res = await this.#api('/api/direct/turn', { sessionId: this.#sid, text: clean });
      await this.#handleTurnResult(res, true);
    } catch (err) {
      if (this.#sid && err?.name !== 'AbortError') this.#emit('error', err);
    } finally {
      this.#busy = false;
      if (this.#sid) this.#emit('agentState', 'listening');
    }
  }

  async #handleTurnResult(res, skipUserTranscript = false) {
    if (!this.#sid || !res || res.empty) return;
    if (!skipUserTranscript && res.userText) {
      this.#emit('transcript', { who: 'you', text: res.userText });
    }
    if (res.replyText) {
      this.#emit('transcript', { who: 'agent', text: res.replyText });
    }
    if (res.audioBase64) {
      await this.#playBase64(res.audioBase64, res.mime || 'audio/mpeg');
    } else if (res.replyText && typeof window.speechSynthesis !== 'undefined') {
      await this.#speakLocal(res.replyText, res.lang || 'es');
    }
  }

  #speakLocal(text, lang) {
    return new Promise((resolve) => {
      if (!this.#sid) return resolve();
      const speakerBtn = document.getElementById('speaker');
      if (speakerBtn && speakerBtn.getAttribute('aria-pressed') === 'true') return resolve();
      this.#emit('agentState', 'speaking');
      try {
        window.speechSynthesis.cancel();
        const u = new SpeechSynthesisUtterance(text);
        u.lang = lang === 'en' ? 'en-US' : 'es-ES';
        u.onend = () => resolve();
        u.onerror = () => resolve();
        window.speechSynthesis.speak(u);
      } catch {
        resolve();
      }
    });
  }

  #playBase64(b64, mime) {
    return new Promise((resolve) => {
      if (!this.#sid) return resolve();
      this.#emit('agentState', 'speaking');
      const bin = atob(b64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const url = URL.createObjectURL(new Blob([bytes], { type: mime }));
      const audio = document.createElement('audio');
      audio.dataset.agent = '1';
      audio.src = url;
      const speakerBtn = document.getElementById('speaker');
      if (speakerBtn && speakerBtn.getAttribute('aria-pressed') === 'true') audio.muted = true;
      document.body.appendChild(audio);
      this.#audioEl = audio;
      const done = () => {
        if (this.#audioEl === audio) this.#audioEl = null;
        try { audio.remove(); } catch {}
        URL.revokeObjectURL(url);
        resolve();
      };
      audio.onended = done;
      audio.onerror = done;
      audio.play().catch(done);
    });
  }

  #startPoll() {
    clearInterval(this.#pollTimer);
    this.#pollTimer = setInterval(async () => {
      if (!this.#sid) return;
      try {
        const list = await fetch(`/api/answers/${this.#sid}?after=${this.#after}`).then((r) => (r.ok ? r.json() : []));
        for (const item of Array.isArray(list) ? list : []) {
          if (item.id > this.#after) this.#after = item.id;
          this.#emit('answer', item);
        }
        const apps = await fetch(`/api/approvals/${this.#sid}`).then((r) => (r.ok ? r.json() : []));
        for (const a of Array.isArray(apps) ? apps : []) {
          if (!this.#seenApprovals.has(a.id)) {
            this.#seenApprovals.add(a.id);
            this.#emit('approval', a);
          }
        }
      } catch { /* ignore transient poll errors */ }
    }, 1000);
  }

  async setMuted(muted) {
    this.#muted = !!muted;
    if (this.#muted && this.#recording) this.#finishCapture();
    for (const t of this.#stream?.getAudioTracks() || []) t.enabled = !this.#muted;
  }

  async decide(id, decision) {
    if (!this.#sid) return;
    await this.#api(`/api/approvals/${this.#sid}/${id}`, { decision });
  }

  async stop() {
    const sid = this.#sid;
    await this.#cleanup();
    if (sid) {
      fetch(`/api/end/${sid}`, { method: 'POST', headers: POST, body: '{}' }).catch(() => {});
    }
  }

  async #cleanup() {
    const had = !!this.#sid || !!this.#stream;
    this.#sid = null;
    clearInterval(this.#vadTimer); this.#vadTimer = null;
    clearInterval(this.#pollTimer); this.#pollTimer = null;
    try { this.#abort?.abort(); } catch {}
    this.#abort = null;
    if (this.#recorder && this.#recorder.state !== 'inactive') {
      try { this.#recorder.stop(); } catch {}
    }
    this.#recorder = null;
    this.#recording = false;
    this.#busy = false;
    if (this.#audioEl) {
      try { this.#audioEl.pause(); this.#audioEl.remove(); } catch {}
      this.#audioEl = null;
    }
    if (this.#stream) {
      for (const t of this.#stream.getTracks()) t.stop();
      this.#stream = null;
    }
    if (this.#ctx) {
      try { await this.#ctx.close(); } catch {}
      this.#ctx = null;
      this.#analyser = null;
    }
    if (had) {
      this.#emit('agentState', 'idle');
      this.#emit('state', 'idle');
    }
  }
}
