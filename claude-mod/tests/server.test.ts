import { describe, expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'

import { isOwnTool, PLUGIN_SERVER, onAnyServer, READS, toolOf, WRITES } from '../hooks/call'

// A seat with BURL_MCP_SERVER set as `env` says, and a burl-mcp that answers
// every call for one todo note, 50, recording which server each call named.
// `unreachable` makes every call throw, as the engine does for a server it
// has no connection to.
function seat(on: On, env: Record<string, string>, unreachable?: string) {
  const clock = mock.clock(on, { now: 0 })
  mock.env(on, { HOME: '/home/t', ...env })
  const sent: { server: string; tool: string }[] = []
  on('mcp.call', (_, e) => {
    sent.push({ server: e.server, tool: e.tool })
    if (unreachable !== undefined) throw new Error(unreachable)
    const json =
      e.tool === 'burl_tree'
        ? { count: 1, notes: [{ id: 50, title: 'TODO lane-x (2026-11-01)', format: 'todotxt' }] }
        : e.tool === 'burl_ancestors'
          ? { notes: [] }
          : { open: { count: 1, tasks: [{ text: 'A line', line: 0, pairs: {} }] }, done: { count: 0, tasks: [] } }

    return { value: { content: [{ type: 'text', text: JSON.stringify(json) }], isError: false } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  // Each tool the mod registers, as it describes it to the model.
  const specs: { description?: string }[] = []
  on('tool.register', (_, e) => {
    specs.push(e as { description?: string })
    return { value: { tool: 'mcp__burl__bind_todo' } }
  })
  on('command.register', () => ({ value: { command: 'burl-work' } }))
  on('session.id', () => ({ value: 'session-1' }))
  on('session.model', () => ({ value: 'claude-opus-5-5' }))
  on('fs.read', (_, e) => {
    throw new Error(`ENOENT ${e.path}`)
  })
  on('fs.list', () => ({ value: [] }))
  on('fs.write', () => ({ value: undefined }))
  on('ui.panes', () => ({ value: [] }))
  on('ui.status', () => ({ value: undefined }))
  on('ui.log', () => ({ value: undefined }))

  return { sent, clock, specs }
}

const servers = (sent: { server: string }[]) => [...new Set(sent.map(call => call.server))]

describe('the server the mod calls', () => {
  test("is the mod's own notebook server when BURL_MCP_SERVER is unset", async ($, on) => {
    const { sent } = seat(on, {})

    const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

    expect(String(bound.result)).toContain('Bound to note 50')
    expect(servers(sent)).toEqual([PLUGIN_SERVER])
  })

  test("is the mod's own notebook server when BURL_MCP_SERVER is empty", async ($, on) => {
    const { sent } = seat(on, { BURL_MCP_SERVER: '' })

    await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

    expect(servers(sent)).toEqual([PLUGIN_SERVER])
  })

  test("is the mod's own notebook server when BURL_MCP_SERVER is only whitespace", async ($, on) => {
    const { sent } = seat(on, { BURL_MCP_SERVER: ' \t\n' })

    await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

    expect(servers(sent)).toEqual([PLUGIN_SERVER])
  })

  // As `$(cat file)` or a stray space in a shell line would give it.
  test('is the one BURL_MCP_SERVER names, without its surrounding whitespace', async ($, on) => {
    const { sent } = seat(on, { BURL_MCP_SERVER: ' burl-aperture\n' })

    const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

    expect(String(bound.result)).toContain('Bound to note 50')
    expect(servers(sent)).toEqual(['burl-aperture'])
  })

  test('is the one BURL_MCP_SERVER names, for every call', async ($, on) => {
    const { sent } = seat(on, { BURL_MCP_SERVER: 'burl-aperture' })

    const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

    expect(String(bound.result)).toContain('Bound to note 50')
    expect(sent.map(call => call.tool)).toEqual(['burl_tree', 'burl_task_list', 'burl_ancestors'])
    expect(servers(sent)).toEqual(['burl-aperture'])
  })

  test('is the one a refused bind names', async ($, on) => {
    seat(on, { BURL_MCP_SERVER: 'burl-aperture' }, 'no connected MCP tool "burl_tree" on a server named "burl-aperture"')

    const refused = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

    expect(refused.deny).toContain('burl-aperture could not be reached')
  })

  test('is the one bind_todo tells the model it binds in', async ($, on) => {
    const { specs } = seat(on, { BURL_MCP_SERVER: 'burl-aperture' })

    await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

    expect(specs[0]?.description).toContain('the notebook burl-aperture serves')
  })
})

describe('a write by the model', () => {
  for (const write of WRITES) {
    test(`${write} reads the count again on the seat's own server, and not on another`, async ($, on) => {
      const { sent, clock } = seat(on, { BURL_MCP_SERVER: 'burl-aperture' })
      on('tool.call', { tool: onAnyServer(WRITES) }, () => ({ result: 'ok' }) as never)
      await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })
      await clock.settle()
      const before = sent.length

      await $.tool.call({ tool: `mcp__burl-burl__${write}`, note_id: 50, line: 0 } as never)
      await clock.settle()
      expect(sent.length).toBe(before)

      await $.tool.call({ tool: `mcp__burl-aperture__${write}`, note_id: 50, line: 0 } as never)
      await clock.settle()
      expect(sent.slice(before)).toEqual([{ server: 'burl-aperture', tool: 'burl_task_list' }])
    })
  }
})

test("a model-origin read on the configured server is not the mod's to allow", async ($, on) => {
  seat(on, { BURL_MCP_SERVER: 'burl-aperture' })
  on('tool.check', () => ({ decision: 'ask' }))
  for (const tool of READS) {
    const verdict = await $.tool.check({ tool: `mcp__burl-aperture__${tool}`, input: { id: 1 } } as never)
    expect((verdict as { decision?: string }).decision).toBe('ask')
  }
})

// The mod's own reads cannot be put to its tool.check here: the kit answers
// a $.mcp.call without raising the check (measured 2026-11-01, Claude Code
// 2.1.312), so the names that check allows are proved on isOwnTool.
describe('every tool name', () => {
  test('is derived from the server, for the reads the mod allows and the writes it follows', () => {
    expect(READS.map(tool => toolOf('burl-aperture', tool))).toEqual([
      'mcp__burl-aperture__burl_tree',
      'mcp__burl-aperture__burl_task_list',
      'mcp__burl-aperture__burl_ancestors',
      'mcp__burl-aperture__burl_question_answers',
      'mcp__burl-aperture__burl_note_read',
    ])
    expect(WRITES.map(tool => toolOf('burl-aperture', tool))).toEqual([
      'mcp__burl-aperture__burl_task_complete',
      'mcp__burl-aperture__burl_task_edit',
    ])
  })

  test("is the seat's own only on the seat's server", () => {
    for (const tools of [READS, WRITES]) {
      for (const tool of tools) {
        expect(isOwnTool('burl-aperture', `mcp__burl-aperture__${tool}`, tools)).toBe(true)
        expect(isOwnTool('burl-aperture', `mcp__burl-burl__${tool}`, tools)).toBe(false)
        expect(isOwnTool('burl-burl', `mcp__burl-burl__${tool}`, tools)).toBe(true)
      }
    }
    // A write is not a read the mod allows.
    expect(isOwnTool('burl-burl', 'mcp__burl-burl__burl_task_complete', READS)).toBe(false)
  })

  test('is matched on any server, and no other tool is', () => {
    for (const tool of [...READS, ...WRITES]) {
      expect(onAnyServer([...READS, ...WRITES]).test(`mcp__burl-solar__${tool}`)).toBe(true)
    }
    expect(onAnyServer(READS).test('mcp__burl-burl__burl_note_set_body')).toBe(false)
    expect(onAnyServer(READS).test('mcp__burl-burl__burl_tree_extra')).toBe(false)
    expect(onAnyServer(WRITES).test('mcp__burl-burl__burl_tree')).toBe(false)
  })
})

// The mod's own server is named `plugin:burl:notebook` in /mcp, and its tools
// reach tool.check and tool.call as `mcp__plugin_burl_notebook__<tool>`: the
// engine writes every character a tool name cannot hold as `_` (measured
// 2026-11-06, Claude Code 2.1.312, with --allowedTools on a plugin server).
describe("the mod's own server", () => {
  test('is the one plugin.json lists, as /mcp names it', () => {
    expect(PLUGIN_SERVER).toBe('plugin:burl:notebook')
  })

  test('has its tools named as the engine spells them', () => {
    expect(toolOf(PLUGIN_SERVER, 'burl_tree')).toBe('mcp__plugin_burl_notebook__burl_tree')
    expect(isOwnTool(PLUGIN_SERVER, 'mcp__plugin_burl_notebook__burl_task_complete', WRITES)).toBe(true)
    expect(isOwnTool(PLUGIN_SERVER, 'mcp__burl-burl__burl_task_complete', WRITES)).toBe(false)
    expect(onAnyServer(READS).test('mcp__plugin_burl_notebook__burl_tree')).toBe(true)
  })

  test('leaves a name with nothing to rewrite as it is', () => {
    expect(toolOf('burl-burl', 'burl_tree')).toBe('mcp__burl-burl__burl_tree')
    expect(toolOf('burl_aperture-2', 'burl_tree')).toBe('mcp__burl_aperture-2__burl_tree')
  })
})

// Our fleet: every session runs with BURL_MCP_SERVER=burl-burl, and reads
// burl.burl through that server exactly as before the mod found notebooks.
test('a fleet seat reads through burl-burl and nothing else', async ($, on) => {
  const { sent } = seat(on, { BURL_MCP_SERVER: 'burl-burl', BURL_OWNER: 'Paul' })

  const bound = await $.tool.call({ tool: 'mcp__burl__bind_todo', note: 50 })

  expect(String(bound.result)).toContain('Bound to note 50')
  expect(servers(sent)).toEqual(['burl-burl'])
})
