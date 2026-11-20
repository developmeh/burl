// The burl-mcp servers a session is running, and which are stale (the
// fleet board's MCP marker, proposed in a REVIEW; nothing here draws).
//
// This is the TypeScript form of claude-skill/scripts/fleet-lib.sh's
// `fleet_mcp_marked`, and it must classify the same way. The two cannot share
// code, so both are pinned to ONE answer: tests/fixtures/mcp-rows.ts holds the
// rows a fixed world must produce, tests/mcp.test.ts builds that world here, and
// claude-skill/selftest/fleet-mcp-parity.selftest.sh builds it there and compares
// against the same text.
//
// The rules, each measured on the live fleet (2026-11-20):
//   - A session's servers are its children. `/proc/<pid>/task/<pid>/children`
//     lists them.
//   - The binary is read off the first `.../bin/burl-mcp` mapping in
//     `/proc/<pid>/maps`. Not `cmdline`: a 1.74.0 server's argv[0] is
//     ~/.nix-profile/bin/burl-mcp while its binary is the store path, and a
//     server a Reconnect left behind shows the store path as argv[0].
//   - A server is the burl mod's own (`kind: 'mod'`) when
//     BURL_MOD_NOTEBOOK is in its environment, and never by path or argv: a mod
//     server can run ~/.nix-profile/bin/burl-mcp with exactly a burl-burl
//     server's argv. A mod server is never superseded.
//   - A Reconnect leaves the old server running beside the new one. Of a
//     session's other servers on one notebook, the newest by field 22 of
//     `/proc/<pid>/stat` is `live` and the rest `superseded`. That is an
//     inference from start times, not a read of which one the session talks
//     to. Never a /proc directory's mtime, which is not when the process
//     started.

import type { SeatIo } from './seats'
import { startTimeOf } from './seats'

export type McpServer = {
  pid: number
  // The store path of the binary it runs, or null when no mapping names one.
  binary: string | null
  // From the store directory's name (`<hash>-burl-mcp-<version>`); the binary
  // is never run to learn it.
  version: string | null
  notebook: string | null
  startedAt: string
  kind: 'mod' | 'srv'
  role: 'live' | 'superseded' | 'mod'
}

export function parseChildren(text: string | null): number[] {
  if (text === null) return []

  return text
    .split(/\s+/)
    .filter(word => /^\d+$/.test(word))
    .map(Number)
}

// The first mapping of a `.../bin/burl-mcp` file in a `maps` listing.
export function binaryOfMaps(maps: string | null): string | null {
  if (maps === null) return null
  for (const line of maps.split('\n')) {
    const path = line.trim().split(/\s+/).pop() ?? ''
    if (/\/bin\/burl-mcp$/.test(path)) return path
  }

  return null
}

export function versionOfBinary(binary: string | null): string | null {
  if (binary === null) return null
  const match = /\/[a-z0-9]*-burl-mcp-([^/]+)\/bin\/burl-mcp$/.exec(binary)

  return match === null ? null : match[1]
}

// Argument 1 of a NUL-separated `cmdline`: the notebook the server serves.
export function notebookOf(cmdline: string | null): string | null {
  if (cmdline === null) return null
  const arg = cmdline.split('\0')[1]

  return arg === undefined || arg === '' ? null : arg
}

export const isModServer = (environ: string | null) =>
  environ !== null && environ.split('\0').some(pair => pair.startsWith('BURL_MOD_NOTEBOOK='))

// Roles by notebook, newest start time first. Start times are compared as
// numbers: they are clock ticks since boot.
export function markRoles(servers: readonly Omit<McpServer, 'role'>[]): McpServer[] {
  const newest = new Map<string, number>()
  for (const server of servers) {
    if (server.kind === 'mod') continue
    const key = server.notebook ?? ''
    const started = Number(server.startedAt)
    if (!newest.has(key) || started > (newest.get(key) as number)) newest.set(key, started)
  }

  return servers.map(server => ({
    ...server,
    role:
      server.kind === 'mod'
        ? 'mod'
        : Number(server.startedAt) === newest.get(server.notebook ?? '')
          ? 'live'
          : 'superseded',
  }))
}

export async function readMcpServers(io: SeatIo, sessionPid: number): Promise<McpServer[]> {
  const found: Omit<McpServer, 'role'>[] = []
  const children = parseChildren(await io.read(`/proc/${sessionPid}/task/${sessionPid}/children`))
  for (const pid of children) {
    const binary = binaryOfMaps(await io.read(`/proc/${pid}/maps`))
    if (binary === null) continue
    const stat = await io.read(`/proc/${pid}/stat`)
    found.push({
      pid,
      binary,
      version: versionOfBinary(binary),
      notebook: notebookOf(await io.read(`/proc/${pid}/cmdline`)),
      startedAt: (stat === null ? null : startTimeOf(stat)) ?? '0',
      kind: isModServer(await io.read(`/proc/${pid}/environ`)) ? 'mod' : 'srv',
    })
  }

  return markRoles(found)
}

// Dotted versions compared as numbers: `1.10.0` is newer than `1.9.0`. Null
// when either is not dotted numbers.
export function compareVersions(a: string | null, b: string | null): number | null {
  const parts = (v: string | null) => (v !== null && /^\d+(\.\d+)*$/.test(v) ? v.split('.').map(Number) : null)
  const x = parts(a)
  const y = parts(b)
  if (x === null || y === null) return null
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const d = (x[i] ?? 0) - (y[i] ?? 0)
    if (d !== 0) return d
  }

  return 0
}

// A live or mod server older than `reference` is stale. A superseded server is
// never counted: it is not the one to reconnect. The mod cannot follow the
// symlink to the INSTALLED binary (its fs has no readlink), so the caller says
// what to compare against; the board's natural choice is the newest version any
// fleet session is running, and that has a blind spot, named in the REVIEW: after
// an upgrade nobody has restarted onto, nothing reads stale.
export function isStale(server: McpServer, reference: string | null): boolean {
  if (server.role === 'superseded') return false
  const order = compareVersions(server.version, reference)

  return order !== null && order < 0
}

// The newest version among the servers given.
export function newestVersion(servers: readonly McpServer[]): string | null {
  let best: string | null = null
  for (const server of servers) {
    if (server.version === null) continue
    if (best === null || (compareVersions(server.version, best) ?? 0) > 0) best = server.version
  }

  return best
}
