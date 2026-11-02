# The burl mod for Claude Code

This folder is a Claude Code mod. It binds a Claude Code session to a
todo.txt note in a burl notebook and shows that note's done and total
count in the status line.

## Installing it

Install it into your home folder with one command, from a checkout or
from anywhere:

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#publish_mod'

The mod lands in `~/.local/share/burl/claude-mod` on Linux (or under
`$XDG_DATA_HOME` when that is set) and in
`~/Library/Application Support/burl/claude-mod` on macOS. The command's
last line prints the `claude --plugin-dir` line that starts Claude Code
with it. Running it again replaces the installed copy. It never changes
`~/.claude` or any Claude Code setting.

The folder above `claude-mod` is also a plugin marketplace, so Claude
Code's plugin manager can install the mod from it instead. The command
prints the two lines; on Linux they are:

    claude plugin marketplace add ~/.local/share/burl
    claude plugin install burl@burl

Claude Code can also install it from this repository as a marketplace,
over SSH:

    /plugin marketplace add git@git.sr.ht:~ninjapanzer/burl
    /plugin install burl@burl

The `https://git.sr.ht/...` address does not work there. Claude Code
clones an HTTPS address only when it ends in `.git`, and sr.ht does not
serve the repository at that address.
