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

## Saying what a session is waiting on

A session that has stopped for an answer says so with `wait_on`, a tool the
mod gives it once a todo note is bound. It names a burl question by link,
in the form `burl_question_ask` hands back:

    wait_on {"question": "burl://note/1135#01a1aaf232787e6b8d517a3169f2932a"}

A link to a whole note, `burl://note/1135`, waits on every question in it
that is unanswered at that moment. A wait that is not a burl question takes
a few words instead:

    wait_on {"reason": "the Mac upload of the frame-stall rig"}

From then on the status line and the band above the prompt end with
`waiting on Paul (N)`, and `/burl-work` lists each wait under the todo
lines, with each question as a link that opens burl at it. `/burl-fleet`
marks the session and lists every session's waits at its foot.

A question drops by itself once it is answered or its note is deleted: at
the end of the session's next turn, and on the fleet board at the end of the
next turn of the session showing it. A reason stays until the session
removes it with `wait_off {"wait": "w3"}`, using the id `wait_on` answered
with; `wait_off` also takes a question's link, or `"all"`. Waits last as
long as the session: a `/clear` or a restart drops them, as it drops the
todo note's binding, so a handoff lists them for the next session to bind
again.
