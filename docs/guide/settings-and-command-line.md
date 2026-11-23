# Settings and command line

[Guide](README.md)

Where burl keeps your preferences, what the settings panel offers, how to sign your saves, and what the three command-line programs do. For people who want to change how burl looks or script it.

## Change a setting

Open Settings from F10 > Settings or with Ctrl/Cmd+,. Every change is saved the moment you make it; there is no Apply button. The panel offers font size, theme, text wrap, tab size, autosave interval, save on close, spellcheck, the size above which an attachment is stored as a link, image scale, and two idle-power controls (`Slow when idle`, `Idle fps`). [Configure burl](../how-to/configure-burl.md) lists every preference, its default and its range.

Four rows deserve a mention:

- **Edit theme...** (a menu under the panel) opens a color editor for a custom theme.
- **This file** pins font size, wrap, tab size or theme into the notebook, so it opens that way for everyone. Each of its rows reads `follows you` or `pinned`. It also holds the per-notebook switches for [guidance](ai-assistants.md) and the `changes` chip (see [Remarks and questions](remarks-and-questions.md)).
- **Rows** controls how many entries each section of the [context column](notebooks-and-tree.md#the-parts-of-the-window) shows. You can also right-click a section header to set it.
- **Keep my place** keeps the tree where you left it when an assistant, a merge or a second burl adds, moves or deletes notes: the notes on screen stay put and the selected note stays selected. If that note was deleted, the nearest note left is selected and the footer says so. It starts on. Off, the tree scrolls the selection back into view after every such change.

## Sign your saves

burl can sign every save with an SSH key, so a notebook records which person and machine wrote each line. Identity is off until you turn it on.

In Settings, the identity section has two rows. **This notebook:** says in one line who signs this notebook's saves: "nobody: its writes are not signed", a key's name followed by "(your default)", or a key's name followed by "(key pinned to this notebook only)". **Other notebooks:** names the default key, which every notebook without a key of its own uses. The button on each row, **set up...**, **pin a key...** or **change...**, walks you through making a new Ed25519 key for burl alone (`~/.ssh/burl_ed25519`, with an optional passphrase) or importing one you have, and adding it to `ssh-agent`. A key chosen on **This notebook:** is pinned to this notebook alone, and **unpin**, on the "Back to default:" row, returns it to the default. From then on each save made by burl or `burl-backend` is signed through the agent. burl never reads the private key: it reads the public half, `ssh-keygen` makes a new key, and the agent signs. burl opens `~/.ssh` only in that walkthrough.

<!-- TO BE REVISED with REVIEW 1692's redraw: the red agent lines and the "ssh-add:" row described in this
paragraph move into the pin setup behind a red ! (Paul, 2026-11-23), "refused" becomes "not allowed", and a key with no
passphrase can sign from its file when the agent cannot. The slice that builds the redraw updates this paragraph in the same
commit; delete this comment then. -->

A save is refused, and nothing is written, when no `ssh-agent` is running, when the key is not in the agent, or when the agent does not answer the app within 10 seconds. The footer says which, and that your text is kept. While this notebook signs and the agent cannot, the identity section says so in red too ("ssh-agent is not running: saves are refused.", "ssh-agent does not hold this key: saves are refused.", or "ssh-agent did not answer: saves are refused."), and where `ssh-add` is the fix, an **ssh-add:** row with **Copy command** puts `ssh-add` and the key's path on the clipboard. For an agent that did not answer, look for a passphrase prompt waiting somewhere. Then press Ctrl/Cmd+S to save again. A key with no passphrase is the exception: when ssh-agent is not running or does not hold it, burl signs from the key file instead and the save goes through (an agent that does not answer is not treated as missing, since it may be waiting on a confirmation you set on purpose). A key with a passphrase is never read, so only the agent can sign for it. The router service never signs from a file: it holds no key, and a pairing it receives is accepted with `burl-backend router accept`, run as you.

Who wrote a line shows in the changes view; see [what changed](remarks-and-questions.md#see-what-changed-since-you-last-looked).

## Find the settings file

burl keeps preferences outside every notebook, in one folder per person:

| Platform | Folder |
|---|---|
| Linux | `~/.config/burl` |
| macOS | `~/Library/Application Support/burl` |

If `XDG_CONFIG_HOME` is set, burl uses `$XDG_CONFIG_HOME/burl` on either platform. The folder holds `settings.json`, `device_id`, and, once you use Serve or Pull, `serve_host_key`, `known_hosts` and `recent_hosts`. Locks and crash reports live in the platform's cache and log folders; the [burl-ui manual page](../man/burl-ui.1.scd) lists them with every environment variable burl reads.

A missing or unreadable `settings.json` falls back to defaults. If it isn't valid JSON, burl renames it to `settings.json.bad-` plus the date and time before its next write, so you can copy your edits back. A value burl can't use stays in the file until you change that setting: a word where a number belongs is read as the default, and a number out of range as its nearest limit. A macOS app started from Finder or the Dock does not see shell environment variables, so change settings in the panel there.

## Turn on tracing

Settings > Tracing... sends timing data to an OpenTelemetry collector you name. It is off until you enable it and sends no file paths unless you ask. Each trace names the computer it came from, by its hostname and by the device id burl keeps in its config folder.

## Run burl from a terminal

`burl-ui` opens the app. `burl-ui notes.burl` opens that notebook, creating it with a small demo tree if the file does not exist; with no argument it opens an unsaved notebook that F10 > **Save as...** gives a file. It also accepts a `burl://` link. `burl-ui --version` and `--help` print and exit. See `man burl-ui`.

`burl-mcp notes.burl` is the server an assistant launches; see [AI assistants](ai-assistants.md) and `man burl-mcp`.

`burl-backend` works on a notebook without the window, for scripts. Its commands cover creating a notebook, merging a copy, listing tasks, exporting notes as JSON or a static HTML site, making a snapshot, serving a notebook to another machine and fetching one, and managing guidance. See `man burl-backend` and [Export and sync](export-and-sync.md).

## Coming later

Decorate mode and shader icons are built but switched off in this release.

## Questions this page answers

- Where does burl store my preferences on Linux and macOS?
- How do I change the font size, theme or autosave interval?
- How do I make a notebook open with the same theme for everyone?
- How do I sign my saves with an SSH key?
- How do I open a notebook from a terminal?
- What are `burl-ui`, `burl-mcp` and `burl-backend` for?
- Why do environment variables not work on the macOS app?
