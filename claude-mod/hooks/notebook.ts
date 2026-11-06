// Which notebook the mod's own server is serving, or why it serves none, as
// bin/burl-notebook hands it off: it exports BURL_MOD_NOTEBOOK_STATE and
// BURL_MOD_NOTEBOOK before it execs burl-mcp or its stand-in, and Claude
// Code starts it as a child of the claude process (measured on 2.1.312).
// `$.fs` runs in that process, so /proc/self is claude, and the launcher
// is one of the children its threads list. Linux only: with no /proc, as
// on macOS, nothing is read, and the surfaces name no notebook.

import type { EngineInterface } from 'claude-code'

export type NotebookState = 'served' | 'aside' | 'missing' | 'not-a-notebook' | 'several' | 'none' | 'no-burl-mcp'

const STATES: readonly string[] = ['served', 'aside', 'missing', 'not-a-notebook', 'several', 'none', 'no-burl-mcp']

// `notebook` is the path for every state but several, where the
// candidates are listed instead, and aside, where it is empty.
export type Notebook = { state: NotebookState; notebook: string; candidates: string[] }

// The files the reader touches, so a spec can stand in for /proc. Both
// answer null for what cannot be listed or read.
export type NotebookIo = {
  list: (dir: string) => Promise<string[] | null>
  read: (path: string) => Promise<string | null>
}

// Null when no child of this claude process carries the hand-off: a
// session started without this plugin's server, or no /proc.
export async function notebookOf(io: NotebookIo): Promise<Notebook | null> {
  const tasks = await io.list('/proc/self/task')
  if (tasks === null) return null
  for (const task of tasks) {
    const children = (await io.read(`/proc/self/task/${task}/children`)) ?? ''
    for (const pid of children.split(/\s+/).filter(word => /^\d+$/.test(word))) {
      const found = handOffOf((await io.read(`/proc/${pid}/environ`)) ?? '')
      if (found !== null) return found
    }
  }

  return null
}

function handOffOf(environ: string): Notebook | null {
  const pairs = new Map(
    environ
      .split('\0')
      .filter(entry => entry.includes('='))
      .map(entry => [entry.slice(0, entry.indexOf('=')), entry.slice(entry.indexOf('=') + 1)] as const),
  )
  const state = pairs.get('BURL_MOD_NOTEBOOK_STATE')
  if (state === undefined || !STATES.includes(state)) return null
  const value = pairs.get('BURL_MOD_NOTEBOOK') ?? ''
  if (state === 'several') return { state, notebook: '', candidates: value.split('\n').filter(line => line !== '') }

  return { state: state as NotebookState, notebook: value, candidates: [] }
}

// A path as the surfaces print it: `~` for the home folder.
export function tilde(path: string, home: string): string {
  return home !== '' && (path === home || path.startsWith(`${home}/`)) ? `~${path.slice(home.length)}` : path
}

const nameOf = (path: string) => path.slice(path.lastIndexOf('/') + 1)
const folderOf = (path: string) => path.slice(0, path.lastIndexOf('/')) || '/'

// The status line's tail for a notebook being served, its file's name, as
// status-notebook.svg draws it (REVIEW 1166 item 2); nothing otherwise, so
// a fleet seat's line is today's.
export function notebookTail(found: Notebook | null): string {
  return found?.state === 'served' ? ` | ${nameOf(found.notebook)}` : ''
}

// The path /burl-work names under its header (work-notebook.svg); null when
// no notebook is served.
export function notebookPath(found: Notebook | null, home: string): string | null {
  return found?.state === 'served' ? tilde(found.notebook, home) : null
}

// What the status line says when the mod's server serves no notebook, with
// or without a todo note bound (REVIEW 1166 item 3); undefined when it
// serves one, stands aside, or nothing was handed off. `named` is whether
// BURL_NOTEBOOK is set, which is where a file that is not a notebook came
// from when it is.
export function unservedStatus(found: Notebook | null, home: string, named = false): string | undefined {
  switch (found?.state) {
    case 'none':
      return 'no notebook found; create one with: burl-backend create project.burl'
    case 'several': {
      const where = tilde(folderOf(found.candidates[0] ?? ''), home)
      return `several notebooks in ${where} (${found.candidates.map(nameOf).join(', ')}); set BURL_NOTEBOOK to choose`
    }
    case 'missing':
      return `BURL_NOTEBOOK names ${tilde(found.notebook, home)}, which does not exist`
    case 'not-a-notebook':
      return named
        ? `BURL_NOTEBOOK names ${tilde(found.notebook, home)}, which is not a burl notebook`
        : `${tilde(found.notebook, home)} is not a burl notebook`
    case 'no-burl-mcp':
      return `burl-mcp is not installed, so ${tilde(found.notebook, home)} is not served`
    default:
      return undefined
  }
}

export type UnservedTone = 'warn' | 'text' | 'lane' | 'dim'

// The unbound /burl-work's rows for the two reasons work-none.svg and
// work-several.svg draw; null for the rest, whose pane is the unbound one.
export function unservedRows(found: Notebook | null, home: string): [string, UnservedTone][] | null {
  if (found?.state === 'none') {
    return [
      [`No notebook found from ${tilde(folderOf(found.notebook), home)}.`, 'warn'],
      ['', 'dim'],
      ['Create one there with', 'text'],
      ['  burl-backend create project.burl', 'lane'],
      ['then reconnect plugin:burl:notebook in /mcp,', 'text'],
      ['or restart the session.', 'text'],
      ['', 'dim'],
      ['BURL_NOTEBOOK=<path> picks a notebook', 'dim'],
      ['anywhere else.', 'dim'],
    ]
  }
  if (found?.state === 'several') {
    const names = found.candidates.map(nameOf)
    return [
      [`Several notebooks in ${tilde(folderOf(found.candidates[0] ?? ''), home)}:`, 'warn'],
      ...names.map((name): [string, UnservedTone] => [`  ${name}`, 'text']),
      ['', 'dim'],
      ['Choose one by starting the session with', 'text'],
      [`  BURL_NOTEBOOK=${names[0] ?? ''}`, 'lane'],
      ['or rename it project.burl.', 'text'],
    ]
  }

  return null
}

// The hand-off as last read. Each redraw of the status line reads it again
// (unservedStatusOf, notebookTailOf), once a tick, and the panes drawn in
// between use this reading rather than read /proc at every render.
let latest: Notebook | null = null

async function readNotebook($: EngineInterface): Promise<Notebook | null> {
  latest = await notebookOf({
    list: async dir => {
      try {
        return (await $.fs.list(dir)).map(entry => entry.name)
      } catch {
        return null
      }
    },
    read: async path => {
      try {
        return await $.fs.read(path)
      } catch {
        return null
      }
    },
  })

  return latest
}

async function homeOf($: EngineInterface): Promise<string> {
  return (await $.env.get('HOME')) ?? ''
}

export async function unservedStatusOf($: EngineInterface): Promise<string | undefined> {
  const named = ((await $.env.get('BURL_NOTEBOOK')) ?? '').trim() !== ''

  return unservedStatus(await readNotebook($), await homeOf($), named)
}

export async function notebookTailOf($: EngineInterface): Promise<string> {
  return notebookTail(await readNotebook($))
}

export async function notebookPathOf($: EngineInterface): Promise<string | null> {
  return notebookPath(latest, await homeOf($))
}

export async function unservedRowsOf($: EngineInterface): Promise<[string, UnservedTone][] | null> {
  return unservedRows(latest, await homeOf($))
}

// BURL_MCP_SERVER wins over BURL_NOTEBOOK (burl-coordinator's ruling on the
// order), and a session given both says so in its transcript, once per
// process however often the session starts again.
let saidBoth = false

export async function sayIfBothSet($: EngineInterface) {
  const server = (await $.env.get('BURL_MCP_SERVER'))?.trim() ?? ''
  const notebook = (await $.env.get('BURL_NOTEBOOK'))?.trim() ?? ''
  if (saidBoth || server === '' || notebook === '') return
  saidBoth = true
  $.ui.log(`BURL_MCP_SERVER=${server} and BURL_NOTEBOOK=${notebook} are both set: reading through ${server}, and BURL_NOTEBOOK is not used`)
}
