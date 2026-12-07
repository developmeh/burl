# burl

burl is a desktop notebook for Linux and macOS. It keeps a tree of notes in a single `.burl` file, and every note is both a folder that can hold other notes and a document with its own text. Notes link to each other, carry attachments, hold tasks, and export to HTML. It is a personal free software successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html).

![burl: the tree of notes on the left, a note open on the right](docs/guide/img/burl.png)

## Quick start

Linux:

    curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | sh

macOS (Apple Silicon, through Nix):

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#install-macos-app'

Then `burl-ui notes.burl` opens that notebook, or creates it. [Install](#install) has the details.

## Install

### Linux

The installer fetches the latest signed release, checks it, and installs it for your user (or under `/usr/local` when that is writable). It needs x86_64 and glibc 2.39 or newer.

    curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | sh

Run it again to upgrade. `sh install.sh --uninstall` removes exactly what it installed and leaves your notebooks alone. It also puts **burl** and **burl router** (the window for serving several notebooks, see [Export, copies and sync](docs/guide/export-and-sync.md)) in your applications menu.

### With Nix (Linux and macOS)

Nix installs burl on x86_64 and aarch64 Linux and on Apple Silicon Macs. It needs flakes enabled (`experimental-features = nix-command flakes`). Try burl without installing it:

    nix run git+https://git.sr.ht/~ninjapanzer/burl

Keep it:

    nix profile install git+https://git.sr.ht/~ninjapanzer/burl

This puts `burl` on your `PATH`, and with it `burl-backend`, the command-line tool that reads and writes notebooks and runs the router service (`burl-backend router`). On Linux it also adds `burl-router`, the router window. `burl-mcp`, for AI assistants, is a separate package.

If you installed `burl-backend` on its own before it came with burl, `nix profile upgrade` stops with a conflict over `bin/burl-backend`. Run `nix profile remove burl-backend` and upgrade again. A home-manager `home.packages` list can name both packages.

On Linux, run `burl-register-desktop` once afterwards. It makes `.burl` files and `burl://` links open in burl, and puts **burl** and **burl router** in your applications menu. To put only the router window there, without `nix profile install`, run `nix run 'git+https://git.sr.ht/~ninjapanzer/burl#install-router'`.

After `nix profile upgrade`, a new application entry may not appear in your desktop's panel until you log out and back in, or restart the panel (on Budgie, `budgie-panel --replace`).

To pin a release, add `?ref=refs/tags/` and the tag. The full `refs/tags/` is required, and zsh needs the URL quoted:

    nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl?ref=refs/tags/v1.64.2'

`install.sh` also notices Nix. When you run it at a terminal, it asks whether to install with `nix profile install` or to unpack the release tarball it normally installs; the tarball is the default. With no terminal to ask on, as when piped into `sh`, it installs the tarball. Three settings skip the question:

- `BURL_INSTALL=nix` installs with Nix.
- `BURL_INSTALL=tarball` installs the tarball.
- `BURL_NO_NIX=1` stops it looking for Nix.

To remove a burl that `nix profile install` put in your profile, run `nix profile remove burl`. When `install.sh` did the install, `sh ~/.local/lib/burl/install.sh --uninstall` asks you first, then runs that command.

**Binary cache.** burl's cache, `https://burl.cachix.org`, holds builds of burl and of Crystal. Crystal is the language burl is written in, and Nix needs its compiler to build burl. With the cache, Nix downloads both; without it, Nix compiles both, which is slow. Nix uses a cache only after you tell it to trust that one. When the installer finds Nix it prints these two lines and changes nothing itself:

    extra-substituters = https://burl.cachix.org
    extra-trusted-public-keys = burl.cachix.org-1:ewYCyu4A3UHWdalT3iTl0/9cfXQsu6sb36I9WqCYXUg=

To add them yourself, first find out who runs Nix: run `ls -ld /nix/store` and read the owner. If you own `/nix/store`, Nix runs as you: add the two lines, one per line, to `~/.config/nix/nix.conf`, creating the file if it is not there. If root owns `/nix/store`, a daemon (a background service run by root) runs Nix: an administrator adds them to `/etc/nix/nix.conf` and runs `sudo systemctl restart nix-daemon`. On NixOS the file is generated, so put the same two settings in your configuration and run `sudo nixos-rebuild switch`:

    nix.settings = {
      extra-substituters = [ "https://burl.cachix.org" ];
      extra-trusted-public-keys = [
        "burl.cachix.org-1:ewYCyu4A3UHWdalT3iTl0/9cfXQsu6sb36I9WqCYXUg="
      ];
    };

Delete those lines to stop using the cache. Uninstalling burl leaves them in place.

### macOS

Apple Silicon only. There are two ways to install.

**The release zip.** A release's page, under the repository's [tags](https://git.sr.ht/~ninjapanzer/burl/refs), has `burl-<version>-macos-arm64.zip`. Download it, unzip it, and drag `burl.app` into Applications. The app needs neither Nix nor Homebrew. The zip is attached by hand after a release is tagged, so the newest release may not have one yet; take the newest that does. Newer zips also hold a second app, `burl router.app`, which serves your notebooks to a phone from the menu bar; `INSTALL.txt` says how to install it.

The app is not signed by an Apple developer ID, so macOS asks you to confirm it the first time. Open it with right-click > **Open**, then **Open** again in the dialog. On macOS 15 and newer that dialog has no Open button: open the app once, then go to System Settings > Privacy & Security and click **Open Anyway** next to burl. `INSTALL.txt` in the zip covers upgrading and uninstalling.

**Nix.** After `nix profile install`, put `burl.app` in Applications:

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#install-macos-app'

Clicking a `burl://` link opens burl. To use burl from an AI assistant, install `burl-mcp`; see [AI assistants](docs/guide/ai-assistants.md).

## Your first notebook

    burl-ui notes.burl

opens `notes.burl`, or creates it with a small example tree if it does not exist. `burl-ui` is the app; `burl` is a shorter name for the same command. With no argument, burl opens an unsaved notebook; press F10 and choose **Save as...** to give it a file. Ctrl/Cmd+O opens another notebook and Ctrl/Cmd+N starts a new one. [Notebooks and the note tree](docs/guide/notebooks-and-tree.md#the-parts-of-the-window) names the parts of the window.

## Essential shortcuts

Ctrl/Cmd means Cmd on macOS and Ctrl elsewhere. Keys depend on where focus is; F10, then Help, shows the full list, which is also in [Keyboard](docs/guide/keyboard.md).

| Keys | What it does |
|------|--------------|
| F10 | Open the menu |
| Ctrl/Cmd+S | Save now |
| Ctrl/Cmd+Q | Quit |
| Escape | Step back: close the dialog, panel or editor in front |
| Up, Down | Select the previous or next note |
| Left, Right | Collapse or expand the selected note |
| Enter | Add a note after the selected one and name it |
| Shift+Enter | Add a note inside the selected one |
| F2 | Rename the selected note |
| Delete, Backspace | Delete the selected note |
| Tab, Shift+Tab | Indent or outdent the selected note |
| Alt+Up, Alt+Down | Move the selected note among its siblings |

| Keys | What it does |
|------|--------------|
| Ctrl/Cmd+E | Edit the selected note's body |
| Ctrl/Cmd+Z, Ctrl/Cmd+Shift+Z | Undo, redo (Ctrl/Cmd+Y also redoes) |
| Ctrl/Cmd+F | Find in note: search the open note |
| Ctrl/Cmd+G | Find a note by title, `#28` by number, `:28` by line |
| Ctrl/Cmd+Shift+F | Search every note |
| `[[` | In the body, open a list of notes to link to |
| Ctrl/Cmd+Enter | In the body, follow the link under the caret |
| Alt+Left | Go back to the note you followed a link from |
| Ctrl/Cmd+O, Ctrl/Cmd+N | Open a notebook, start a new one |
| Ctrl/Cmd+, | Settings |

## Features

- [Notebooks and the note tree](docs/guide/notebooks-and-tree.md): the `.burl` file, the parts of the window, organizing notes, undo, archive, stable ids and history.
- [Writing in a note](docs/guide/writing.md): the body editor, markdown, rich text, tables.
- [Links, embeds and citations](docs/guide/links.md): wiki links, backlinks, embedding one note in another.
- [Attachments and pictures](docs/guide/attachments.md): files on notes, images inline.
- [Search](docs/guide/search.md): find, the search drawer and its filters.
- [Tasks](docs/guide/tasks.md): todo.txt notes, matrix and calendar views, and boards.
- [Recipes and templates](docs/guide/recipes.md): steps burl runs for you, and notes made from a template.
- [Remarks and questions](docs/guide/remarks-and-questions.md): comments on lines, questions, and what changed since you last looked.
- [Export, copies and sync](docs/guide/export-and-sync.md): HTML, Markdown and SQL export, sharing a notebook, merging two copies.
- [AI assistants](docs/guide/ai-assistants.md): letting an assistant read and write a notebook.
- [Settings and command line](docs/guide/settings-and-command-line.md): fonts, themes, files and options.
- [Keyboard](docs/guide/keyboard.md): every shortcut.

Step-by-step recipes are in [docs/how-to/](docs/how-to/).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

burl is developed with Claude, Anthropic's model: a maintainer directs Claude Code sessions that write the code, tests and docs. CONTRIBUTING lists [the models that built burl](CONTRIBUTING.md#models-that-built-burl), and says how a patch written with an AI tool is reviewed.

## License

See [LICENSE](LICENSE) and [THIRD-PARTY-LICENSES.md](THIRD-PARTY-LICENSES.md).

## Issues

Bugs and requests go to the [burl-devel list](https://lists.sr.ht/~ninjapanzer/burl-devel), [~ninjapanzer/burl-devel@lists.sr.ht](mailto:~ninjapanzer/burl-devel@lists.sr.ht), or to [GitHub issues](https://github.com/developmeh/burl/issues).
