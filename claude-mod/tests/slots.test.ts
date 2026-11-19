import { describe, expect, test } from 'claude-code/testing'

import type { SeatIo } from '../hooks/seats'
import { formatElapsed, type Holder, isInWorktree, MAX_HOPS, ownerOf, ownSlot, parseLine, ranges, parseGoDuration, parseRfc3339, readSlots, slotOf, slotText } from '../hooks/slots'

const HOME = '/home/t'
const DIR = `${HOME}/.claude/burl-slots`

// The lines burl-buildslot.sh writes, as read off ~/.claude/burl-slots on
// 2026-10-30 while a combined check ran.
const CHECK = 'check 3330001 in /home/t/repos/burl-combined-1030g at 2026-10-30T10:15:41-04:00: nix shell nixpkgs#just -c just check\n'
const SLOT = '3330001 check in /home/t/repos/burl-combined-1030g at 2026-10-30T10:15:41-04:00: nix shell nixpkgs#just -c just check\n'
const WRAPPER = `bash\0${HOME}/.claude/burl-buildslot.sh\0nix\0shell\0`

function disk(files: Record<string, string>): SeatIo {
  return {
    list: async dir =>
      Object.keys(files)
        .filter(path => path.startsWith(`${dir}/`))
        .map(path => path.slice(dir.length + 1)),
    read: async path => files[path] ?? null,
  }
}

const names = (files: Record<string, string>) =>
  Object.keys(files)
    .filter(path => path.startsWith(`${DIR}/`))
    .map(path => path.slice(DIR.length + 1))

async function read(files: Record<string, string>) {
  return readSlots(disk(files), HOME, names(files))
}

describe('parseLine', () => {
  test('reads a check lock line and a slot line', () => {
    expect(parseLine('check', CHECK)).toEqual({
      lock: 'check',
      pid: 3330001,
      kind: 'check',
      dir: '/home/t/repos/burl-combined-1030g',
      since: Date.parse('2026-10-30T10:15:41-04:00'),
      command: 'nix shell nixpkgs#just -c just check',
      start: null,
    })
    expect(parseLine('slot4', SLOT)).toMatchObject({ lock: 'slot4', pid: 3330001, kind: 'check' })
    expect(parseLine('slot1', '42 build in /x at 2026-10-30T10:15:41-04:00: nix build .#a')).toMatchObject({
      kind: 'build',
      dir: '/x',
    })
  })

  test('keeps a directory whose name holds " at "', () => {
    expect(parseLine('check', 'check 7 in /r/look at me at 2026-10-30T10:15:41-04:00: just check')?.dir).toBe('/r/look at me')
  })

  test('reads an empty file, or a line it does not know, as no holder', () => {
    expect(parseLine('slot2', '')).toBeNull()
    expect(parseLine('slot2', null)).toBeNull()
    expect(parseLine('check', SLOT)).toBeNull()
  })
})

describe('readSlots', () => {
  test('a holder is live while its pid still runs the wrapper', async () => {
    const reading = await read({
      [`${DIR}/check`]: CHECK,
      [`${DIR}/check2`]: '',
      [`${DIR}/slot4`]: SLOT,
      [`${DIR}/slot1`]: '',
      [`/proc/3330001/cmdline`]: WRAPPER,
    })

    expect(reading?.checks.map(check => [check.lock, check.isLive])).toEqual([['check', true]])
    expect(reading?.slots.map(slot => slot.lock)).toEqual(['slot1', 'slot4'])
    expect(slotOf(reading!, reading!.checks[0]!)).toBe('slot4')
  })

  // The AC's killed wrapper: its child keeps the fd, so the line stays and
  // names a pid that is gone.
  test('a line whose pid is gone names no live holder', async () => {
    const reading = await read({ [`${DIR}/check`]: CHECK, [`${DIR}/slot4`]: SLOT })

    expect(reading?.checks[0]?.isLive).toBe(false)
    expect(reading?.slots[0]?.holder?.isLive).toBe(false)
  })

  test('a pid that some other process now has names no live holder', async () => {
    const reading = await read({ [`${DIR}/check`]: CHECK, [`/proc/3330001/cmdline`]: 'sleep\x0090\0' })

    expect(reading?.checks[0]?.isLive).toBe(false)
  })

  // A box check (plan 281, BUILDBOX) holds a boxcheck lock and no slot, and
  // writes the line a check lock does.
  test('reads a box check lock as a check, after the local ones, running in its own lock', async () => {
    const reading = await read({
      [`${DIR}/boxcheck2`]: CHECK.replace('3330001', '3330002'),
      [`${DIR}/boxcheck1`]: '',
      [`${DIR}/check`]: CHECK,
      [`${DIR}/slot4`]: SLOT,
      [`/proc/3330001/cmdline`]: WRAPPER,
      [`/proc/3330002/cmdline`]: WRAPPER,
    })

    expect(reading?.checks.map(check => [check.lock, check.pid, check.isLive])).toEqual([
      ['check', 3330001, true],
      ['boxcheck2', 3330002, true],
    ])
    expect(reading?.slots.map(slot => slot.lock)).toEqual(['slot4'])
    expect(slotOf(reading!, reading!.checks[1]!)).toBe('boxcheck2')
  })

  // A desktop check (plan 281, DESKBOX) holds a deskcheck lock from the
  // desktop's own pool, writes the same line, and sorts after the box's.
  test('reads a desktop check lock as a check, after the box ones, running in its own lock', async () => {
    const reading = await read({
      [`${DIR}/deskcheck1`]: CHECK.replace('3330001', '3330003'),
      [`${DIR}/boxcheck2`]: CHECK.replace('3330001', '3330002'),
      [`${DIR}/check`]: CHECK,
      [`/proc/3330001/cmdline`]: WRAPPER,
      [`/proc/3330002/cmdline`]: WRAPPER,
      [`/proc/3330003/cmdline`]: WRAPPER,
    })

    expect(reading?.checks.map(check => [check.lock, check.pid, check.isLive])).toEqual([
      ['check', 3330001, true],
      ['boxcheck2', 3330002, true],
      ['deskcheck1', 3330003, true],
    ])
    expect(slotOf(reading!, reading!.checks[2]!)).toBe('deskcheck1')
  })

  test('orders slots by number, so slot10 follows slot9', async () => {
    const files = Object.fromEntries([10, 2, 9, 1].map(n => [`${DIR}/slot${n}`, '']))

    expect((await read(files))?.slots.map(slot => slot.lock)).toEqual(['slot1', 'slot2', 'slot9', 'slot10'])
  })

  test('a directory it could not list reads as unknown, never as every slot free', async () => {
    expect(await readSlots(disk({}), HOME, null)).toBeNull()
  })
})

describe('isInWorktree', () => {
  test('matches the worktree and directories inside it, with ~ for home', () => {
    expect(isInWorktree('/home/t/repos/burl-lane-x', '~/repos/burl-lane-x', HOME)).toBe(true)
    expect(isInWorktree('/home/t/repos/burl-lane-x/claude-mod', '/home/t/repos/burl-lane-x/', HOME)).toBe(true)
    expect(isInWorktree('/home/t/repos/burl-lane-x2', '~/repos/burl-lane-x', HOME)).toBe(false)
    expect(isInWorktree('/home/t/repos/burl-lane-x', '', HOME)).toBe(false)
  })
})

test('formatElapsed draws minutes and seconds as the frames do, and hours past one', () => {
  expect(formatElapsed(252_000)).toBe('4:12')
  expect(formatElapsed(5_000)).toBe('0:05')
  expect(formatElapsed(3_852_000)).toBe('1:04:12')
})

test('ranges joins runs of numbers', () => {
  expect(ranges([1, 2, 3])).toBe('1-3')
  expect(ranges([4, 1, 3])).toBe('1,3-4')
  expect(ranges([2])).toBe('2')
  expect(ranges([])).toBe('')
})

describe('ownSlot', () => {
  const at = (pid: number, kind: string, dir: string) =>
    `${pid} ${kind} in ${dir} at 2026-10-30T10:15:41-04:00: just ${kind}`
  const SEAT = '~/repos/burl-lane-x'
  const LANE = '/home/t/repos/burl-lane-x'

  test('names the check this seat\'s worktree holds, and its slot', async () => {
    const reading = await read({
      [`${DIR}/check`]: `check 5 in ${LANE} at 2026-10-30T10:15:41-04:00: just check`,
      [`${DIR}/slot4`]: at(5, 'check', LANE),
      [`${DIR}/slot1`]: at(6, 'build', LANE),
      '/proc/5/cmdline': WRAPPER,
      '/proc/6/cmdline': WRAPPER,
    })

    expect(ownSlot(reading, 1, SEAT, HOME)).toEqual({
      label: 'full check',
      lock: 'slot4',
      since: Date.parse('2026-10-30T10:15:41-04:00'),
      command: 'just check',
    })
  })

  test('names a box check by its own lock', async () => {
    const reading = await read({
      [`${DIR}/boxcheck1`]: `check 5 in ${LANE} at 2026-10-30T10:15:41-04:00: just check`,
      '/proc/5/cmdline': WRAPPER,
    })

    expect(ownSlot(reading, 1, SEAT, HOME)).toMatchObject({ label: 'full check', lock: 'boxcheck1' })
  })

  test('names a build when no check runs there', async () => {
    const reading = await read({ [`${DIR}/slot1`]: at(6, 'build', `${LANE}/claude-mod`), '/proc/6/cmdline': WRAPPER })

    expect(ownSlot(reading, 1, SEAT, HOME)).toMatchObject({ label: 'build', lock: 'slot1' })
  })

  test('names nothing for another worktree, a gone holder, or a seat with no worktree', async () => {
    const other = await read({ [`${DIR}/slot1`]: at(6, 'build', '/home/t/repos/burl-lane-y'), '/proc/6/cmdline': WRAPPER })
    const gone = await read({ [`${DIR}/slot1`]: at(6, 'build', LANE) })
    // The AC's killed wrapper: both lines stay, naming a pid that is gone.
    const goneCheck = await read({
      [`${DIR}/check`]: `check 5 in ${LANE} at 2026-10-30T10:15:41-04:00: just check`,
      [`${DIR}/slot4`]: at(5, 'check', LANE),
    })

    expect(ownSlot(other, 1, SEAT, HOME)).toBeNull()
    expect(ownSlot(gone, 1, SEAT, HOME)).toBeNull()
    expect(ownSlot(goneCheck, 1, SEAT, HOME)).toBeNull()
    expect(ownSlot(other, 1, null, HOME)).toBeNull()
  })
})

test('slotText reads as seat-check.svg\'s amber row', () => {
  expect(slotText({ label: 'full check', lock: 'slot4', since: 0, command: 'just check' }, 252_000)).toBe(
    '> full check | slot4 | 4:12 | just check',
  )
  expect(slotText({ label: 'full check', lock: null, since: 0, command: 'just check' }, 0)).toBe(
    '> full check | no slot yet | 0:00 | just check',
  )
})

// /proc/<pid>/stat with its parent in field 4 and its start time in 22.
const statOf = (pid: number, ppid: number, start = '9') =>
  `${pid} (bash) S ${ppid} ${pid} ${pid} 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 1 0 ${start} 999 99`
const seatSession = (pid: number, entrypoint = 'cli') =>
  JSON.stringify({ pid, procStart: '9', sessionId: `s${pid}`, entrypoint })

describe('a holder\'s lineage', () => {
  // As measured on 2026-10-30: wrapper, then `bash -c`, then the seat's
  // claude, then the shell zellij gave it.
  const CHAIN = {
    [`${DIR}/check`]: CHECK,
    '/proc/3330001/cmdline': WRAPPER,
    '/proc/3330001/stat': statOf(3330001, 4012),
    '/proc/4012/stat': statOf(4012, 2144930),
    '/proc/2144930/stat': statOf(2144930, 2144465),
    '/proc/2144465/stat': statOf(2144465, 1),
    [`${HOME}/.claude/sessions/2144930.json`]: seatSession(2144930),
  }

  test('lists the parents up to pid 1, and which are seats', async () => {
    const check = (await read(CHAIN))?.checks[0]

    expect(check?.ancestors).toEqual([4012, 2144930, 2144465])
    expect(check?.seatAncestors).toEqual([2144930])
  })

  test('takes a claude -p run, or a session whose start time differs, for no seat', async () => {
    const sdk = await read({ ...CHAIN, [`${HOME}/.claude/sessions/2144930.json`]: seatSession(2144930, 'sdk-cli') })
    const reused = await read({ ...CHAIN, '/proc/2144930/stat': statOf(2144930, 2144465, '10') })

    expect(sdk?.checks[0]?.seatAncestors).toEqual([])
    expect(reused?.checks[0]?.seatAncestors).toEqual([])
  })

  test('stops after MAX_HOPS on a chain that loops', async () => {
    const loop = { ...CHAIN, '/proc/3330001/stat': statOf(3330001, 5), '/proc/5/stat': statOf(5, 6), '/proc/6/stat': statOf(6, 5) }

    expect((await read(loop))?.checks[0]?.ancestors).toHaveLength(MAX_HOPS)
  })

  test('walks nothing for a holder that is not live', async () => {
    const { ['/proc/3330001/cmdline']: _, ...dead } = CHAIN

    expect((await read(dead))?.checks[0]?.ancestors).toEqual([])
  })
})

describe('ownerOf', () => {
  const holder = (dir: string, ancestors: number[], seatAncestors = ancestors, isLive = true): Holder => ({
    lock: 'check', pid: 70, kind: 'check', dir, since: 0, command: 'just check', start: null, isLive, ancestors, seatAncestors,
  })
  const LANE = { pid: 4242, worktree: '~/repos/burl-lane-x' }
  const MAIN = { pid: 8, worktree: '~/repos/burl' }
  const NESTED = { pid: 9, worktree: '~/repos/burl/.claude/worktrees/a' }

  // The lane's full check runs from its verify worktree, which is not
  // inside the lane's own (Work guidance, Verifying a change).
  test('gives a check from a verify worktree to the seat that started it', () => {
    expect(ownerOf(holder('/home/t/repos/burl-lane-x-verify', [101, 4242], [4242]), [MAIN, LANE], HOME)).toBe(4242)
  })

  test('gives a check to the seat above it, over a seat whose worktree holds its directory', () => {
    expect(ownerOf(holder('/home/t/repos/burl/sub', [101, 4242], [4242]), [MAIN, LANE], HOME)).toBe(4242)
  })

  test('with no seat above it, gives it to the longest worktree that holds its directory', () => {
    expect(ownerOf(holder('/home/t/repos/burl/.claude/worktrees/a/x', [101], []), [MAIN, NESTED], HOME)).toBe(9)
    expect(ownerOf(holder('/home/t/repos/burl/x', [101], []), [MAIN, NESTED], HOME)).toBe(8)
  })

  test('gives no seat a check whose own seat is not listed, whatever its path', () => {
    expect(ownerOf(holder('/home/t/repos/burl-lane-x', [101, 555], [555]), [LANE], HOME)).toBeNull()
  })

  test('gives no seat a holder that is not live', () => {
    expect(ownerOf(holder('/home/t/repos/burl-lane-x', [4242], [4242], false), [LANE], HOME)).toBeNull()
  })
})

describe('lines it cannot read', () => {
  test('a held lock whose line does not parse is listed unreadable, and an empty one is not', async () => {
    const reading = await read({
      [`${DIR}/slot1`]: '',
      [`${DIR}/slot2`]: '123 full check in /x at 2026-10-30T10:15:41-04:00: just check',
      [`${DIR}/slot3`]: '124 build in /x at yesterday: just build',
      [`${DIR}/check2`]: 'check held by someone',
    })

    expect([...(reading?.unreadable ?? [])].sort()).toEqual(['check2', 'slot2', 'slot3'])
    expect(reading?.slots.map(slot => slot.holder)).toEqual([null, null, null])
  })

  // burl-buildslot.sh may later write its start time at the end of the line
  // (burl-coordinator, 2026-10-30); the command takes whatever follows.
  test('a line with a field added at its end still parses', () => {
    expect(parseLine('slot4', `${SLOT.trim()} procStart:219330432`)).toMatchObject({
      pid: 3330001,
      dir: '/home/t/repos/burl-combined-1030g',
      since: Date.parse('2026-10-30T10:15:41-04:00'),
    })
    expect(parseLine('check', `${CHECK.trim()} procStart:219330432`)?.pid).toBe(3330001)
  })
})

test('ownSlot claims a check by its parent chain, from a verify worktree, and leaves another seat\'s alone', async () => {
  const files = (seat: number) => ({
    [`${DIR}/check`]: 'check 70 in /home/t/repos/burl-lane-x-verify at 2026-10-30T10:15:41-04:00: just check',
    '/proc/70/cmdline': WRAPPER,
    '/proc/70/stat': statOf(70, 71),
    '/proc/71/stat': statOf(71, seat),
    [`/proc/${seat}/stat`]: statOf(seat, 1),
    [`${HOME}/.claude/sessions/${seat}.json`]: seatSession(seat),
  })

  expect(ownSlot(await read(files(4242)), 4242, '~/repos/burl-lane-x', HOME)?.label).toBe('full check')
  // The same path, started from another seat: not this one's.
  const other = { ...files(555), [`${DIR}/check`]: 'check 70 in /home/t/repos/burl-lane-x at 2026-10-30T10:15:41-04:00: just check' }
  expect(ownSlot(await read(other), 4242, '~/repos/burl-lane-x', HOME)).toBeNull()
})

// A check launched with setsid or nohup is reparented to systemd --user,
// so its parent chain reaches no seat; its CLAUDE_PID still names one
// (burl-support, 2026-10-30).
describe('a holder launched detached', () => {
  const DETACHED = {
    [`${DIR}/check`]: 'check 70 in /home/t/repos/burl-lane-x-verify at 2026-10-30T10:15:41-04:00: just check',
    '/proc/70/cmdline': WRAPPER,
    '/proc/70/stat': statOf(70, 1806),
    '/proc/1806/stat': statOf(1806, 1),
    '/proc/70/environ': 'HOME=/home/t\0CLAUDE_PID=4242\0TERM=xterm\0',
    '/proc/4242/stat': statOf(4242, 900),
    [`${HOME}/.claude/sessions/4242.json`]: seatSession(4242),
  }

  test('belongs to the seat its CLAUDE_PID names', async () => {
    const check = (await read(DETACHED))?.checks[0]

    expect(check?.seatAncestors).toEqual([4242])
    expect(ownerOf(check!, [{ pid: 4242, worktree: '~/repos/burl-lane-x' }], HOME)).toBe(4242)
  })

  test('belongs to no seat when its CLAUDE_PID names a pid that is not one', async () => {
    const sdk = await read({ ...DETACHED, [`${HOME}/.claude/sessions/4242.json`]: seatSession(4242, 'sdk-cli') })
    const gone = await read({ ...DETACHED, '/proc/4242/stat': undefined as unknown as string })

    expect(sdk?.checks[0]?.seatAncestors).toEqual([])
    expect(gone?.checks[0]?.seatAncestors).toEqual([])
  })

  test('is found by its parents, not its CLAUDE_PID, when a seat is above it', async () => {
    const attached = { ...DETACHED, '/proc/70/stat': statOf(70, 555), '/proc/555/stat': statOf(555, 1), [`${HOME}/.claude/sessions/555.json`]: seatSession(555) }

    expect((await read(attached))?.checks[0]?.seatAncestors).toEqual([555])
  })
})

// A seat X started under a seat Y: the board, which lists both, gives X's
// check to X, and Y, asking only about itself, must not claim it.
test('ownerOf lets the nearest seat above decide, listed or not', () => {
  const nested: Holder = {
    lock: 'check', pid: 70, kind: 'check', dir: '/d', since: 0, command: 'just check', start: null, isLive: true,
    ancestors: [71, 10, 72, 20], seatAncestors: [10, 20],
  }

  expect(ownerOf(nested, [{ pid: 10, worktree: null }, { pid: 20, worktree: null }], HOME)).toBe(10)
  expect(ownerOf(nested, [{ pid: 20, worktree: null }], HOME)).toBeNull()
})

// burl-buildslot.sh ends every line with ` start=<field 22 of its
// /proc/$$/stat>` since 2026-10-30, so a pid reused by another wrapper is
// told from the holder that wrote the line (plan 836's backlog).
describe('a holder line with its start time', () => {
  const STARTED = `check 70 in /home/t/repos/burl-lane-x-verify at 2026-10-30T10:15:41-04:00: just check start=9`
  const ALIVE = { [`${DIR}/check`]: STARTED, '/proc/70/cmdline': WRAPPER, '/proc/70/stat': statOf(70, 1) }

  test('takes start= off the end of the command, and leaves later fields after it', () => {
    expect(parseLine('check', STARTED)).toMatchObject({ command: 'just check', start: '9' })
    expect(parseLine('slot4', `70 check in /x at 2026-10-30T10:15:41-04:00: just check start=9 next=1`)).toMatchObject({
      command: 'just check',
      start: '9',
    })
    expect(parseLine('slot4', SLOT)?.start).toBeNull()
  })

  test('is live while its pid carries that start time', async () => {
    expect((await read(ALIVE))?.checks[0]?.isLive).toBe(true)
  })

  // The AC: a wrapper reusing a dead holder's pid passes the cmdline test.
  test('reads holder gone when its pid runs the wrapper under another start time', async () => {
    const check = (await read({ ...ALIVE, '/proc/70/stat': statOf(70, 1, '10') }))?.checks[0]

    expect(check?.isLive).toBe(false)
    expect(check?.ancestors).toEqual([])
  })

  test('without start=, as an older wrapper writes it, is live under any start time', async () => {
    const old = { ...ALIVE, [`${DIR}/check`]: STARTED.replace(' start=9', ''), '/proc/70/stat': statOf(70, 1, '10') }

    expect((await read(old))?.checks[0]?.isLive).toBe(true)
  })

  // B2 on plan 836's backlog: the pid is reused after its line and cmdline
  // are read, and before its environ is. The environ is then the new
  // process's, so its CLAUDE_PID must not name the seat.
  test('reads holder gone when its pid is reused while its environ is read', async () => {
    const files: Record<string, string> = {
      ...ALIVE,
      '/proc/70/stat': statOf(70, 1806),
      '/proc/1806/stat': statOf(1806, 1),
      '/proc/70/environ': 'CLAUDE_PID=4242\0',
      '/proc/4242/stat': statOf(4242, 900),
      [`${HOME}/.claude/sessions/4242.json`]: seatSession(4242),
    }
    const reusedOnEnviron = (reuse: boolean): SeatIo => ({
      list: async () => [],
      read: async path => {
        if (reuse && path === '/proc/70/environ') files['/proc/70/stat'] = statOf(70, 1806, '10')
        return files[path] ?? null
      },
    })

    const kept = await readSlots(reusedOnEnviron(false), HOME, ['check'])
    expect(kept?.checks[0]).toMatchObject({ isLive: true, seatAncestors: [4242] })
    const reused = (await readSlots(reusedOnEnviron(true), HOME, ['check']))?.checks[0]
    expect(reused).toMatchObject({ isLive: false, ancestors: [], seatAncestors: [] })
  })
})

// Plan 281, BOXONLY: a reserved builder, as `burl-route reserve` writes it.
describe('reservations', () => {
  const RES = 'owner: burl-mutation\nreason: #532 mutation run\nstart: 2026-11-19T07:00:00Z\nmax_age: 8h0m0s\n'
  const TOML = 'slot_dir = "/x"\n[[builder]]\nname = "aws"\n[[builder]]\nname = "desktop"\n'

  test('reads a reservation file, and knows its builder from builders.toml', async () => {
    const reading = await read({ [`${DIR}/reserved-desktop`]: RES, [`${HOME}/.config/burl/builders.toml`]: TOML })

    expect(reading?.reservations).toEqual([
      { builder: 'desktop', owner: 'burl-mutation', reason: '#532 mutation run', start: Date.parse('2026-11-19T07:00:00Z'), maxAgeMs: 8 * 3_600_000, problem: null, known: true },
    ])
  })

  test('a builder builders.toml no longer names is unknown, not an error', async () => {
    const reading = await read({ [`${DIR}/reserved-oldbox`]: RES, [`${HOME}/.config/burl/builders.toml`]: TOML })

    expect(reading?.reservations?.[0]?.known).toBe(false)
  })

  test('with builders.toml unreadable, whether the builder is known is unknown', async () => {
    const reading = await read({ [`${DIR}/reserved-desktop`]: RES })

    expect(reading?.reservations?.[0]?.known).toBeNull()
  })

  test('a file that does not read as a reservation is still one, with its problem', async () => {
    const reading = await read({ [`${DIR}/reserved-desktop`]: 'owner: x\n' })

    expect(reading?.reservations?.[0]?.problem).toBe('no start time')
  })

  test('no reservation file is no reservations, and builders.toml is not read', async () => {
    let tomlReads = 0
    const io = disk({ [`${DIR}/slot1`]: '' })
    const counting: SeatIo = { ...io, read: async path => (path.endsWith('builders.toml') && tomlReads++, io.read(path)) }
    const reading = await readSlots(counting, HOME, ['slot1'])

    expect(reading?.reservations).toEqual([])
    expect(tomlReads).toBe(0)
  })

  test("parses Go's duration strings and refuses anything else", () => {
    expect(parseGoDuration('8h0m0s')).toBe(8 * 3_600_000)
    expect(parseGoDuration('1h30m0s')).toBe(90 * 60_000)
    expect(parseGoDuration('45m0s')).toBe(45 * 60_000)
    expect(parseGoDuration('8 hours')).toBeNaN()
    expect(parseGoDuration('')).toBeNaN()
  })
})

// burl-support2's BOXONLY pass: the board reads a start time exactly as Go
// does, so it never shows "held" for a file every run refuses.
describe('parseRfc3339', () => {
  test('takes what Go writes and what Go parses', () => {
    expect(parseRfc3339('2026-11-19T07:00:00Z')).toBe(Date.UTC(2026, 10, 19, 7))
    expect(parseRfc3339('2026-11-19T02:00:00-05:00')).toBe(Date.UTC(2026, 10, 19, 7))
    expect(parseRfc3339('2026-11-19T07:00:00.5Z')).toBe(Date.UTC(2026, 10, 19, 7) + 500)
  })

  test('refuses what Go refuses and Date.parse would take', () => {
    for (const text of ['2026-11-19', '2026-11-19 07:00:00Z', '2026-11-19T07:00:00', '2026-11-19t07:00:00z', '2026-13-01T00:00:00Z', '2026-02-30T00:00:00Z', '2026-11-19T24:00:00Z']) {
      expect(parseRfc3339(text)).toBeNaN()
    }
  })

  test('a file whose start Go would refuse reads as a problem on the board', async () => {
    const reading = await read({ [`${DIR}/reserved-desktop`]: 'owner: o\nreason: r\nstart: 2026-11-19 07:00:00Z\nmax_age: 8h0m0s\n' })

    expect(reading?.reservations?.[0]?.problem).toBe('no start time')
  })

  test('a file named reserved- with nothing after is a problem', async () => {
    const reading = await read({ [`${DIR}/reserved-`]: '' })

    expect(reading?.reservations?.[0]?.problem).toBe('it names no builder')
  })
})
