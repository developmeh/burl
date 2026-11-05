// The mod's calls to the seat's own burl-mcp, and the one gate they all
// share: the seat's band and status line, and the fleet board in the
// coordinator's seat, read through the same server (gate.ts says why one).

import type { EngineInterface, McpToolResult } from 'claude-code'

import { OneInFlight } from './gate'

// The seat's own burl-mcp, as /mcp names it. The mod reads burl only through
// it (plan 836, Decisions). In this repo's seats that is burl.burl's server
// (NOTE 840); a seat in another repo names its own notebook's server in
// BURL_MCP_SERVER when claude is launched.
export const DEFAULT_SERVER = 'burl-burl'

// Read inside a hook, never in `register`, which has no `$`. A value that is
// blank once trimmed falls back. The name is read at each hook rather than
// pinned: a plugin that could move it, with $.env.set or an env.get hook,
// could as well register a tool.check allow of its own (burl-support, M1).
export async function serverOf($: EngineInterface): Promise<string> {
  const named = (await $.env.get('BURL_MCP_SERVER'))?.trim()

  return named === undefined || named === '' ? DEFAULT_SERVER : named
}

// A tool of `server` as the engine names it to tool.check and tool.call.
export function toolOf(server: string, tool: string): string {
  return `mcp__${server}__${tool}`
}

// The reads the mod makes itself, which its tool.check allows (the last for
// a lane's waits and whether their notes are archived, slice S7), and the
// model's writes after which it reads the count again.
export const READS = ['burl_tree', 'burl_task_list', 'burl_ancestors', 'burl_question_answers', 'burl_note_read'] as const
export const WRITES = ['burl_task_complete', 'burl_task_edit'] as const

// A matcher for `tools` on any server. The server is known only inside a
// hook, so a hook registered with this keeps only the seat's own (isOwnTool).
export function onAnyServer(tools: readonly string[]): RegExp {
  return new RegExp(`^mcp__.+__(?:${tools.join('|')})$`)
}

export function isOwnTool(server: string, name: string, tools: readonly string[]): boolean {
  return tools.some(tool => toolOf(server, tool) === name)
}

export const gate = new OneInFlight()

export type Answer =
  | { ok: true; json: unknown }
  | { ok: false; text: string; isUnreachable?: true }

function textOf(result: McpToolResult): string {
  return result.content
    .map(block => (block.type === 'text' ? block.text : ''))
    .join('')
}

export async function callBurl(
  $: EngineInterface,
  tool: string,
  args: Record<string, unknown>,
): Promise<Answer> {
  // A call the engine refuses (the server not connected yet, or a
  // permission) rejects; it is answered here so no caller is left with a
  // rejection, and a refusal to bind can say the server was not reached
  // rather than that the note is missing.
  let result: McpToolResult
  try {
    result = await $.mcp.call(await serverOf($), tool, args)
  } catch (error) {
    return { ok: false, text: String(error), isUnreachable: true }
  }
  const text = textOf(result)
  if (result.isError) return { ok: false, text }
  try {
    return { ok: true, json: JSON.parse(text) }
  } catch {
    return { ok: false, text: `${tool} answered something that is not JSON: ${text.slice(0, 200)}` }
  }
}

// A read that makes a second call starts it only this long before its
// hook's wait ends or sooner. A call started after the hook returned is put
// to the person as a permission dialog in a seat that asks before tools
// (measured by burl-support, 2026-10-30, with burl_ancestors after a slow
// list), so a late second call is left to the next read instead.
export const CALL_MARGIN_MS = 250

// Whether a further call can still start inside the hook whose wait ends
// at `deadline` (CALL_MARGIN_MS).
export async function isInTime($: EngineInterface, deadline: number) {
  return (await $.clock.now()) < deadline - CALL_MARGIN_MS
}
