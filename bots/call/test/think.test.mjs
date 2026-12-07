// node test/think.test.mjs (fake generator)
import http from 'node:http'; import assert from 'node:assert/strict';
import { createThink, createAnswers, splitAnswer, buildDeepPrompt, buildBotPrompt } from '../lib/think.mjs';
const TOKEN = 'z'.repeat(24); const calls = [];
const generate = async (model, prompt) => { calls.push({ model, prompt }); if (prompt.includes('FALLA')) throw new Error('boom'); return '## Plan\n1. Paso uno\n2. Paso dos\n\nRESUMEN: Son dos pasos. Empieza por el primero.'; };
const answers = createAnswers({ maxSessions: 2 });
const t = createThink({ generate, answers, token: TOKEN, models: ['opencode/a', 'opencode/b'], defaultModel: 'opencode/a' });
const srv = http.createServer(t.handler); await new Promise((r) => srv.listen(0, '127.0.0.1', r));
const post = (body, tok = TOKEN, p = '/fish/tools/think_with_opencode') => fetch(`http://127.0.0.1:${srv.address().port}${p}`, { method: 'POST', headers: { authorization: 'Bearer ' + tok }, body: JSON.stringify(body) });
assert.equal((await post({ question: 'x' }, 'bad')).status, 401);
assert.equal((await post({ question: '' })).status, 400);
answers.setModel('s1', 'opencode/b');
const r = await (await post({ question: 'Cómo organizo mi proyecto?', fish_session_id: 's1' })).json();
assert.equal(r.status, 'done'); assert.equal(r.summary, 'Son dos pasos. Empieza por el primero.'); assert.ok(!r.summary.includes('Plan'));
assert.equal(calls[0].model, 'opencode/b', 'uses session model');
const l = answers.list('s1'); assert.equal(l.length, 1); assert.ok(l[0].text.includes('## Plan') && !l[0].text.includes('RESUMEN'));
assert.equal(answers.list('s1', 1).length, 0, 'after cursor');
await post({ question: 'otra', fish_session_id: 's2' }); assert.equal(calls[1].model, 'opencode/a', 'default model');
assert.equal((await (await post({ question: 'FALLA', fish_session_id: 's9' })).json()).status, 'failed');
await post({ question: 'tercera', fish_session_id: 's3' });
assert.equal(answers.list('s1').length, 0, 'bounded sessions evicts oldest');
assert.equal(splitAnswer('Texto largo sin marcador. Segunda frase. Tercera frase.').summary, 'Texto largo sin marcador. Segunda frase.');
assert.ok(buildDeepPrompt('q', 'ctx').includes('RESUMEN:'));

// lang tracking in createAnswers + date/language lock in buildBotPrompt + execute passthrough
const langAnswers = createAnswers();
assert.equal(langAnswers.lang('missing'), null);
langAnswers.setLang('ls1', 'es');
assert.equal(langAnswers.lang('ls1'), 'es');
const pDefault = buildBotPrompt('hello', '');
assert.match(pDefault, /\[Current date: \d{4}-\d{2}-\d{2}\]/);
assert.ok(pDefault.includes('Reply in the language the user speaks.'));
const pEs = buildBotPrompt('hola', 'ctx', false, 'es', '2026-12-06');
assert.ok(pEs.includes('[Current date: 2026-12-06]'));
assert.ok(pEs.includes('Reply strictly in Spanish (both the full screen answer and RESUMEN:).'));
const pEn = buildBotPrompt('hi', '', true, 'en', '2026-12-06');
assert.ok(pEn.includes('[Current date: 2026-12-06]'));
assert.ok(pEn.includes('Reply strictly in English (both the full screen answer and RESUMEN:).'));
assert.ok(pEn.includes('IMPORTANT: in this call you cannot edit or write files directly.'));

let capturedBotPrompt = '';
langAnswers.setBot('ls1', 'bot-1');
const bt = createThink({
  generate,
  run: async (o) => { capturedBotPrompt = o.text; return 'Hecho.\nRESUMEN: Listo.'; },
  botFor: () => ({ agent: 'bot-1', directory: 'D:/Bots/bot-1', name: 'Bot 1' }),
  answers: langAnswers,
  token: TOKEN,
  models: ['opencode/a'],
  defaultModel: 'opencode/a',
});
const br = await bt.execute({ sid: 'ls1', question: 'haz esto', context: '' });
assert.equal(br.code, 200);
assert.ok(capturedBotPrompt.includes('Reply strictly in Spanish (both the full screen answer and RESUMEN:).'));

console.log('OK think'); srv.close();
