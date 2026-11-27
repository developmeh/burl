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

In Settings, the identity section has two rows. **This notebook:** says in one line who signs this notebook's saves: "nobody: its writes are not signed", a key's name followed by "(your default)", or a key's name followed by "(key pinned to this notebook only)"; when the key file signs rather than ssh-agent, the name is followed by "(key file, no passphrase)". **Other notebooks:** names the default key, which every notebook without a key of its own uses. The button on each row, **set up...**, **pin a key...** or **change...**, walks you through making a new Ed25519 key for burl alone (`~/.ssh/burl_ed25519`, with an optional passphrase) or importing one you have, and putting it in `ssh-agent` if it has a passphrase. A key chosen on **This notebook:** is pinned to this notebook alone, and **unpin**, on the "Back to default:" row, returns it to the default. From then on each save made by burl or `burl-backend` is signed through the agent, or from the key file when the key has no passphrase. In the walkthrough, each key says what signs for it: "signs from the key file: no passphrase, no ssh-agent needed", or "has a passphrase: needs ssh-agent" and whether the agent is running. burl reads a private key only for that, and only a key with no passphrase. burl opens `~/.ssh` only in that walkthrough.

A save is not allowed, and nothing is written, when the key has a passphrase and no `ssh-agent` is running, when the key is not in the agent, or when the agent does not answer the app within 10 seconds. The footer says which, and that your text is kept. While this notebook's key or the default key cannot sign, a red **!** sits between the label and the button of each row it affects. Rest the pointer on it for what is not allowed and why, and the command that fixes it; click it to copy `ssh-add` and the key's path to the clipboard. For an agent that did not answer there is no command: click the **!** to open the key step, and look for a passphrase prompt waiting somewhere. In that step, the key you picked says the same, with a **Copy command** button. Then press Ctrl/Cmd+S to save again. A key with no passphrase is the exception: when ssh-agent is not running or does not hold it, burl signs from the key file instead and the save goes through (an agent that does not answer is not treated as missing, since it may be waiting on a confirmation you set on purpose). A key with a passphrase is never read, so only the agent can sign for it. The router service never signs from a file: it holds no key, and a pairing it receives is accepted with `burl-backend router accept`, run as you.

Who wrote a line shows in the changes view; see [what changed](remarks-and-questions.md#see-what-changed-since-you-last-looked).

## Link your machines, and end one's key

While this notebook signs, the identity section has a third row, **Machines: N linked**, and its **manage...** button opens the Identity dialog. The dialog lists each machine linked with this one, and **Link a machine...** lists the computers that have written to this notebook. Link one only if its five words match the words that computer shows under This machine. A link counts once the notebook holds both machines' signatures, and from then on a signed write from the linked machine reads as yours.

To end a machine's key, say for a laptop you lost, press **Revoke...** on its row in the Identity dialog. A machine that has signed only one half of the link has no such button. A box asks "Revoke <machine>'s key?" and says what follows: this machine signs a record that the key is ended, and every machine that reads the notebook then stops counting that machine's writes as yours, old and new, and refuses its sync. **Revoke key** signs through `ssh-agent`, or from the key file when it has no passphrase. If signing is not allowed (no agent, the key not in it, a locked key, or the file busy), the box stays open and says why, and the same button tries again. **Cancel** and Escape close the box and nothing else.

The row then disappears and **Machines: N linked** counts one fewer. Ending a key cannot be undone, and that key cannot be linked again, so the machine needs a new key to come back. The record is stored in the notebook, so it travels with every copy and takes effect on a copy whenever one carrying it arrives. Until then that copy still reads the key as linked. Any machine linked with the one you end can end it, and every copy honors it. If two linked machines end each other, both keys read as ended.

On the machine whose key was ended, its own key in the dialog reads "ended" in red with a line naming who ended it, no machines are listed, and **Link a machine...** is off. It still reads its own lines as its own.

A machine that is stolen but still linked can end a good machine's key as well, and nothing in the notebook marks the ending as the thief's. So press **Revoke...** on the stolen machine's row from a machine you trust first, then give each machine whose key was ended a new key. A burl older than v1.80.0 does not know this record, and still reads an ended key as linked.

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

## Decorate a window

F10 > Decorate, the row after Settings, enters Decorate mode, which binds one of a notebook's shaders to a part of the window. Point at a part of the window to name it, click to pick it, and choose a shader to bind. Esc leaves.

A notebook with no shaders of its own still has something to choose. The bind panel lists burl's starter shaders under the label STARTERS, each with a few words on how it looks (today one, `drift`, a slow wandering line with grain). Bind on a starter copies it into the notebook under its own name and binds it; from then on it is an ordinary shader of that notebook, and you can edit it. Once a notebook has any shader the starters are no longer listed. Copying a starter does not trust the notebook: the strip below appears, and Enable shaders has to be pressed before the shader draws.

A notebook that carries shaders you have not trusted shows a strip at the bottom of the window: they are code from whoever made it, and they run on your GPU. Enable shaders trusts that notebook; Not now hides the strip for the session.

## Questions this page answers

- Where does burl store my preferences on Linux and macOS?
- How do I change the font size, theme or autosave interval?
- How do I make a notebook open with the same theme for everyone?
- How do I sign my saves with an SSH key?
- How do I open a notebook from a terminal?
- What are `burl-ui`, `burl-mcp` and `burl-backend` for?
- Why do environment variables not work on the macOS app?
- Where is Decorate mode?
- What is the strip about shaders at the bottom of the window?
