import { expect, mock, test, type TestBody } from 'claude-code/testing'
import type { On } from 'claude-code'

import { HookWindow } from './hook-window'

const HOME = '/home/t'
// Our fleet's launch environment: these specs are the fleet's behaviour,
// which the published mod must keep byte for byte.
const FLEET_ENV = { BURL_MCP_SERVER: 'burl-burl', BURL_OWNER: 'Paul' }
const OWN = 4242

const stat = (pid: number, start: string) =>
  `${pid} (claude) S 1 ${pid} ${pid} 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 12 0 ${start} 999 99`

// A fleet of three live sessions: this one (the coordinator, unbound) and
// two seats bound to notes 831 and 839.
function stubFleet(
  on: On,
  {
    canListSockets = true,
    deadSockets = [] as number[],
    slots = {} as Record<string, string>,
    slotsDir = `${HOME}/.claude/burl-slots` as string | null,
    env = {} as Record<string, string>,
  } = {},
) {
  const files: Record<string, string> = { '/proc/self/stat': stat(OWN, '1') }
  for (const pid of deadSockets) files[`/run/cc-socks/${pid}.sock`] = ''
  for (const [lock, line] of Object.entries(slots)) files[`${slotsDir}/${lock}`] = line
  // The folders that exist: the slots folder, unless `slotsDir` is null
  // (a machine with no burl-buildslot.sh), and every file's own.
  const folders = new Set(slotsDir === null ? [] : [slotsDir])
  const seats = [
    { pid: OWN, pane: '0', note: null },
    { pid: 5001, pane: '6', note: 831 },
    { pid: 5002, pane: '7', note: 839 },
  ]
  for (const { pid, pane, note } of seats) {
    const sessionId = `session-${pid}`
    files[`${HOME}/.claude/sessions/${pid}.json`] = JSON.stringify({
      pid,
      procStart: '1',
      sessionId,
      name: `seat-${pid}`,
      status: 'busy',
      entrypoint: 'cli',
      messagingSocketPath: `/run/cc-socks/${pid}.sock`,
    })
    files[`/proc/${pid}/stat`] = stat(pid, '1')
    files[`/proc/${pid}/environ`] = `ZELLIJ_PANE_ID=${pane}\0`
    files[`/run/cc-socks/${pid}.sock`] = ''
    files[`${HOME}/.claude/burl-mod/seats/${pid}.json`] = JSON.stringify({
      pid,
      procStart: '1',
      sessionId,
      model: 'claude-opus-5-5',
      binding: note === null ? null : { noteId: note, title: `TODO lane-${note} (2026-10-30)`, lane: `lane-${note}` },
      worktree: note === null ? null : `~/repos/burl-lane-${note}`,
      writtenAt: 0,
    })
  }
  mock.env(on, { HOME, ...FLEET_ENV, ...env })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.register', () => ({ value: { tool: 'mcp__burl__bind_todo' } }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('session.id', () => ({ value: `session-${OWN}` }))
  on('session.model', () => ({ value: 'claude-opus-5-5' }))
  on('fs.list', (_, e) => {
    if (!canListSockets && e.path === '/run/cc-socks') throw new Error('EACCES /run/cc-socks')

    return {
      value: Object.keys(files)
      .filter(path => path.startsWith(`${e.path}/`))
        .map(path => ({ name: path.slice(e.path.length + 1), kind: 'file', size: 1, mtimeMs: 0, isLink: false })),
    }
  })
  on('fs.exists', (_, e) => ({
    value: folders.has(e.path) || Object.keys(files).some(path => path === e.path || path.startsWith(`${e.path}/`)),
  }))
  on('fs.read', (_, e) => {
    const text = files[e.path]
    if (text !== undefined) return { value: text }
    throw new Error(`ENOENT ${e.path}`)
  })
  on('fs.write', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('turn.complete', () => ({ text: '' }))

  return files
}

// burl-mcp answering burl_task_list for any note; `hold` keeps the next
// calls unanswered until `release`. Each call is reported to `hookWindow`,
// which lists the ones sent after their hook returned.
function stubBurl(on: On) {
  const sent: number[] = []
  const hookWindow = new HookWindow()
  let isHolding = false
  let waiting: (() => void)[] = []
  on('mcp.call', async (_, e) => {
    sent.push(Number(e.args.note_id))
    hookWindow.arrived(`${e.tool} ${e.args.note_id}`)
    if (isHolding) await new Promise<void>(resolve => waiting.push(resolve))
    const json = { open: { count: 2, tasks: [{ text: 'An open line' }] }, done: { count: 1, tasks: [] } }

    return { value: { content: [{ type: 'text', text: JSON.stringify(json) }], isError: false } }
  })

  return {
    sent,
    hookWindow,
    hold: () => {
      isHolding = true
    },
    release: () => {
      isHolding = false
      const resolve = waiting
      waiting = []
      for (const one of resolve) one()
    },
  }
}

async function opened($: Parameters<TestBody>[0], on: On, fleet: Parameters<typeof stubFleet>[1] = {}) {
  const clock = mock.clock(on, { now: 0 })
  const files = stubFleet(on, fleet)
  const burl = stubBurl(on)
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await burl.hookWindow.within(() => $.command.run({ command: 'burl-fleet', args: '' } as never))
  await clock.settle()

  return { clock, burl, files }
}

// The clock is fake, so this test's time is the CPU it takes to boot the
// engine and load the mod, and it pays the file's cold load as the first
// test. That cost cannot be faked, so it gets 60 s instead of the kit's 5.
// The timeout belongs to whichever test is first in the file: a test added
// above this one takes the cold load, and needs the timeout moved to it.
// Measured 2026-10-30 on claude 2.1.312: 249-404 ms at load 6.5 on 14 cores;
// 5152.70 ms in a full combined check, where 5 s failed it; 10894-19709 ms
// pinned to one core beside 15 busy loops. 60 s is 3 times the slowest.
test('/burl-fleet reads each bound seat note once, in its own hook', { timeoutMs: 60_000 }, async ($, on) => {
  const { burl } = await opened($, on)

  expect(burl.sent).toEqual([831, 839])
  expect(burl.hookWindow.late).toEqual([])
})

// A call started after its hook has returned is put to the person as a
// permission dialog in a seat that asks before tools (burl-support, 2026-10-30).
// So the board starts a note's read only while more than 250 ms of the
// hook's 3 s wait remain. The first read here answers at 2.8 s: in time for
// the hook, too late to start the second. The arm that answers at once is
// the control.
for (const isSlow of [false, true]) {
  test(`a turn-end read that answers ${isSlow ? 'at 2.8 s starts no' : 'at once starts the'} second note's read`, async ($, on) => {
    const { clock, burl } = await opened($, on)
    const before = burl.sent.length

    if (isSlow) burl.hold()
    const ended = burl.hookWindow.within(() => $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't' } as never))
    await clock.advance(2_800)
    burl.release()
    await clock.settle()
    await clock.advance(200)
    await ended
    await clock.settle()

    expect(burl.sent.slice(before)).toEqual(isSlow ? [831] : [831, 839])
    expect(burl.hookWindow.late).toEqual([])
  })
}

// The footer as the terminal draws the board's pane at today's 52 columns.
async function footer($: Parameters<TestBody>[0]) {
  const ui = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'burl-fleet',
    props: { title: 'burl fleet', isFocused: false, bodyColumns: 52, placement: 'dock', scroll: { offset: 0, bodyRows: 58 }, view: {} },
  } as never)
  const line = (await ui.find({ type: 'Text', text: /stale sockets/ }))?.text
  await ui.unmount()

  return line
}

// A sockets directory that cannot be listed must not read as one with no
// stale sockets in it. The listable arm, with one dead session's socket
// left behind, is the control.
for (const canListSockets of [true, false]) {
  test(`the footer ${canListSockets ? 'counts' : 'cannot count'} stale sockets when the directory ${canListSockets ? 'lists' : 'refuses'}`, async ($, on) => {
    await opened($, on, { canListSockets, deadSockets: [1609777] })

    expect(await footer($)).toBe(canListSockets ? '1 stale sockets, not listed' : 'stale sockets: ?')
  })
}

// The board's pane at 52 columns, as text, one entry per line.
async function boardText($: Parameters<TestBody>[0]) {
  const ui = await $.ui.mount({
    plugin: 'burl',
    surface: 'terminal',
    component: 'Pane',
    requestId: 'burl-fleet',
    props: { title: 'burl fleet', isFocused: false, bodyColumns: 52, placement: 'dock', scroll: { offset: 0, bodyRows: 58 }, view: {} },
  } as never)
  const texts = (await ui.findAll({ type: 'Text' })).map(node => node.text)
  await ui.unmount()

  return texts
}

// S5's AC, on a fake disk: a check run from seat 5001's worktree shows in
// the header and in its STATE, and goes within one listing of its line
// being emptied. The listing timer is 5 s, inside the AC's 10.
test('a check from a bound seat\'s worktree shows on the board, and clears when its line empties', async ($, on) => {
  const line = (kind: string) =>
    `${kind === 'check' ? 'check 9100' : '9100 check'} in ${HOME}/repos/burl-lane-831 at ${new Date(0).toISOString().slice(0, 19)}+00:00: sleep 90`
  const { clock, files } = await opened($, on, { slots: { check: line('check'), slot4: line('slot'), slot1: '' } })
  files['/proc/9100/cmdline'] = `bash\0${HOME}/.claude/burl-buildslot.sh\0sleep\x0090\0`
  await clock.advance(5_000)
  await clock.settle()

  const during = await boardText($)
  expect(during).toContain('check: seat-5001 0:05 (slot4) | slots 1 free')
  expect(during.some(text => /^seat-5001 .* CHECK 0:05 /.test(text ?? ''))).toBe(true)

  files[`${HOME}/.claude/burl-slots/check`] = ''
  files[`${HOME}/.claude/burl-slots/slot4`] = ''
  await clock.advance(5_000)
  await clock.settle()

  const after = await boardText($)
  expect(after).toContain('check: free | slots 1,4 free')
  expect(after.some(text => (text ?? '').includes('CHECK'))).toBe(false)
})

// REVIEW 1166 item 5: someone with no burl-buildslot.sh has no slots folder,
// and their board draws no slot line, rather than one that reads as broken.
test('with no slots folder the board has no slot line at all', async ($, on) => {
  await opened($, on, { slotsDir: null })

  const texts = await boardText($)
  expect(texts.some(text => (text ?? '').startsWith('check:'))).toBe(false)
  expect(texts.some(text => (text ?? '').includes('burl-slots'))).toBe(false)
})

// The control: the same fleet with the folder there, and nothing in it.
test('with an empty slots folder the board says the check is free', async ($, on) => {
  await opened($, on)

  expect(await boardText($)).toContain('check: free')
})

test('BURL_MOD_SLOTS_DIR moves the folder the board reads', async ($, on) => {
  const line = `check 9100 in ${HOME}/repos/burl-lane-831 at ${new Date(0).toISOString().slice(0, 19)}+00:00: sleep 90`
  const { clock, files } = await opened($, on, {
    slotsDir: '/srv/slots',
    slots: { check: line },
    env: { BURL_MOD_SLOTS_DIR: '/srv/slots' },
  })
  files['/proc/9100/cmdline'] = `bash\0${HOME}/.claude/burl-buildslot.sh\0sleep\x0090\0`
  await clock.advance(5_000)
  await clock.settle()

  expect((await boardText($)).some(text => (text ?? '').startsWith('check: seat-5001 0:05'))).toBe(true)
})
