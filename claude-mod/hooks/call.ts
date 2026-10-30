// The mod's calls to the seat's own burl-mcp, and the one gate they all
// share: the seat's band and status line, and the fleet board in the
// coordinator's seat, read through the same server (gate.ts says why one).

import type { EngineInterface, McpToolResult } from 'claude-code'

import { OneInFlight } from './gate'

// The seat's own burl-mcp on burl.burl, as /mcp names it in every seat here
// (NOTE 840). The mod reads burl only through it (plan 836, Decisions).
export const SERVER = 'burl-burl'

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
    result = await $.mcp.call(SERVER, tool, args)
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
