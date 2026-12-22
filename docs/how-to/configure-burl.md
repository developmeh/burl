# How to configure burl

Where your preferences live, what's in them, and the traps in reaching
them from outside the settings panel.

## Where it lives

burl-ui keeps one preferences file, outside every `.burl`:

    ~/.config/burl/settings.json

on Linux, or `$XDG_CONFIG_HOME/burl/settings.json` if you've set that. On
macOS it is `~/Library/Application Support/burl/settings.json`, and
`$XDG_CONFIG_HOME` wins there too. Below, `~/.config/burl/` means that
directory on either system.
It is deliberately **not** stored in the database you have open. Font
size, theme, autosave interval and the rest describe the person sitting
at the keyboard, not the notebook — two people opening the same shared
`.burl` should not fight over one's font size, and the same person's two
databases should not disagree about how big the window is.

Every write to a preference — moving the font-size spinner, ticking a
checkbox, picking a theme — lands on disk immediately. There is no
"Apply" or "Save" step and nothing to lose by closing burl without one.

A write changes only the keys that changed: the preference you set, or
what burl records for itself, such as the window size and the recent
list. Every other key keeps its value, including keys this burl doesn't
know, such as ones a newer burl wrote. The file is rewritten as compact
JSON in its own key order, so a hand-edited file loses its indentation
the first time a key changes. Opening the settings panel and closing it
without changing anything writes nothing.

A value burl can't use stays in the file as you wrote it until you change
that preference. A value of the wrong type, such as
`"show_note_ids": "yes"`, is read as the default. A number outside the
range in the table below is read as the nearest end of it: an
`image_scale_percent` of 150 shows as 100. Every other preference in the
file still loads.

A missing file (first run), or one that isn't a JSON object, falls back
to defaults rather than refuse to start. A file with a stray comma from
a hand edit is one of these, and burl keeps its text: before its next
write it renames the file to `settings.json.bad-` plus the date and time,
such as `settings.json.bad-20261030-170211`, then writes a fresh
`settings.json` beside it. Copy your edits back from the `.bad` file. A
line on stderr names it, and an earlier `.bad` file is never written
over. When `settings.json` is a symlink, the file it points to is the one
renamed, and the link points at the fresh file. When the folder can't be
written, the file can't be renamed, so burl leaves it as it is and your
change holds until burl closes.

## The rest of the directory

`~/.config/burl/` holds more than the one file, and it does not all
answer to the same override:

| file | written | what it is |
|---|---|---|
| `settings.json` | always | the preferences below |
| `device_id` | always | this machine's stable identity, used where a decision needs to tell one writer from another |
| `shader_trust.json` | always | which `.burl` files you've agreed to run embedded shaders from (see below) |
| `serve_host_key` | first serve, from the Serve panel's **Start** or `burl-backend serve` | this host's older key; only its fingerprint is still used, in the announcement, for the lists of burls that have not updated |
| `serve_host_key_ed25519` | first serve, as `serve_host_key` | this host's key pair; its `v2:` fingerprint is the one burl shows |
| `serve_host_statement_...` | **Sign this computer's key**, `burl-backend sign-key`, `burl-backend router sign-key`, or an accepted pairing | one owner key's signed statement that this host's key pair is its own, one file per owner key |
| `known_hosts` | first successful `fetch`/`pull`/`rehydrate` | the fingerprints you've pinned, one per host you've fetched from |
| `known_host_keys` | the first fetch, pull or sync from a host that offers a key pair | the key pair each pinned host offered, beside its `known_hosts` line, and the owner key that vouches for it |
| `recent_hosts` | each finished fetch or pull | the hosts you've pulled from, one line each with its port, the time of the pull and its name; the Serve panel's "On this network" list tries each one |
| `router.json` | the first time a notebook is attached to the router, or the LAN choice is saved | the notebooks the router serves (their paths and names) and whether it listens on the LAN; the router window and `burl-backend router` write it. Notebooks are never touched by it |

`serve_host_key`, `serve_host_key_ed25519`, `serve_host_statement_...`,
`known_hosts`, `known_host_keys` and `recent_hosts` don't exist on a
machine that has never served or fetched over the network — they're
created on first use, not present by default.
Delete `recent_hosts` to make the list forget the hosts you've pulled
from.

## What serving on the network announces

When burl serves on an address other machines can reach, it announces
itself with mDNS, the way printers are found on a network. Other
machines then show it in their Serve panel's "On this network" list.
That happens in two cases: the Serve panel's "Allow connections from
other devices on this network (LAN)" box is ticked when you press
**Start**, or `burl-backend serve` runs with a `--bind` address that is
not loopback (127.0.0.1, this machine only). Anyone on the same local
network can then see:

- the notebook's file name and this machine's host name, as
  "notes on nixos";
- the address and port it serves on;
- the fingerprint of this machine's `serve_host_key_ed25519`, and of its
  `serve_host_key` for burls that have not updated.

The announcement never carries the notes or the code. Routers do not
forward it, and burl answers a question for it only from a machine on
a network this one is directly attached to: a machine across a router
or over a VPN gets no answer. A virtual LAN such as ZeroTier counts as
directly attached, and a router that relays mDNS between networks
passes on questions from every network it relays.

When burl serves on every address (the LAN box, or `--bind=0.0.0.0`)
and this machine's address changes, as when a laptop joins another Wi-Fi
network or a dock, burl announces the new address within about 5
seconds, and open lists elsewhere show the host at it. While this
machine has no network at all, burl announces nothing, and starts again
when a network returns.

When serving stops, burl sends a goodbye, and an open "On this network"
list on another machine drops this host about a second later. A list
on a machine that has pulled from this one before keeps it as a recent
host instead.
Serving stops with the panel's **Stop**, when burl-ui opens another
notebook or quits, and with Ctrl-C or SIGTERM to `burl-backend serve`.
Without a goodbye, as after a crash, a list marks the host "not
answering" within about 40 seconds.

To serve without announcing, serve on loopback: leave the LAN box
unticked, or give `burl-backend serve` no `--bind`. No option serves on
the network without announcing. On a shared or public network, serve on
loopback only: the page in a browser is not encrypted, and the
announcement names the notebook to everyone there.

## Every preference, as it actually behaves

| key | default | range / options | what it does |
|---|---|---|---|
| `font_size` | 18 | 10–20 | body and tree text size |
| `autosave_interval_seconds` | 30 | 5–600 | how long continuous editing may run before `Database#save` runs anyway. `#save` rebuilds the whole lean tail (ADR-0011) — it's O(every note), not O(what changed), which is why the floor is 5s rather than 1s |
| `save_on_close` | true | bool | whether quitting runs a full `#save` for a database with unsaved changes. **Does not gate the edit itself** — the in-memory body always lands in SQLite via a single `UPDATE` on the way out; turning this off costs the *derived* tail's freshness, not any note's text |
| `wrap_at` | `"window"` | `window`, `60`, `80`, `100` | where the body pane wraps: the pane's own width, or a fixed column count |
| `theme` | `"burl"` | `burl`, `solarized-light`, `one-light`, `custom` | which palette the text draws in. `custom` is a real, persistent fourth scheme — editing it (via the theme editor) is the only way back to your own colors after trying one of the other three |
| `fill_columns` | 72 | 20–200 | the reflow width for hard-wrap (ticket #229's fill command), independent of `wrap_at` |
| `attachment_link_threshold_mb` | 50 | 1–64 | attachments above this size are stored as a link rather than embedded |
| `tab_size` | 4 | 1–8 | how wide a tab renders |
| `image_scale_percent` | 100 | 10–100 | inline image display scale |
| `spellcheck` | true | bool | whether the spellcheck layer runs (ADR-0022) |
| `keep_place` | true | bool | **"Keep my place" in the panel.** The tree keeps your scroll position and open folders when another writer adds, moves or deletes notes. Off, the tree always scrolls the selection back into view |
| `composite_frames` | true | bool | **"Slow when idle" in the panel.** Whether a window with nothing new to show stops drawing until something changes. Off, it draws every frame at 60 fps — see the trap below |
| `idle_fps` | 15 | 1–60 | the frame rate while idle. Does nothing while `composite_frames` is off |
| `ground_contrast` | `"4.5"` | `off`, `3`, `4.5`, `7` | **"Text contrast" in the panel.** How far text over a ground changes color to stay readable: each line darkens, or turns light, until it keeps this ratio against the ground behind it, and the ground is drawn as its shader wrote it. Done tasks and comments stay quieter than body text. `off` leaves text in its own colors. A file can pin it, as it pins `font_size` |
| `show_note_ids` | false | bool | whether each tree row shows its note id at the right end. Not in the settings panel: the menu's *Show > Show note ids* and Ctrl/Cmd+J toggle it |
| `custom_theme` / `custom_theme_parent` | — | — | the `custom` scheme's seventeen hex colors (a file holding the older sixteen still loads), and which shipped scheme it was forked from, for attribution |
| `custom_theme_burl01` / `custom_theme_burl02` | unset | `#rrggbb` | the `custom` scheme's chrome dark ink and error ink, which are not among the seventeen colors. Unset until the theme editor chooses them |
| `recent_paths` | — | — | the *Open recent* list; entries that no longer exist on disk are filtered out when read, not deleted from the file |
| `window_width` / `window_height` | 1440×900 | ≥500×300 | the window's last non-maximized size — see below. Absent from the file until a window has been seen at a size |
| `window_maximized` | unset (read as false) | bool | whether the window was maximized when burl last closed. The size above stays the restored size |
| `context_pane_width` | 220 | 170–700 | the width in pixels of the CONTEXT column, written when you drag its edge. A narrow window can grant less than the stored width |
| `context_side` | `context` | `context`, `history` | which side the CONTEXT column shows, written when you click CONTEXT or HISTORY in its header. HISTORY lists the selected note's changes, newest first |
| `history_with_children` | `true` | `true`, `false` | whether HISTORY lists the changes of the notes under the selected one too, written when you click "with the notes under it". With it on, a deleted child is listed under its old parent |
| `context_section_rows` | `{}` | region id → 1–200, or 0 for all | how many rows each bounded CONTEXT section shows, keyed by region id such as `context.backlinks`. A section with no entry shows 5; its header's right-click menu offers 5, 10, 20 and all |
| `svg_origins` | `{}` | — | for each SVG attached from this machine, the folder it came from, so the CONTEXT column's "copy its pictures" row can find the files again. Keyed by notebook path, note id and file name; meaningful on this machine only |
| `key_overrides` | absent | — | your own key bindings: each entry is `"<mode>:<chord>"` and the action it runs, and an empty action unbinds the chord in that mode. Absent until you change a key |
| `updates_windows` | `{}` | — | the tab last chosen in the Updates view, per notebook path. Kept here and not in the notebook, because it records what you last looked at on this machine |
| `tracing_enabled` | false | bool | whether burl sends traces to a collector. It still needs an endpoint. Set from the settings panel's *Tracing...* entry |
| `tracing_endpoint` | `""` | a URL | the collector's OTLP/HTTP address, such as `http://lenovo-server:4318` |
| `tracing_ca_file` | `""` | a path | a CA certificate for the collector. A leading `~` is expanded |
| `wire_gzip` | false | bool | whether this machine asks a host to gzip the snapshot it pulls (`fetch`, `pull`, the Serve panel's Pull). The phone always asks. Gzip saves about 42% of the bytes (a 480 MB notebook, measured) and costs the host about 60 MB/s of CPU, so it wins on a link slower than about 55 MB/s and loses on gigabit. No settings-panel row: edit the file |

## The trap: "Slow when idle" and "Idle fps" write different keys

Read the panel by what each control **writes**, not by what its label
suggests. **"Slow when idle" writes `composite_frames`; "Idle fps" is the
separate spinner below it and writes `idle_fps`.** Turning "Slow when
idle" off makes the window draw every frame at 60 fps — the idle-fps
number then does nothing, because the window is never idle.

This has cost real debugging time on this project: with the source open,
reasoning from the label alone leads to a confident, wrong conclusion
about what a given checkbox does. If you're changing one of these two
values and the effect doesn't match what you expected, check which key
you actually wrote.

## Window size (#331)

burl remembers the window's size — **only its size, deliberately not its
position** — across sessions, in `window_width`/`window_height`. A
maximized window records the size it would restore to, not the
maximized dimensions, so un-maximizing doesn't hand you back something
huge. A stored size is clamped to the current display with a 500×300
floor on the way back in, so a size recorded on a bigger monitor degrades
sensibly on a smaller one rather than opening off-screen.

The same clamp is what makes the 1440×900 default safe on a small screen
(#461): a first run asks for 1440×900 and gets the display's own size
where the display is smaller, so the default does not have to be sized
for the narrowest laptop anybody might open burl on.

The settings panel itself scrolls now (#330) — it grew past what fits in
burl's 500×300 minimum window some time ago.

## Environment variable overrides

The four variables in the table below override a `settings.json` key.
They exist mostly for the test harness and for driving burl from a
script, and they do not behave alike. `BURL_TRACE`, `BURL_TRACE_ENDPOINT`
and `BURL_TRACE_CA_FILE` override the three tracing keys too. burl-ui reads more variables than
these: the ENVIRONMENT section of `burl-ui(1)`
(`docs/man/burl-ui.1.scd`) lists every one, including the fonts, the
dictionary, tracing and the XDG directories.

| variable | shape | behavior |
|---|---|---|
| `BURL_UI_SETTINGS` | a path | overrides where `settings.json` alone is read from and written to. **It does not touch `device_id`, `shader_trust.json`, `serve_host_key`, `serve_host_key_ed25519`, `serve_host_statement_...`, `known_hosts`, `known_host_keys` or `recent_hosts`** — those still resolve under the real `~/.config/burl/`. A test or script that needs full isolation must set `XDG_CONFIG_HOME` instead, or it will read and write your real device id and (once it touches the network) write a real host key into your real home directory |
| `BURL_UI_COMPOSITE` | `0`/`1`/unset | overrides `composite_frames` **in both directions**: `1` forces "Slow when idle" on, `0` forces it off, unset reads the file. `=0` is the way to rule it out when a frame looks stale |
| `BURL_UI_IDLE_FPS` | a number | overrides `idle_fps` as a value — the number given wins over the file, clamped to at least 1 |
| `BURL_UI_WINDOW` | `WIDTHxHEIGHT`, or present-but-empty | gates on **presence, not value**. Setting it at all — even to `""` — switches off the *entire* stored-window-size path, both reading and writing #331's remembered size. The render harness sets it on every scenario for exactly this reason — since #460 to an explicit `800x450` rather than to the empty string: a stored size must never leak into a golden. A person who sets this is silently opting out of "reopen at the size I left it" |

## macOS: settings.json is the only way in

None of the above reach a macOS `.app` launched from Finder, the Dock, or
Spotlight. That launch path inherits **launchd's** environment, not a
shell's, and the bundle sets no `LSEnvironment` — so `export
BURL_UI_COMPOSITE=1` in a shell profile never reaches it (#326). This is
why the settings panel, not an environment variable, is the supported way
to change any of the above on macOS: `settings.json` is reachable however
the app was launched, and an environment variable is not.

## Shaders

A notebook can carry shaders: small programs that draw its icons. burl decides about each shader on its own. A shader draws without asking when someone whose shaders count here signed its exact code: you, one of your linked machines, or a person you trust at *trusted* in Settings > Identity. A shader you saved in burl with identity on is signed by your machine. A shader from anyone else, including your own agents, waits for you. When a notebook has shaders that wait, a strip at the bottom of the window names who changed them, when a signature shows who did, and offers **Enable shaders** or **Not now**. **Enable shaders** allows those shaders' exact code for that file, in `shader_trust.json`; if someone changes one later, only that one waits again. The settings panel shows the same state on its shaders row: `No shaders in this file`, `N shaders, not enabled`, `N shaders, 3 enabled` (with who changed the rest), `N shaders, enabled` (with who signed them, when one person did) or `N shaders, turned off`. **Enable** there does what the strip's button does, with the line "Code from the file's maker; it runs on your GPU." under it. **Turn off** stops every shader in the file, whoever signed it, until you press Enable. If burl closes while it is drawing a shader for the first time, that shader stays off the next time you open the file, and the strip says which one, with **Turn it on** and **OK**.
