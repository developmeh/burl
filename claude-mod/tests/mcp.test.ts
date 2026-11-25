import { describe, expect, test } from 'claude-code/testing'

import {
  binaryOfMaps,
  compareVersions,
  isModServer,
  isStale,
  type McpServer,
  newestVersion,
  notebookOf,
  parseChildren,
  readMcpServers,
  versionOfBinary,
} from '../hooks/mcp'
import type { SeatIo } from '../hooks/seats'
import { MCP_REFERENCE, MCP_ROWS } from './fixtures/mcp-rows'

const store = (hash: string, version: string) => `/nix/store/${hash}-burl-mcp-${version}/bin/burl-mcp`
const NEW = store('aaaa', '1.74.0')
const OLD = store('bbbb', '1.73.0')
const LANE = '/w/lane.burl'
const PLANT = '/w/plant.burl'

const stat = (pid: number, start: number) =>
  `${pid} (x) S 1 1 1 0 -1 4194560 1 0 0 0 0 0 0 0 20 0 1 0 ${start} 1 1`
const maps = (binary: string) =>
  `5e025a2dd000-5e025a320000 r--p 00000000 103:02 14111564                  ${binary}\n7f00-7f01 r-xp 0 0:0 0 [heap]\n`

// The fixed fleet of fixtures/mcp-rows.ts, as /proc files.
function world(): Record<string, string> {
  const files: Record<string, string> = {}
  const server = (pid: number, binary: string, notebook: string, start: number, isMod = false) => {
    files[`/proc/${pid}/maps`] = maps(binary)
    files[`/proc/${pid}/stat`] = stat(pid, start)
    files[`/proc/${pid}/cmdline`] = `${binary}\0${notebook}\0`
    files[`/proc/${pid}/environ`] = `HOME=/x\0ZELLIJ_PANE_ID=5\0${isMod ? 'BURL_MOD_NOTEBOOK=/x\0' : ''}`
  }
  server(811, NEW, LANE, 1000)
  server(812, OLD, PLANT, 400)
  server(813, OLD, LANE, 999)
  server(815, OLD, LANE, 50, true)
  files['/proc/814/maps'] = maps('/nix/store/cccc-bash-5/bin/bash')
  files['/proc/814/stat'] = stat(814, 1)
  files['/proc/810/task/810/children'] = '811 812 813 814 815 '
  server(821, NEW, LANE, 300)
  server(822, NEW, LANE, 10, true)
  files['/proc/820/task/820/children'] = '821 822 '

  return files
}

const disk = (files: Record<string, string>): SeatIo => ({
  list: async () => [],
  read: async path => files[path] ?? null,
})

// The rows of the shared fixture's format.
const lines = (servers: readonly McpServer[]) =>
  servers.map(
    s =>
      `${s.pid} ${s.version} ${s.notebook?.slice(s.notebook.lastIndexOf('/') + 1)} ${s.kind} ${s.role} ${
        s.role === 'superseded' ? '-' : isStale(s, MCP_REFERENCE) ? 'stale' : 'current'
      }`,
  )

describe('the burl-mcp servers of a session (fleet board marker data)', () => {
  test('the fixed fleet classifies exactly as the shared rows say, the rows fleet-lib.sh is also pinned to', async () => {
    const io = disk(world())
    const got = [...(await readMcpServers(io, 810)), ...(await readMcpServers(io, 820))]
    const want = MCP_ROWS.split('\n').filter(line => line !== '')
    expect(lines(got).sort()).toEqual(want.sort())
  })

  test('a mod server with a burl-burl server argv, started before it, is never superseded', async () => {
    const got = await readMcpServers(disk(world()), 820)
    expect(got.find(s => s.pid === 822)?.role).toBe('mod')
    expect(got.find(s => s.pid === 821)?.role).toBe('live')
  })

  test('the newest is the one with the larger start time, whatever order the children are listed in', async () => {
    const files = world()
    files['/proc/810/task/810/children'] = '815 813 812 811'
    const got = await readMcpServers(disk(files), 810)
    expect(got.find(s => s.pid === 811)?.role).toBe('live')
    expect(got.find(s => s.pid === 813)?.role).toBe('superseded')
  })

  test('start times compare as numbers, not text: 1000 is later than 999', async () => {
    const files = world()
    files["/proc/811/stat"] = stat(811, 99)
    files['/proc/813/stat'] = stat(813, 1000)
    const got = await readMcpServers(disk(files), 810)
    expect(got.find(s => s.pid === 813)?.role).toBe('live')
    expect(got.find(s => s.pid === 811)?.role).toBe('superseded')
  })

  test('a non-server child is not listed, and a session with no children lists none', async () => {
    const got = await readMcpServers(disk(world()), 810)
    expect(got.map(s => s.pid)).not.toContain(814)
    expect(await readMcpServers(disk({}), 999)).toEqual([])
  })

  test('the binary comes from the mapping, not from argv[0]', async () => {
    const files = world()
    files['/proc/811/cmdline'] = `/home/x/.nix-profile/bin/burl-mcp\0${LANE}\0`
    const got = await readMcpServers(disk(files), 810)
    expect(got.find(s => s.pid === 811)?.version).toBe('1.74.0')
  })
})

describe('what is read from each file', () => {
  test('children, the mapped binary, the version, the notebook and the mod marker', () => {
    expect(parseChildren('1 22 333 ')).toEqual([1, 22, 333])
    expect(parseChildren(null)).toEqual([])
    expect(binaryOfMaps(maps(NEW))).toBe(NEW)
    expect(binaryOfMaps('7f00 r-xp 0 0:0 0 [heap]\n')).toBeNull()
    expect(versionOfBinary(NEW)).toBe('1.74.0')
    expect(versionOfBinary('/usr/bin/bash')).toBeNull()
    expect(notebookOf(`${NEW}\0${LANE}\0`)).toBe(LANE)
    expect(notebookOf(`${NEW}\0`)).toBeNull()
    expect(isModServer('A=1\0BURL_MOD_NOTEBOOK=/x\0')).toBe(true)
    expect(isModServer('A=1\0')).toBe(false)
    expect(isModServer(null)).toBe(false)
  })
})

describe('stale against a reference version', () => {
  const server = (version: string | null, role: McpServer['role']): McpServer => ({
    pid: 1, binary: null, version, notebook: null, startedAt: '1', kind: role === 'mod' ? 'mod' : 'srv', role,
  })

  test('older is stale, equal and newer are not, a superseded server is never counted', () => {
    expect(isStale(server('1.73.0', 'live'), '1.74.0')).toBe(true)
    expect(isStale(server('1.73.0', 'mod'), '1.74.0')).toBe(true)
    expect(isStale(server('1.74.0', 'live'), '1.74.0')).toBe(false)
    expect(isStale(server('1.75.0', 'live'), '1.74.0')).toBe(false)
    expect(isStale(server('1.73.0', 'superseded'), '1.74.0')).toBe(false)
  })

  test('versions compare as numbers, and an unreadable one is not called stale', () => {
    expect(compareVersions('1.10.0', '1.9.0')).toBeGreaterThan(0)
    expect(isStale(server('1.9.0', 'live'), '1.10.0')).toBe(true)
    expect(isStale(server(null, 'live'), '1.74.0')).toBe(false)
    expect(isStale(server('1.73.0', 'live'), null)).toBe(false)
  })

  test('the newest running version is the reference the board can use', () => {
    expect(newestVersion([server('1.73.0', 'live'), server('1.74.0', 'live'), server(null, 'live')])).toBe('1.74.0')
    expect(newestVersion([])).toBeNull()
  })
})
