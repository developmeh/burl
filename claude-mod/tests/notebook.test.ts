import { describe, expect, test } from 'claude-code/testing'

import { type Notebook, notebookOf, notebookPath, notebookTail, type NotebookIo, unservedRows, unservedStatus } from '../hooks/notebook'

// A claude process with threads 100 and 101 and the children each lists,
// and each child's environ. A path that is not in `files` cannot be read.
function proc(files: Record<string, string>, tasks: string[] | null = ['100', '101']): NotebookIo {
  return {
    list: async dir => (dir === '/proc/self/task' ? tasks : null),
    read: async path => files[path] ?? null,
  }
}
const environ = (pairs: Record<string, string>) =>
  Object.entries({ PATH: '/usr/bin', HOME: '/home/sam', ...pairs })
    .map(([key, value]) => `${key}=${value}`)
    .join('\0') + '\0'

describe('the notebook the launcher handed off', () => {
  for (const [state, notebook] of [
    ['served', '/home/sam/code/acme-app/project.burl'],
    ['aside', ''],
    ['none', '/home/sam/code/acme-app/project.burl'],
    ['missing', '/home/sam/notes/acme.burl'],
    ['no-burl-mcp', '/home/sam/code/acme-app/project.burl'],
  ] as const) {
    test(`reads ${state} off the launcher's environ`, async () => {
      const io = proc({
        '/proc/self/task/100/children': '7001 ',
        '/proc/self/task/101/children': '7002 7003 ',
        '/proc/7001/environ': environ({}),
        '/proc/7002/environ': environ({ BURL_MOD_NOTEBOOK_STATE: state, BURL_MOD_NOTEBOOK: notebook }),
        '/proc/7003/environ': environ({}),
      })

      expect(await notebookOf(io)).toEqual({ state, notebook, candidates: [] })
    })
  }

  test('reads several, with each candidate on its own line', async () => {
    const io = proc({
      '/proc/self/task/100/children': '7002',
      '/proc/7002/environ': environ({
        BURL_MOD_NOTEBOOK_STATE: 'several',
        BURL_MOD_NOTEBOOK: '/home/sam/repos/burl/burl-light.burl\n/home/sam/repos/burl/burl.burl',
      }),
    })

    expect(await notebookOf(io)).toEqual({
      state: 'several',
      notebook: '',
      candidates: ['/home/sam/repos/burl/burl-light.burl', '/home/sam/repos/burl/burl.burl'],
    })
  })

  test('is null when no child carries the hand-off', async () => {
    const io = proc({
      '/proc/self/task/100/children': '7001',
      '/proc/self/task/101/children': '',
      '/proc/7001/environ': environ({ BURL_MOD_NOTEBOOK_SNAPSHOT: 'served' }),
    })

    expect(await notebookOf(io)).toBeNull()
  })

  test('is null where there is no /proc, as on macOS', async () => {
    expect(await notebookOf(proc({}, null))).toBeNull()
  })

  test('skips a child whose environ cannot be read, and finds the launcher after it', async () => {
    const io = proc({
      '/proc/self/task/100/children': '7001 7002',
      '/proc/7002/environ': environ({ BURL_MOD_NOTEBOOK_STATE: 'served', BURL_MOD_NOTEBOOK: '/n/project.burl' }),
    })

    expect(await notebookOf(io)).toEqual({ state: 'served', notebook: '/n/project.burl', candidates: [] })
  })

  test('reads a state it does not know as no hand-off', async () => {
    const io = proc({
      '/proc/self/task/100/children': '7002',
      '/proc/7002/environ': environ({ BURL_MOD_NOTEBOOK_STATE: 'exploded', BURL_MOD_NOTEBOOK: '/n/project.burl' }),
    })

    expect(await notebookOf(io)).toBeNull()
  })
})

const HOME = '/home/sam'
const served = (notebook: string): Notebook => ({ state: 'served', notebook, candidates: [] })

// REVIEW 1166 item 2: the file's name on the status line, the path from the
// home folder in /burl-work, and nothing at all for a fleet seat (aside).
describe('the notebook named on the surfaces', () => {
  test('the status line ends with the name of the file served', () => {
    expect(notebookTail(served('/home/sam/code/acme-app/project.burl'))).toBe(' | project.burl')
  })

  test('says nothing for a fleet seat, for no hand-off, or for a notebook not served', () => {
    expect(notebookTail({ state: 'aside', notebook: '', candidates: [] })).toBe('')
    expect(notebookTail(null)).toBe('')
    expect(notebookTail({ state: 'none', notebook: '/home/sam/project.burl', candidates: [] })).toBe('')
  })

  test('/burl-work carries the path from the home folder', () => {
    expect(notebookPath(served('/home/sam/code/acme-app/project.burl'), HOME)).toBe('~/code/acme-app/project.burl')
    expect(notebookPath(served('/srv/notes/team.burl'), HOME)).toBe('/srv/notes/team.burl')
    expect(notebookPath(served('/home/samantha/x.burl'), HOME)).toBe('/home/samantha/x.burl')
    expect(notebookPath({ state: 'aside', notebook: '', candidates: [] }, HOME)).toBeNull()
  })
})

// REVIEW 1166 item 3, as status-none.svg, status-several.svg,
// status-missing.svg and status-no-burl-mcp.svg print them.
describe('a session served no notebook', () => {
  test('says why on the status line, for each reason', () => {
    expect(unservedStatus({ state: 'none', notebook: '/home/sam/code/acme-app/project.burl', candidates: [] }, HOME)).toBe(
      'no notebook found; create one with: burl-backend create project.burl',
    )
    expect(
      unservedStatus(
        { state: 'several', notebook: '', candidates: ['/home/sam/code/acme-app/notes.burl', '/home/sam/code/acme-app/old.burl'] },
        HOME,
      ),
    ).toBe('several notebooks in ~/code/acme-app (notes.burl, old.burl); set BURL_NOTEBOOK to choose')
    expect(unservedStatus({ state: 'missing', notebook: '/home/sam/notes/acme.burl', candidates: [] }, HOME)).toBe(
      'BURL_NOTEBOOK names ~/notes/acme.burl, which does not exist',
    )
    expect(unservedStatus({ state: 'no-burl-mcp', notebook: '/home/sam/code/acme-app/project.burl', candidates: [] }, HOME)).toBe(
      'burl-mcp is not installed, so ~/code/acme-app/project.burl is not served',
    )
  })

  test('says nothing when it is served, stands aside, or no hand-off was read', () => {
    expect(unservedStatus(served('/home/sam/project.burl'), HOME)).toBeUndefined()
    expect(unservedStatus({ state: 'aside', notebook: '', candidates: [] }, HOME)).toBeUndefined()
    expect(unservedStatus(null, HOME)).toBeUndefined()
  })

  test('/burl-work says what to do when nothing was found (work-none.svg)', () => {
    expect(unservedRows({ state: 'none', notebook: '/home/sam/code/acme-app/project.burl', candidates: [] }, HOME)).toEqual([
      ['No notebook found from ~/code/acme-app.', 'warn'],
      ['', 'dim'],
      ['Create one there with', 'text'],
      ['  burl-backend create project.burl', 'lane'],
      ['then reconnect plugin:burl:notebook in /mcp,', 'text'],
      ['or restart the session.', 'text'],
      ['', 'dim'],
      ['BURL_NOTEBOOK=<path> picks a notebook', 'dim'],
      ['anywhere else.', 'dim'],
    ])
  })

  test('/burl-work lists the candidates when several were found (work-several.svg)', () => {
    expect(
      unservedRows(
        { state: 'several', notebook: '', candidates: ['/home/sam/code/acme-app/notes.burl', '/home/sam/code/acme-app/old.burl'] },
        HOME,
      ),
    ).toEqual([
      ['Several notebooks in ~/code/acme-app:', 'warn'],
      ['  notes.burl', 'text'],
      ['  old.burl', 'text'],
      ['', 'dim'],
      ['Choose one by starting the session with', 'text'],
      ['  BURL_NOTEBOOK=notes.burl', 'lane'],
      ['or rename it project.burl.', 'text'],
    ])
  })

  // Nobody drew /burl-work for these two, so the pane stays the unbound one.
  test('/burl-work is unchanged for a missing BURL_NOTEBOOK or no burl-mcp', () => {
    expect(unservedRows({ state: 'missing', notebook: '/home/sam/x.burl', candidates: [] }, HOME)).toBeNull()
    expect(unservedRows({ state: 'no-burl-mcp', notebook: '/home/sam/x.burl', candidates: [] }, HOME)).toBeNull()
    expect(unservedRows(served('/home/sam/x.burl'), HOME)).toBeNull()
  })
})

// burl-support's F2: a file without SQLite's header is never served. The
// status line words it as REVIEW 1166 item 3's "missing" line, with "is not
// a burl notebook" for "does not exist"; /burl-work stays the unbound pane,
// as it does for a missing file.
describe('a file that is not a notebook', () => {
  const notNotebook = (notebook: string): Notebook => ({ state: 'not-a-notebook', notebook, candidates: [] })

  test('names BURL_NOTEBOOK when that is where the file came from', () => {
    expect(unservedStatus(notNotebook('/home/sam/notes.txt'), HOME, true)).toBe(
      'BURL_NOTEBOOK names ~/notes.txt, which is not a burl notebook',
    )
  })

  test('names the file alone when the search found it', () => {
    expect(unservedStatus(notNotebook('/home/sam/code/acme-app/project.burl'), HOME, false)).toBe(
      '~/code/acme-app/project.burl is not a burl notebook',
    )
  })

  test('leaves /burl-work as the unbound pane', () => {
    expect(unservedRows(notNotebook('/home/sam/notes.txt'), HOME)).toBeNull()
  })

  test('is read off the launcher\'s hand-off', async () => {
    const io = proc({
      '/proc/self/task/100/children': '7002',
      '/proc/7002/environ': environ({ BURL_MOD_NOTEBOOK_STATE: 'not-a-notebook', BURL_MOD_NOTEBOOK: '/home/sam/notes.txt' }),
    })

    expect(await notebookOf(io)).toEqual(notNotebook('/home/sam/notes.txt'))
  })
})
