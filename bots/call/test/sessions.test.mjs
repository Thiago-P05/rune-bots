// node call/test/sessions.test.mjs (fake run/botFor/openSession: one OpenCode session per call, single-flight, summary at hangup)
import assert from 'node:assert/strict';
import { createThink, createAnswers, callLines, buildSummaryPrompt, SUMMARY_MARK } from '../lib/think.mjs';

const TOKEN = 'tok-sessions-test';
const MODELS = ['opencode-go/hy4-flash'];
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));
const answersFor = () => { const a = createAnswers({ maxSessions: 50 }); return a; };

function make({ thinkAnswer = 'Body.\nRESUMEN: plain', thinkDelay = 0, thinkFail = false, summaryAnswer = 'Se pidió organizar el proyecto.\nQuedó pendiente el deploy.\nNada bloqueado.', summaryFail = false } = {}) {
  const answers = answersFor();
  const runs = [];
  const created = []; // openSession calls: the call's real session, created once and then reused
  const openSession = async (o) => { created.push(o); return `sess-${created.length}`; };
  const isSummary = (o) => String(o?.text || '').includes(SUMMARY_MARK);
  const run = async (o) => {
    runs.push(o);
    if (isSummary(o)) throwIf(summaryFail);
    else { if (thinkDelay) await sleep(thinkDelay); throwIf(thinkFail); }
    return isSummary(o) ? summaryAnswer : thinkAnswer;
  };
  const botFor = (id) => (typeof id === 'string' && id.startsWith('bot-') ? { agent: id, directory: `D:/Bots/${id}`, name: id.toUpperCase() } : null);
  const think = createThink({ generate: async () => 'plain\nRESUMEN: plain', run, botFor, answers, openSession, token: TOKEN, models: MODELS, defaultModel: MODELS[0] });
  const bind = (sid, bot) => { answers.setBot(sid, bot); answers.setModel(sid, MODELS[0]); };
  return { answers, runs, created, think, bind };
}
const throwIf = (fail) => { if (fail) throw new Error('boom'); };

// 1. one session id per call, created once via openSession, reused by every think of that call, different for another call
{
  const { answers, runs, created, think, bind } = make();
  bind('A', 'bot-a'); bind('B', 'bot-b');
  const r1 = await think.execute({ sid: 'A', question: 'uno' });
  const r2 = await think.execute({ sid: 'A', question: 'dos' });
  assert.equal(r1.code, 200); assert.equal(r1.body.status, 'done'); assert.equal(r2.body.status, 'done');
  assert.equal(runs.length, 2, 'one run per think');
  assert.ok(runs[0].sessionId, 'the session id is passed to run()');
  assert.equal(runs[1].sessionId, runs[0].sessionId, 'the same call reuses its session (the bot remembers)');
  assert.equal(think.sessionId('A'), runs[0].sessionId);
  assert.equal(created.length, 1, 'createSession is called once for the call, not once per think');
  assert.equal(created[0].agent, 'bot-a'); assert.equal(created[0].directory, 'D:/Bots/bot-a'); assert.equal(created[0].model, MODELS[0]);
  const r3 = await think.execute({ sid: 'B', question: 'otra' });
  assert.equal(r3.body.status, 'done');
  assert.notEqual(runs[2].sessionId, runs[0].sessionId, 'another call gets its own session');
  assert.equal(created.length, 2, 'another call creates its own session');
  assert.equal(answers.list('A').length, 2);
  assert.equal(answers.list('B').length, 1);
}

// 2. single flight: a second execute while one runs answers "working" and never starts a run
{
  const { answers, runs, think, bind } = make({ thinkDelay: 120 });
  bind('A', 'bot-a');
  const first = think.execute({ sid: 'A', question: 'haz esto' });
  await sleep(20);
  const second = await think.execute({ sid: 'A', question: 'y además esto otro' });
  assert.equal(second.code, 200);
  assert.equal(second.body.status, 'working');
  assert.match(second.body.summary, /anterior/, 'short "still on your previous request" sentence');
  assert.match(second.body.note, /espera/i, 'note tells the voice model to wait');
  assert.ok(!/\n##|Body/.test(second.body.summary + second.body.note), 'no new content in the locked answer');
  assert.equal(runs.length, 1, 'the locked execute did not call run');
  assert.equal(think.busy('A'), true);
  assert.equal((await first).body.status, 'done');
  assert.equal(think.busy('A'), false, 'lock released after finishing');
  const third = await think.execute({ sid: 'A', question: 'ahora sí' });
  assert.equal(third.body.status, 'done');
  assert.equal(runs.length, 2, 'a new request runs after the lock is released');
  assert.equal(answers.list('A').length, 2);
}

// 3. the lock is released after a failure too
{
  const { answers, runs, think, bind } = make({ thinkFail: true });
  bind('C', 'bot-c');
  assert.equal((await think.execute({ sid: 'C', question: 'x' })).body.status, 'failed');
  assert.equal(think.busy('C'), false, 'failure released the lock');
  assert.equal((await think.execute({ sid: 'C', question: 'y' })).body.status, 'failed');
  assert.equal(runs.length, 2, 'a second run was allowed after the failure');
  assert.equal(answers.list('C').length, 0, 'a failed run adds nothing to the chat');
}

// 4. summary at hangup: same bot session, added to the chat as kind 'call-summary', session dropped
{
  const { answers, runs, created, think, bind } = make();
  bind('D', 'bot-d');
  await think.execute({ sid: 'D', question: 'Organiza el proyecto' });
  const session = runs[0].sessionId;
  const item = await think.endCall('D', { transcript: [{ who: 'you', text: 'hola, organiza el proyecto' }, { who: 'agent', text: 'Vale, lo miro.' }] });
  assert.ok(item, 'a summary item was created');
  assert.equal(item.kind, 'call-summary');
  assert.match(item.text, /Quedó pendiente/);
  assert.ok(answers.list('D').some((i) => i.kind === 'call-summary'), 'the page can read it from the chat');
  const summaryRun = runs.at(-1);
  assert.equal(summaryRun.sessionId, session, 'the summary is written by the same bot session');
  assert.equal(created.length, 1, 'the summary reuses the call session instead of creating another one');
  assert.match(summaryRun.text, /Fin de la llamada de voz/);
  assert.match(summaryRun.text, /organiza el proyecto/, 'the browser transcript is used when it exists');
  assert.equal(think.sessionId('D'), null, 'session dropped at the end of the call');
}

// 5. a failing summary run never throws, and the session is still dropped
{
  const { answers, runs, think, bind } = make({ summaryFail: true });
  bind('E', 'bot-e');
  await think.execute({ sid: 'E', question: '¿Cómo va el proyecto?' });
  const item = await think.endCall('E', {}); // no transcript: built from the questions and summaries in answers
  assert.equal(item, null, 'a failed summary resolves null instead of throwing');
  assert.ok(!answers.list('E').some((i) => i.kind === 'call-summary'));
  assert.match(runs.at(-1).text, /¿Cómo va el proyecto\?/, 'falls back to the questions stored for the call');
  assert.equal(think.sessionId('E'), null, 'session dropped even when the summary fails');
}

// 6. no bot, no summary (the plain-model path is untouched), and the helpers behave
{
  const { answers, think } = make();
  answers.setModel('F', MODELS[0]);
  assert.equal(await think.endCall('F', { transcript: 'hola' }), null, 'no bot means no summary');
  assert.ok(callLines([{ who: 'you', text: ' hola ' }, { who: 'agent', text: 'qué tal' }]).includes('Usuario: hola'));
  assert.ok(callLines([], [{ id: 1, question: 'p', summary: 's' }]).includes('Bot: s'));
  assert.ok(buildSummaryPrompt('Usuario: hola').includes(SUMMARY_MARK));
  assert.ok(buildSummaryPrompt('x').includes('3 to 6'));
}

// 7. the lock is per call, not global: two calls still think at the same time (under maxRuns)
{
  const { runs, think, bind } = make({ thinkDelay: 80 });
  bind('G', 'bot-g'); bind('H', 'bot-g');
  const [g, h] = await Promise.all([think.execute({ sid: 'G', question: 'g' }), think.execute({ sid: 'H', question: 'h' })]);
  assert.equal(g.body.status, 'done'); assert.equal(h.body.status, 'done');
  assert.equal(runs.length, 2, 'two different calls run in parallel');
}

// 8. without a real openSession (or when it fails) no id is invented: run opens its own session, as before
{
  const answers = answersFor();
  const runs = [];
  const run = async (o) => { runs.push(o); return 'Body.\nRESUMEN: x'; };
  const botFor = (id) => ({ agent: id, directory: 'D:/Bots/x', name: 'X' });
  answers.setBot('Z', 'bot-z'); answers.setModel('Z', MODELS[0]);
  const plain = createThink({ run, botFor, answers, token: TOKEN, models: MODELS, defaultModel: MODELS[0] });
  assert.equal((await plain.execute({ sid: 'Z', question: 'q' })).body.status, 'done');
  assert.equal(runs[0].sessionId, undefined, 'no openSession: run creates its own session');
  assert.equal(plain.sessionId('Z'), null, 'no invented session id');
  const failing = createThink({ run, botFor, answers, token: TOKEN, models: MODELS, defaultModel: MODELS[0], openSession: async () => { throw new Error('boom'); } });
  assert.equal((await failing.execute({ sid: 'Z', question: 'q' })).body.status, 'done', 'a failing openSession does not break the think');
  assert.equal(runs.at(-1).sessionId, undefined, 'falls back to letting the run open its own session');
}

console.log('OK sessions: one session per call via createSession, single-flight lock, summary at hangup, session dropped');
