import { SOCKET, RELAY, PROJECTS } from './config.js'

let interactive = false
let surface = 'tui'
let session = null

function post($, s, message) {
  if (!s.ready) return
  const line = JSON.stringify({ ...message, session_id: s.id }) + '\n'
  s.queue = s.queue
    .then(() => $.process.run(['/usr/bin/nc', '-U', SOCKET], { stdin: line, timeoutMs: 5000 }))
    .catch(() => {})
}

function update($, s) {
  post($, s, { type: 'session_update', title: s.title, cwd: s.cwd, state: s.state, transcript_path: s.transcript })
}

function hello(s) {
  return {
    type: 'hello', version: 1, agent: 'claude', session_id: s.id, title: s.title, cwd: s.cwd,
    surface, interactive: true, transcript_path: s.transcript, capabilities: ['prompt', 'question'],
  }
}

function receive($, s, line) {
  let message
  try { message = JSON.parse(line) } catch { return }
  if (message.type === 'hello_ack') {
    s.ready = message.accepted === true
    if (s.ready && s.state === 'working') update($, s)
  } else if (message.type === 'answer_question') {
    s.waiting.get(message.request_id)?.(message)
  } else if (message.type === 'send_prompt' && message.text?.trim()) {
    void $.prompt.submit({ text: message.text, asUser: true })
    post($, s, { type: 'prompt_ack', request_id: message.request_id, ok: true })
  }
}

async function hold($, s) {
  while (!s.ended) {
    s.stream = $.process.spawn({ argv: [RELAY, '--agent-relay', SOCKET], input: JSON.stringify(hello(s)) + '\n' })
    let buffer = ''
    try {
      for await (const piece of s.stream) {
        if (piece.stream !== 'stdout') continue
        buffer += piece.text
        let end
        while ((end = buffer.indexOf('\n')) >= 0) {
          receive($, s, buffer.slice(0, end))
          buffer = buffer.slice(end + 1)
        }
      }
    } catch {}
    s.ready = false
    if (s.ended) break
    await $.clock.sleep(5000).catch(() => {})
  }
}

async function open($, cwd) {
  const id = await $.session.id()
  session = {
    id, cwd, title: '', state: 'idle', lastUser: '',
    transcript: `${PROJECTS}/${cwd.replace(/[^A-Za-z0-9]/g, '-')}/${id}.jsonl`, ready: false, ended: false,
    queue: Promise.resolve(), waiting: new Map(), stream: null,
  }
  void hold($, session)
}

function answerText(answer) {
  return [...(answer?.selected ?? []), answer?.text ?? ''].map(part => part.trim()).filter(Boolean).join(', ')
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    interactive = e.isInteractive
    if (!interactive) return started
    surface = e.surface === 'terminal' ? 'tui' : 'desktop'
    await open($, e.cwd)
    return started
  })

  on('session.end', async ($, e, next) => {
    if (session) {
      session.ended = true
      session.stream?.return()
      session = null
    }
    return next(e)
  })

  on('turn.start', async ($, e, next) => {
    const started = await next(e)
    if (e.agentId !== undefined || !interactive) return started
    if (!session) await open($, await $.session.cwd())
    if (e.text) {
      session.lastUser = e.text
      if (!session.title) session.title = e.text.split('\n')[0].slice(0, 80)
    }
    session.state = 'working'
    update($, session)
    return started
  })

  on('turn.complete', async ($, e, next) => {
    const completed = await next(e)
    if (e.agentId !== undefined || !session) return completed
    session.state = 'idle'
    update($, session)
    if (e.reason === 'answer') {
      post($, session, {
        type: 'turn_finished', event_id: e.turnId, title: session.title, cwd: session.cwd,
        last_user_message: session.lastUser, last_assistant_message: e.answer, transcript_path: session.transcript,
      })
    }
    return completed
  })

  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const s = session
    if (!s?.ready) return next(e)
    const asked = e.questions ?? []
    const requestId = e.tool_use_id
    const fromFriday = new Promise(resolve => s.waiting.set(requestId, resolve))
    post($, s, {
      type: 'question_opened', request_id: requestId, title: s.title, cwd: s.cwd,
      questions: asked.map((q, i) => ({
        id: `q${i + 1}`, header: q.header, question: q.question, multi_select: q.multiSelect === true, options: q.options,
      })),
    })
    const winner = await Promise.race([
      next(e).then(result => ({ result })),
      fromFriday.then(answer => ({ answer })),
    ])
    s.waiting.delete(requestId)
    if (winner.result) {
      post($, s, { type: 'question_resolved', request_id: requestId, status: 'answered' })
      return winner.result
    }
    if (winner.answer.cancelled) return { deny: 'The user dismissed these questions in Friday.' }
    const answers = {}
    asked.forEach((q, i) => { answers[q.question] = answerText(winner.answer.answers?.[`q${i + 1}`]) })
    return { result: { questions: asked, answers } }
  })
}
