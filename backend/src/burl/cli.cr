require "json"
require "./database"
require "./import"
require "./conflicts"
require "./notes"
require "./tasks"
require "./terminal_text"
require "./stats"
require "./drain_audit"
require "./guidance_repair"
require "./recipe_timer"
require "./instance"
require "./recipe_timer/check"
require "./recipe_timer/run"
# One of two places the serve tree is pulled in -- `ui/src/burl_ui/
# app_serve.cr` is the other, since #394 -- and `src/burl.cr`, what
# `ui/`'s shard depends on, still deliberately does not: the listening
# socket exists in `burl-backend` and in `burl-ui`'s own explicit
# require, and nowhere that either binary reaches it by accident
# (ADR-0034 §6, amended 2026-09-06 for #394). `serve_spec.cr` asserts
# both requires.
require "./serve"
require "./router"
require "./code_cli"
require "./cli_trust"
require "./cli_rebuild"
require "./cli_guidance_sign"
require "./cli_guidance_guard"
require "./upgrade_drive"
require "./cli_senders"
require "./cli_recipe_counts"
require "./cli_recipe_ir"
require "./sign_key_cli"

module Burl
  # The command surface of `burl-backend` — reintegration (#149) driven
  # from a shell, with no display and no assistant in the loop.
  #
  # ADR-0012 calls the backend binary a convenience for scripting and
  # smoke-testing rather than the application's entrypoint, and that is
  # still all this is. What #149 adds is that the convenience now has two
  # peers: the same engine is reached by `ui/` (a menu and a resolver
  # panel) and by `burl-mcp` (a tool an assistant calls). This is the one
  # of the three a `for f in *.burl` loop can drive, and the one a spec
  # can drive without a window manager.
  #
  # ## Why the logic is here and not in `src/backend.cr`
  #
  # For the reason `Burl::MCP::Protocol` is not in `src/mcp.cr`: a
  # top-level program is testable only by spawning it, and this repo's
  # spec suite deliberately spawns nothing (see the header of
  # `spec/mcp_spec.cr`). Every decision this surface makes — which
  # argument counts are legal, what a refusal prints, which exit code an
  # outcome earns, how a three-sided conflict is laid out — is a decision
  # about `argv`, two `IO`s and an `Int32`, so it lives in a module that
  # takes exactly those. `src/backend.cr` keeps its whole job: hand
  # `ARGV` over and `exit` with the answer.
  #
  # ## Exit codes are the interface
  #
  # A scriptable surface is one whose *caller* is a program, and the only
  # thing a program reads without parsing is `$?`. Three values, one rule
  # each:
  #
  # * `0` — done, and nothing is waiting.
  # * `1` — refused; nothing was written and stderr says why.
  # * `2` — the command succeeded **and conflicts are waiting**.
  #
  # The third is the one worth arguing. A drain that queues conflicts is
  # not a failure: the merge landed, the tree is coherent, and the
  # engine's whole design is that it never blocks on a conflict (see
  # `Burl::Conflicts`' module comment — the queue is a to-do list, not a
  # modal). Folding that into `0` would make every caller parse stdout to
  # find out whether a person is needed; folding it into `1` would make
  # `set -e` abort a run that succeeded, and would call "somebody should
  # look at this" an error. So it is its own code, and it means the same
  # thing for every verb that can produce it — `merge` queued some,
  # `report` predicts some, `resolve` left some behind, `conflicts` found
  # some:
  #
  #     burl-backend report home.burl copy.burl
  #     case $? in
  #       0) burl-backend merge home.burl copy.burl ;;
  #       2) echo "needs a person" ;;
  #       *) exit 1 ;;
  #     esac
  #
  # Rejected: a distinct code per verb (there is nothing to spend the
  # extra numbers on — the caller already knows which verb it ran), and
  # returning the conflict *count* as the status (it truncates at 256, so
  # a queue of exactly 256 rows would report success).
  #
  # ## stdout is the answer, stderr is everything else
  #
  # `burl-backend conflicts db.burl | grep theirs` has to work, so the
  # queue goes to stdout and nothing else does. Usage, refusals and any
  # future progress chatter go to stderr — the same split `burl-mcp`
  # keeps for a different reason (there stdout belongs to the protocol,
  # here it belongs to the pipe).
  #
  # ## The read verbs, and why they answer in JSON (#308)
  #
  # `stats`, `tasks` and `export` are the first verbs here that ask burl
  # about its *content* rather than about reintegration. Until they
  # landed, an assistant could ask a `.burl` what was in it — twenty-five
  # MCP tools over `Notes`, `Tasks` and `Merkle` — and a shell script
  # could not, which meant every read path in the library had exactly one
  # caller, and one caller's assumptions are indistinguishable from a
  # contract until a second one arrives.
  #
  # They print **one JSON object per line, and nothing else**: NDJSON,
  # not a table and not a JSON document. Three reasons, in the order they
  # decided it.
  #
  # * **Every field these verbs report is text somebody typed.** A task's
  #   `raw` is a whole line of a note; a `body` is a whole note. TSV is
  #   unambiguous exactly while no value contains a tab or a newline, and
  #   both of those are things a person types on purpose. The escape
  #   convention that would fix it is one every consumer has to implement
  #   identically, and `cut -f2` never will — so the failure mode is not
  #   a parse error, it is a column silently shifting on somebody's note.
  #   JSON's escaping is the encoder's, and the encoder is already here.
  # * **It is what makes "the two front-ends cannot drift" enforceable.**
  #   `tasks` emits `Tasks::Task#to_json`, the same builder
  #   `burl_task_list` fills its array with — the same field names, the
  #   same `adopted` ruling, the same nulls. A TSV surface would need a
  #   second serialiser per record type, which is the drift #308 was
  #   filed about, reintroduced by the output format.
  # * **A line is a record, so the answer streams.** `head -5` is a
  #   valid prefix, `wc -l` is the count, and `while read` works. One
  #   top-level array would have to be complete before it parsed at all
  #   and would need `jq -s`.
  #
  # That last one also settles a question the MCP surface had to answer
  # differently: **these verbs cap nothing.** `burl_task_list` has a
  # `limit` because a protocol response is one message that has to fit in
  # a model's context; a pipe has `head`, which costs the caller nothing
  # and is the caller's to spend. A cap here would be a limit invented
  # for a consumer that has a better one.
  #
  # The cost is `jq`, and it is accepted: `jq` is in nixpkgs and in every
  # CI image, where a correct TSV reader for arbitrary note text is in
  # none of them.
  #
  # Read verbs always exit `OK`, never `CONFLICTS`, even on a database
  # with a queue waiting. `copies` set that precedent and its reason is
  # the same one: a script asking what is in a file is asking a question,
  # not checking a gate, and a `stats` that exited 2 would abort every
  # `set -e` run against a database somebody had not finished merging.
  #
  # ## Options are `--name=value`, always
  #
  # `tasks` takes six filters and `export` takes a depth, which is more
  # than positional arguments can carry legibly — so those two verbs
  # parse flags where the reintegration verbs are strictly positional.
  # Every flag takes a value and none is a bare switch, including the
  # boolean ones (`--done=true`, `--done=false`). That is one rule
  # instead of two: with bare switches in the mix, whether
  # `--done --project=x` is one flag or two depends on which kind
  # `--done` happens to be, and a reader has to know the table to parse
  # the line. `Tasks`' `done` is a tri-state anyway — completed, open, or
  # both — and a bare `--done` could only spell two of the three.
  module CLI
    # Done, and nothing is waiting.
    OK = 0
    # Refused: a precondition failed and nothing was written.
    REFUSED = 1
    # Succeeded, and conflicts are waiting for a person.
    CONFLICTS = 2
    # audit-drains found a note a past drain deleted that neither side had.
    LOST = 3
    # repair-guidance found a doubled guidance, and wrote nothing.
    DOUBLED = 3

    # The commands that print a notebook's own text as JSON, for a program
    # to read. Off a terminal their output is exactly those bytes. Every
    # other line this module prints, on either output and wherever it goes,
    # shows a control character as its escape (`TerminalText::Output`).
    DATA_COMMANDS = {"absent", "export", "fork", "snapshot", "stats", "tasks"}

    USAGE = <<-TEXT
      usage: burl-backend (create|open) PATH
             burl-backend (report|merge) PATH COPY [--rebuild-record]
             burl-backend conflicts PATH
             burl-backend proposals PATH
             burl-backend resolve PATH ID (mine|theirs)
             burl-backend undo PATH ID
             burl-backend undo-arrival PATH PROPOSAL
             burl-backend senders PATH
             burl-backend senders PATH name SENDER NAME
             burl-backend senders PATH (trust|untrust|primary) SENDER
             burl-backend senders PATH policy SENDER (guarded|sender-wins|home-wins|primary)
             burl-backend guidance PATH NOTE (show|accept|unaccept|stop|unstop)
             burl-backend guidance PATH NOTE (enable|disable)
             burl-backend guidance PATH sign-again [--list]
             burl-backend trust PATH list
             burl-backend trust PATH add KEYFILE|- [--verified] [--name=NAME]
             burl-backend trust PATH remove NAME
             burl-backend copies PATH
             burl-backend forks PATH
             burl-backend forget PATH COPY_ID
             burl-backend audit-drains PATH
             burl-backend repair-guidance PATH [--keep=HASH]
             burl-backend stats PATH
             burl-backend recipe-counts PATH [--json|--delete]
             burl-backend upgrade PATH [--yes] [--no-backup]
             burl-backend recipes (due|run-due) PATH [--now=YYYY-MM-DDTHH:MM]
             burl-backend recipes timer (on|off) PATH
             burl-backend recipes timer status [PATH]
             burl-backend recipes timer run [--now=YYYY-MM-DDTHH:MM]
             burl-backend recipes timer remove [--only-for=PATH]
             burl-backend recipes ir PATH NOTE [--plan] [--text]
             burl-backend tasks PATH [--note=ID] [--project=NAME] [--context=NAME]
                                     [--done=true|false] [--due-before=YYYY-MM-DD]
                                     [--source=todotxt|markdown]
             burl-backend export PATH NOTE [--depth=N|--depth=all]
             burl-backend publish-html PATH DIRECTORY [--root=NOTE] [--depth=N|--depth=all]
                                      [--links=relative|absolute] [--base-url=URL]
                                      [--css=FILE]
             burl-backend snapshot PATH DESTINATION
                                     [--without-attachments=true|false]
             burl-backend fork PATH NOTE DESTINATION
                                     [--children=true|false] [--depth=N|--depth=all]
                                     [--links-out=true|false] [--backlinks=true|false]
                                     [--guidance=true|false] [--last-accepted=true|false]
                                     [--stamp=true|false] [--answer=FORMAT]
             burl-backend serve PATH [--bind=ADDRESS] [--port=N]
             burl-backend sign-key PATH
             burl-backend router [--bind=ADDRESS] [--port=N]
             burl-backend code [NOTEBOOK [--hide]]
             burl-backend router attach PATH[=NAME] | detach NAME | pause NAME
                                 | resume NAME | receive NAME on|off
                                 | list
             burl-backend router compact [--force] [NAME]
             burl-backend router upgrade NAME | all [--yes] [--no-backup]
             burl-backend router pairs | accept ID | refuse ID
             burl-backend router links NAME | sign-out NAME ID
             burl-backend router stop | stop NAME KEY | start NAME KEY
             burl-backend roots URL --code=NNNNNN [--fingerprint=v2:...]
             burl-backend fetch URL DESTINATION --code=NNNNNN
                                                [--fingerprint=v2:...]
                                                [--resume=true|false]
             burl-backend related PATH URL --code=NNNNNN
                                           [--fingerprint=v2:...]
             burl-backend pull PATH URL DESTINATION --code=NNNNNN
                                                    [--fingerprint=v2:...]
                                                    [--resume=true|false]
             burl-backend send PATH URL --code=NNNNNN
                                        [--fingerprint=v2:...]
                                        [--anyway=true|false]
             burl-backend absent PATH
             burl-backend rehydrate PATH URL --code=NNNNNN
                                             [--fingerprint=v2:...]
                                             [--resume=true|false]
             burl-backend --version

      NOTE is a note id or a 32-character stable id.
      stats, tasks, export, snapshot and absent write one JSON object per
      line to stdout.

      publish-html writes the notes as a static site -- an index.html and
      one page per note, drawn as burl draws them -- into DIRECTORY, which
      must not exist: the whole database, or --root and its descendants
      (--depth levels, default all). Links between pages are relative (the
      default), or absolute with --links=absolute: under --base-url, or
      without it under DIRECTORY's own absolute path. --css copies FILE, a
      stylesheet of the site's own, into DIRECTORY, and every page links it
      after burl's, so its rules win. Notes titled Header and Footer
      directly under the top note become every page's header and footer,
      and get no page of their own. export-html is its old name and still
      works.

      snapshot writes a whole .burl to DESTINATION, which must not exist,
      and never modifies PATH. --without-attachments=true leaves every
      embedded attachment's bytes behind, keeps a handle for each -- name,
      size and content hash -- and compacts what that frees (ADR-0037).

      fork writes a new .burl to DESTINATION, which must not exist,
      holding NOTE and only the notes chosen with it: its children (every
      level, or --depth levels), the notes it links to, and, with
      --backlinks=true, the notes that link to it. A note carried only
      because it is linked sits in a folder note, "Linked from home".
      --guidance=true, the default, puts home's guidance for NOTE on the
      fork's top note, read-only there. PATH records the fork so the file
      can be imported back later; its notes are not changed.

      serve listens until interrupted and prints the code a client needs.
      It binds 127.0.0.1 unless --bind names something else -- reaching
      the LAN is a second, explicit decision (ADR-0034).

      router listens until interrupted and serves every notebook attached to
      it, each under /n/NAME/ with its own code, on one port (default 7374).
      It binds 127.0.0.1 unless --bind names something else (ADR-0034).
      router attach, detach, pause, resume, receive and list change the attached
      notebooks: they go to a running router, or, with none running,
      change the saved list it serves when it starts.
      router pairs lists the phones waiting to pair with a notebook and the
      browsers waiting to sign in to one, and
      router accept ID signs for a phone with your own agent key, or allows a
      browser; router links NAME lists the keys linked in a notebook and the
      browsers signed in to it, and router sign-out NAME ID ends one sign-in.
      router revoke-key NAME KEY ends a machine's key in one notebook, signed with
      your own agent key: it cannot be undone, and the key cannot link again;
      router stop, with no arguments, stops the running router;
      router lan on|off|status saves whether the router reaches the LAN at
      its next start.

      fetch resumes an interrupted transfer from .DESTINATION.part unless
      --resume=false, which discards it and starts over.

      Every network verb pins the host's fingerprint on first use and
      refuses if it later changes. --fingerprint compares it against the
      one on the host's screen, which is the only check covering a first
      use.

      related asks whether that host is reintegrable with PATH and
      downloads nothing. pull fetches and reports what a merge would do;
      it never applies one. Applying is `merge PATH DESTINATION`, a verb
      that takes a local file and knows nothing about a network.

      send asks the same question first, then sends PATH to the host,
      which merges it into its own notebook. The host has to be serving
      with receiving switched on. PATH is not changed.

      audit-drains reads PATH and changes nothing. For every drain PATH
      recorded, it names the notes that were in PATH before the drain and in
      the copy, and were gone after it: notes no correct drain deletes. It
      says whether each one's text is still kept, and which drains it cannot
      check because their trees have been compacted away. When only the
      tree after a drain is gone, it lists the notes both sides had that are
      not in PATH now, which the drain or a later delete removed.

      absent lists the attachments a stripped export left handles for and
      contacts nothing. rehydrate asks that host for each of those hashes
      and writes back only bytes that hash to the handle already in PATH;
      it needs no shared root, deletes nothing, and leaves any handle the
      host does not have exactly as absent as it was (ADR-0038). It
      resumes an interrupted attachment from .PATH.parts/ unless
      --resume=false, which discards what is parked and starts over.

      trust lists the people whose keys this machine trusts in PATH, adds
      one from a public key line (a .pub file, or - for stdin), or removes
      one. add shows the key's five words and asks you to type yes at the
      terminal if the person reads the same words to you; with no terminal
      it adds no one. --verified adds them at the lower level: their writes
      show as theirs, and nothing more. Each change is signed with this
      machine's key, so trust needs identity on for PATH.

      repair-guidance finds a note whose guidance a drain doubled: two
      versions, every line of both, interleaved, which a burl older than
      v1.70.1 could make. Without --keep it changes nothing and prints both
      versions; it opens PATH read-only and never upgrades its format.
      --keep=HASH (12 or more lowercase characters of a hash it printed)
      keeps that version and removes the other's lines, after naming the
      tree before the repair so it is never thinned away. --keep refuses a
      file in an older format: upgrade burl first.

      exit: 0 nothing waiting, 1 refused (nothing written), 2 conflicts waiting
      audit-drains exits 3 when it finds a lost note, a drain whose merged
      tree is gone and whose notes may have been lost, or a drain whose
      trees hold a note it cannot read.
      repair-guidance without --keep exits 3 when it finds a doubled guidance.
      TEXT

    # The whole program, minus the process. `argv` is `ARGV` — without
    # the program name, as Crystal already hands it over — and the two
    # `IO`s are the split this module's comment describes.
    def self.run(argv : Array(String), stdout : IO = STDOUT, stderr : IO = TerminalText::ERROR) : Int32
      command = argv[0]?
      data = DATA_COMMANDS.includes?(command) || recipe_ir_json?(argv)
      stdout = TerminalText::Output.over(stdout) if stdout.tty? || !data
      stderr = TerminalText::Output.over(stderr)
      # Guarded rather than `argv[1..]`: on an empty `ARGV` that range
      # starts one past the end, which is an `IndexError` and not the
      # empty slice the shape of this dispatch wants.
      rest = argv.size > 1 ? argv[1..] : [] of String

      case command
      when "create"
        return usage(stderr) unless rest.size == 1
        create(rest[0], stdout)
      when "open"
        return usage(stderr) unless rest.size == 1
        count(rest[0], stdout)
      when "report"
        return usage(stderr) unless rebuild_args?(rest)
        report(rest[0], rest[1], stdout, rest.size == 3)
      when "merge"
        return usage(stderr) unless rebuild_args?(rest)
        merge(rest[0], rest[1], stdout, stderr, rest.size == 3)
      when "proposals"
        return usage(stderr) unless rest.size == 1
        proposals(rest[0], stdout)
      when "conflicts"
        return usage(stderr) unless rest.size == 1
        conflicts(rest[0], stdout)
      when "resolve"
        return usage(stderr) unless rest.size == 3
        resolve(rest[0], rest[1], rest[2], stdout, stderr)
      when "undo"
        return usage(stderr) unless rest.size == 2
        undo(rest[0], rest[1], stdout, stderr)
      when "undo-arrival"
        return usage(stderr) unless rest.size == 2
        undo_arrival(rest[0], rest[1], stdout, stderr)
      when "senders"
        senders(rest, stdout, stderr)
      when "forget"
        return usage(stderr) unless rest.size == 2
        forget(rest[0], rest[1], stdout, stderr)
        # #525. Accepting guidance, and declaring a cascade stop, are CLI
        # verbs and **deliberately not MCP tools**.
        #
        # Accepting *adds* instructions an agent must follow; an agent
        # that could accept would be agreeing, on the person's behalf, to
        # the thing it is about to obey. A stop is stronger still: it
        # **removes** guidance the agent was already bound by, so an agent
        # able to set one lifts its own constraints without touching a
        # word of text. That is the write-surface attack that made a
        # guidance OBJECT the shape for #525 rather than a child note.
        #
        # **It is a speed bump against the tool surface, not against an
        # agent.** Anything with shell access can run this binary. The
        # boundary is that the MCP table offers no way to do it, so an
        # assistant working through the tools cannot; it is not
        # authorisation and must not be read as any.
      when "guidance" then guidance(rest, stdout, stderr)
      else
        rest_verb(command, rest, stdout, stderr)
      end
      # Every gate the engine and the resolver refuse at raises one of
      # these, carrying a message written for a person —
      # `Import::Refused`'s in particular names which precondition failed
      # and what to do about it, which is the entire reason it is a
      # distinct class. A backtrace here would bury that under twenty
      # frames of the merge planner and teach the reader that the tool
      # crashed rather than that their file was the wrong file.
      #
      # Deliberately *not* a bare `rescue Exception`: a nil dereference
      # inside the merge is a bug in burl, and a bug that prints one tidy
      # line is a bug nobody reports.
      #
      # `Database::CheckpointBusy` joins them for the same reason
      # (ticket #320): a save that could not drain the WAL because
      # another process is holding a read mark on the file is a fact
      # about the world rather than a bug in burl, and its message
      # already says what happened and that nothing was written. A
      # backtrace would say neither, and it is reachable from every
      # verb here that ends in a save.

      #
      # `Serve::Client::Error` joins them on the same grounds: a host
      # that answered 401, or bytes whose digest does not match what the
      # host claimed, is a fact about the world. Its message already
      # carries the host's own sentence, which is the half a person acts
      # on. `Socket::BindError` is the same shape on the other end --
      # a port already taken, or one under 1024 without the privilege to
      # take it, is the single most likely way `serve` fails and it is
      # nothing to do with burl.

      #
      # `Attachments::DigestMismatch` joins them as of #337: a host that
      # answers a by-hash fetch with bytes that are not those bytes is a
      # fact about the world, its message already names both hashes and
      # says the attachment is still absent, and a backtrace would bury
      # the one sentence that matters.

      #
      # `Database::OpenBusy` and `WriteRefused` are here too: another
      # program holding the file's write lock is a fact about the world,
      # as CheckpointBusy is, and without them each would end in a
      # backtrace (plan 285, lane-busywrites). OpenBusy, from every verb
      # that meets a held file, names the file and says to try again.
      # `WriteRefused` is the lock arriving between the open and a write;
      # its own message is SQLite's "database is locked", so it gets a
      # sentence that says what that means for the person.
      #
      # `HotJournal` is report and snapshot meeting a PATH that a program
      # stopped writing mid-transaction: their read-only handle cannot
      # recover it, and recovering it would write PATH anyway.
      # `ReadOnlyFolder` is them meeting a WAL notebook with no `-wal` in a
      # folder they cannot create one in, and `WalWithoutShm` one with a
      # `-wal` but no `-shm` there.
      #
      # `Merkle::UnreadableNote` is a note whose stored object this build
      # cannot read, met by `conflicts`, `resolve`, `report`, `merge` or
      # `guidance accept`. Its message names the note and says why (plan
      # 280, lane-unreadactions); a backtrace would bury both.
      #
      # `Merkle::Diff::NoProgress` is `merge` or `report` meeting a tree
      # that names one note twice: the comparison stops rather than loop,
      # and its message names the note's stable id (REVIEW note 1024;
      # lane-pullrescue).
      #
      # The five refusals `WriteTransaction.refuse_unwritable!` raises are
      # here as a group (plan 285, UNKNOWNSCHEMA): a write to a file whose
      # schema this build does not know, that a newer burl wrote, that
      # another process holds, or that was replaced or moved away. Each is a
      # fact about the file rather than a bug in burl, and each message
      # names it; a backtrace would bury that sentence.
      #
      # `Merkle::FromTheFuture` is an object in a tag this build is too old
      # to read, met by `pull` as home sends it (`Merkle#ingest!`, plan 285
      # DELETEGUARD F1) or by any verb reading a newer file. Its message
      # says "written by a NEWER burl"; before, `pull` printed a backtrace.


    rescue e : Import::Error | Fork::Error | Conflicts::Error | Merkle::UnreadableNote | Merkle::FromTheFuture | Merkle::Diff::NoProgress | Database::NotFoundError | Database::AlreadyExistsError | Database::CheckpointBusy | Database::OpenBusy | WriteRefused | AcceptSignature::NoKey | UnknownSchemaRefused | NewerFileRefused | HeldElsewhereRefused | ReplacedRefused | PathEmptyRefused | Serve::Client::Error | Serve::KnownHosts::Mismatch | Serve::HostKey::Error | Serve::CodeSocket::Taken | Attachments::DigestMismatch | Socket::BindError | Router::Refused | Router::Settings::Unreadable | BadArgument | HotJournal | ReadOnlyFolder | WalWithoutShm | NotANotebook | OlderNotebook | NewerNotebook | RecipeTimer::List::Unreadable | RecipeTimer::List::Declared | Identity::Trust::Refused | Guidance::SignAgain::Refused | GuidanceRefused
      stderr.puts "burl-backend: #{refusal_line(e)}"
      REFUSED
    end

    # The verbs that read their own arguments from `rest`, dispatched apart
    # from `.run` so its branching stays under burl-shape's 60 lines (plan
    # 280, ORPHANFORKS added `forks`). Called inside `.run`, whose rescue
    # turns a refusal from any of these into one line, as before. An
    # unknown verb falls to `version_or_usage`, as it did.
    private def self.rest_verb(command : String?, rest : Array(String), stdout : IO, stderr : IO) : Int32
      case command
      # The three read verbs take `rest` whole rather than a checked
      # slice: their arity is only knowable after the `--flags` have
      # been lifted out of it, so the count check moves inside.
      when "copies"          then copies(rest, stdout, stderr)
      when "forks"           then forks(rest, stdout, stderr)
      when "audit-drains"    then audit_drains(rest, stdout, stderr)
      when "repair-guidance" then repair_guidance(rest, stdout, stderr)
      when "stats"           then stats(rest, stdout, stderr)
      when "recipes"         then recipes(rest, stdout, stderr)
      when "recipe-counts"   then recipe_counts(rest, stdout, stderr)
      when "tasks"           then tasks(rest, stdout, stderr)
      when "export"          then export(rest, stdout, stderr)
        # "Publish HTML..." in the File menu (Paul, REVIEW 1519: export is
        # the raw files, publishing is a site that looks like burl).
        # `export-html` was its name until then and stays, for scripts.
      when "publish-html", "export-html" then export_html(rest, stdout, stderr)
      when "snapshot"                    then snapshot(rest, stdout, stderr)
      when "fork"                        then fork(rest, stdout, stderr)
        # The network verbs, for the same reason the read verbs take
        # `rest` whole: their arity is only knowable after the flags are
        # lifted out.
      when "serve"     then serve(rest, stdout, stderr)
      when "router"    then router(rest, stdout, stderr)
      when "upgrade"   then upgrade(rest, stdout, stderr)
      when "code"      then code(rest, stdout, stderr)
      when "sign-key"  then rest.size == 1 ? SignKeyCLI.run(rest[0], Identity::Store.new, stdout, stderr) : usage(stderr)
      when "roots"     then peer_roots(rest, stdout, stderr)
      when "fetch"     then fetch(rest, stdout, stderr)
      when "related"   then related(rest, stdout, stderr)
      when "pull"      then pull(rest, stdout, stderr)
      when "send"      then send_to(rest, stdout, stderr)
      when "absent"    then absent(rest, stdout, stderr)
      when "rehydrate" then rehydrate(rest, stdout, stderr)
      when "trust"     then trust(rest, stdout, stderr)
      else
        version_or_usage(command, rest, stdout, stderr)
      end
    end

    # The one line a refusal prints. Each refusal's own message, except
    # `WriteRefused`'s, which is SQLite's "database is locked" and gets a
    # sentence that says what it means for the person (plan 285,
    # lane-busywrites). A method rather than a second rescue arm, which
    # took `.run` past `checks.burl-shape`'s 60 code lines.
    private def self.refusal_line(e : Exception) : String
      return e.message.to_s unless e.is_a?(WriteRefused)
      "another program is writing to this file, so nothing was written; try again"
    end

    # A refusal this surface decides for itself, rather than one the
    # engine raises: a flag nobody defined, a date that is not a date, a
    # note id that names nothing.
    #
    # An exception rather than a `nil` return threaded back up, because
    # the checks happen four calls deep inside an option parser and every
    # one of them wants to say a different sentence. It joins the rescue
    # above so that a refusal from either source prints the same one
    # line, on stderr, with nothing on stdout — which is the property a
    # caller piping this into `jq` actually depends on.
    class BadArgument < Exception
    end

    # PATH has a hot rollback journal: a program stopped partway through a
    # transaction and nobody has recovered it. Recovering it means rolling
    # the journal back into PATH, which report and snapshot must never do,
    # so they refuse and say what will (plan 285, lane-readonlyopen, R1).
    class HotJournal < Exception
      def initialize(path : String)
        super("#{path} holds an unfinished transaction, left by a program that stopped " \
              "partway through writing it; nothing was read or written. burl must open the " \
              "file to recover it: open it in burl, then try again")
      end
    end

    # PATH is a file that is not a notebook: not empty, and not starting
    # with SQLite's header. SQLite would say "file is not a database" from
    # inside whichever call first read it, with a backtrace, so every verb
    # that opens a file asks `.require_notebook_file!` first (plan 285,
    # Q19 and Q20). One sentence that names the file and says what to
    # change. PURPOSE is what the verb does with it: `report` compares,
    # every other verb reads.
    class NotANotebook < Exception
      def initialize(path : String, purpose : String = "read", message : String? = nil)
        super(message || "#{path} is not a burl notebook, so there is nothing to #{purpose}: " \
                         "give #{purpose == "compare" ? "report" : "burl-backend"} a notebook file, " \
                         "such as one saved from burl")
      end
    end

    # PATH is a notebook one format behind this build, met by a verb that
    # only reads. Opening it would migrate it and save, and the save prunes
    # checkpoints, so the verb stops (plan 285, REVIEW 1604 Q19).
    class OlderNotebook < Exception
      def initialize(path : String, stamped : Int32)
        super("#{path} is an older notebook (format v#{stamped}; this burl-backend reads " \
              "v#{Migrate::CURRENT_VERSION}), and reading it would migrate it, so nothing was read " \
              "or written: run `burl-backend upgrade #{path}` once, then try again")
      end
    end

    # PATH is stamped with a newer format than this build, met by a verb
    # that would write it (`recipes run-due`). Refused by the stamp before
    # anything opens it for writing, as `.with_reader` refuses an older one,
    # rather than left to the write guard, which reads the schema and so
    # lets through a file whose stamp moved and whose tables did not (plan
    # 430 RECIPE-TIMERS T1).
    class NewerNotebook < Exception
      def initialize(path : String, stamped : Int32)
        super("#{path} is a newer notebook (format v#{stamped}; this burl-backend writes " \
              "v#{Migrate::CURRENT_VERSION}), so nothing was run or written: update burl, then try again")
      end
    end

    # PATH is a WAL notebook with no `-wal` beside it, with or without a
    # `-shm`, in a folder that cannot be written: SQLite needs to create
    # the missing files to read it at all, even read-only (plan 285,
    # lane-readonlyopen, D1).
    class ReadOnlyFolder < Exception
      def initialize(path : String)
        super("#{path} cannot be read here: the folder holding it is not writable, and reading " \
              "it needs its -wal and -shm files beside it; nothing was read or written. Make " \
              "the folder writable, or copy the file somewhere that is, then try again")
      end
    end

    # PATH is a WAL notebook with its `-wal` beside it and no `-shm`, in a
    # folder that cannot be written, so SQLite cannot create the `-shm`.
    # The `-wal` may hold committed changes the main file does not, so the
    # advice is to copy the two together, and with matched names: SQLite
    # finds a `-wal` only as NAME-wal, so a file copied under a new name
    # beside the old `-wal` silently loses its frames (plan 285 Backlog,
    # CANTOPENWAL, W2).
    class WalWithoutShm < Exception
      def initialize(path : String)
        name = File.basename(path)
        super("#{path} cannot be read here: its -wal is beside it but its -shm is not, and the " \
              "folder holding it is not writable, so the -shm cannot be made; nothing was read " \
              "or written. Copy the file and its -wal together somewhere writable, keeping " \
              "their names matched (#{name} and #{name}-wal), since the -wal can hold changes the " \
              "file alone does not; or make the folder writable; then try again")
      end
    end

    private def self.usage(stderr : IO) : Int32
      stderr.puts USAGE
      REFUSED
    end

    # Plan 282 slice A: a packaged build is first asked which version it
    # is, and the answer must not need a database. Stdout, because it is
    # the answer (this file's rule), in burl-ui's `burl-ui X.Y.Z` shape.
    #
    # Reached from `.run`'s fallback arm rather than a `when` of its own:
    # `.run` sits exactly at the shape gate's 60-line limit (measured).
    private def self.version_or_usage(command : String?, rest : Array(String), stdout : IO, stderr : IO) : Int32
      return usage(stderr) unless {"--version", "-v"}.includes?(command) && rest.empty?
      stdout.puts "burl-backend #{VERSION}"
      OK
    end

    # --- the two verbs that were already here ---

    private def self.create(path : String, stdout : IO) : Int32
      db = Database.create(path)
      begin
        count_line(db, path, stdout)
      ensure
        db.close
      end
    end

    private def self.count(path : String, stdout : IO) : Int32
      with_reader(path) { |db| count_line(db, path, stdout) }
    end

    private def self.count_line(db : Database, path : String, stdout : IO) : Int32
      stdout.puts "#{path}: #{Notes.count(db.db)} note(s)"
      OK
    end

    # --- reintegration ---

    # The dry run: what draining `copy` into `path` *would* do, writing
    # neither file (the man page's promise). `copy` is read from a scratch
    # copy `Import.report` makes, so it is never opened.
    #
    # `path` is opened with `.with_source`, which never writes it, and
    # `Import.report`'s mirror (`VACUUM INTO`) is the only statement run
    # on it. Any write added there breaks this guarantee, and cli_spec's
    # "leaves an older-schema PATH byte-identical" with it.
    private def self.report(path : String, copy : String, stdout : IO, rebuild : Bool = false) : Int32
      {path, copy}.each { |file| require_notebook_file!(file, "compare") }
      with_source(path) { |db| render_report(report_import(db, copy, rebuild, stdout), path, copy, stdout) }
    end

    # Written as a pure function of a `Report` so a spec can hand it one
    # it built by hand. Every branch below is a shape the engine can
    # legitimately return, and the interesting ones — a copy that has not
    # moved, a diff that turns out empty — are exactly the ones a real
    # fixture pair is tedious to manoeuvre into.
    def self.render_report(report : Import::Report, path : String, copy : String,
                           stdout : IO) : Int32
      if report.nothing_to_do
        stdout.puts "nothing to do: #{report.detail || UNMOVED}"
        # REVIEW 3080: said here too, since the copy's identity rows land.
        report.trust_line.try { |line| stdout.puts line }
        return OK
      end

      stdout.puts "#{copy} -> #{path}"
      # A source burl did not stamp has no id to print, and an empty one
      # would read as a bug (#195). Naming how the base was arrived at is
      # the useful line there — the difference between "this database
      # issued that copy" and "these two files were found to share a
      # tree" is exactly what somebody reading a preview wants to know.
      stdout.puts(report.copy_id.try { |id| "copy #{id}" } ||
                  "copy (unstamped; base discovered from a shared root)")
      stdout.puts "base #{short(report.base_root)}  theirs #{short(report.theirs_root)}"
      # Which of home's rows named that base, and when (#430). Two
      # hashes say what was diffed; they do not say *why* that tree was
      # the answer, and the bug this line exists for was invisible
      # precisely because a wrong base and a right one print the same
      # 12 characters. `kind` is the half that carries the suspicion: a
      # `checkpoint` is a tree home saved, a `pin` is one an import or
      # a copy-out named, and it was a pin outranking a checkpoint that
      # dropped somebody's deletion. Omitted rather than printed empty
      # when the row has been pruned since.
      if name = report.base_name
        stamp = report.base_created_at.try { |at| " at #{at}" } || ""
        stdout.puts "     from #{name} (#{report.base_kind})#{stamp}"
      end
      # A fork names itself as the window's preview does (plan 280
      # backlog): the forked note and what it carried, the notes it left
      # alone, and the linked-unidentified line when it applies.
      if fork = report.fork
        stdout.puts fork.line(File.basename(copy))
        stdout.puts fork.outside_line
        fork.linked_line.try { |line| stdout.puts line }
      end
      stdout.puts

      if report.empty?
        stdout.puts "nothing would change"
        report.trust_line.try { |line| stdout.puts line }
        stdout.puts
        stdout.puts "nothing was written"
        return OK
      end

      # A fork's rows outside it come first, under their own heading
      # (`Import::ForkReach::HEADING`), as the window lists them.
      notes, notes_outside = report.notes.partition { |note| !note.outside }
      blocks, blocks_outside = report.blocks.partition { |block| !block.outside }
      unless notes_outside.empty? && blocks_outside.empty?
        stdout.puts Import::ForkReach::HEADING
        notes_outside.each { |note| stdout.puts report_note_row(note) }
        blocks_outside.each { |block| stdout.puts report_block_row(block) }
        stdout.puts
      end

      stdout.puts "notes"
      stdout.puts "  (none)" if notes.empty?
      notes.each { |note| stdout.puts report_note_row(note) }
      stdout.puts

      stdout.puts "blocks"
      stdout.puts "  (none)" if blocks.empty?
      blocks.each { |block| stdout.puts report_block_row(block) }
      stdout.puts

      stdout.puts "#{report.notes.size} note change(s), " \
                  "#{report.block_change_count} block change(s), " \
                  "#{report.conflict_count} conflict(s)"
      # The line the UI's preview draws under its counts (ADR-0055 ruling
      # 5), and nothing when the drain moves no attachment.
      report.attachment_line.try { |line| stdout.puts line }
      report.settings_line.try { |line| stdout.puts line }
      # Plan 1857 FORKDECOR: the head and one indented row per change, as
      # the window's preview draws them.
      report.decoration_line.try do |line|
        stdout.puts line
        report.decoration.each { |row| stdout.puts "  #{row}" }
      end
      report.identity_line.try { |line| stdout.puts line }
      report.runs_line.try { |line| stdout.puts line }
      # REVIEW 3054: the trust line and one indented row per change, as the
      # window's preview draws them.
      report.trust_line.try do |line|
        stdout.puts line
        report.identity_trust.each { |change| stdout.puts "  trust  #{change.row_text}" }
      end
      # Said outright rather than left to be inferred. The whole hazard of
      # a preview verb is that its output reads exactly like the real
      # one's, and the last line is the one a person scrolls back to.
      stdout.puts "nothing was written"

      report.clean? ? OK : CONFLICTS
    end

    # One row of `render_report`'s note list.
    private def self.report_note_row(note : Import::NoteChange) : String
      "  #{note.kind.ljust(8)}  #{one_line(note.title)}  (#{short(note.stable_id)})"
    end

    # One row of `render_report`'s block list.
    private def self.report_block_row(block : Import::BlockChange) : String
      "  #{block.kind.ljust(8)}  #{one_line(block.note_title)} / " \
      "#{short(block.block_stable_id)}  #{one_line(block.preview)}"
    end

    # Do the drain.
    private def self.merge(path : String, copy : String, stdout : IO, stderr : IO,
                           rebuild : Bool = false) : Int32
      require_notebook_file!(copy)
      with_database(path) do |db|
        result = merge_import(db, copy, rebuild, stdout)
        # A file `pull` rebuilt carries home's history, which joins PATH
        # only now that its tree is merged (`SyncExchange.keep_pulled!`).
        kept = SyncExchange.keep_pulled!(db, copy)
        stdout.puts "kept #{kept} of home's root(s) as history" if kept > 0

        if result.nothing_to_do
          save_written(db, stderr) if kept > 0
          # The friendly non-event, and `OK` rather than `REFUSED`: a
          # nightly `merge` of a copy nobody touched has done exactly what
          # it was asked to, and a script that treated this as failure
          # would page somebody every night the laptop stayed shut.
          stdout.puts "nothing to do: #{result.detail || UNMOVED}"
          next OK
        end

        # Only run records arrived (plan 430 slice 6): no tree moved, so
        # there is no import to name, but they landed and are saved.
        unless result.import_id
          save_written(db, stderr)
          stdout.puts "merged #{copy} into #{path}"
          stdout.puts "#{result.runs_carried} run record(s)"
          next OK
        end

        # The save the UI's autosave cycle would have done.
        # `import_from!` is documented as "an ordinary write from the
        # file's point of view", and an ordinary write leaves ADR-0011's
        # lean tail stale and — auto-checkpointing being off — the
        # committed pages sitting in the `-wal` sidecar. A process that
        # exited here without saving would hand back a `.burl` that is not
        # the self-contained file ADR-0010 promises. Same argument
        # `Burl::MCP::Tools`' `MUTATING` list makes, with one more reason
        # behind it: a CLI has no next frame to fix it in.
        save_written(db, stderr)

        stdout.puts "merged #{copy} into #{path}"
        stdout.puts "import #{result.import_id}"
        stdout.puts "root   #{short(result.merged_root)}"
        stdout.puts result.reply
        # Before the conflict line and separately from it (#357). A
        # declined reordering queues nothing, so it is not a conflict and
        # must not be counted as one — but it is a change of theirs that
        # did not land, and the whole of #357 is that such a thing is
        # never dropped in silence.
        if result.reorders_declined > 0
          stdout.puts "#{result.reorders_declined} note(s) reordered on both " \
                      "sides — this file's order kept"
        end
        if result.conflict_count.zero?
          stdout.puts "no conflicts"
          OK
        else
          stdout.puts "#{result.conflict_count} conflict(s) queued — " \
                      "burl-backend conflicts #{path}"
          CONFLICTS
        end
      end
    end

    # The open proposals (MR-HOLD, note 1065), oldest first, one line
    # each: the drain's id, the copy it came from (`-` for a discovered
    # source), how many of its rows wait, and the other open proposals
    # waiting on one of the same lines. `conflicts` lists the rows.
    private def self.proposals(path : String, stdout : IO) : Int32
      with_database(path) do |db|
        open = Proposals.open(db)
        stdout.puts "no open proposals" if open.empty?
        open.each do |p|
          line = "#{p.import_id}  copy #{p.copy_id || "-"}  waiting #{p.waiting}"
          line += "  overlaps #{p.overlaps.join(", ")}" unless p.overlaps.empty?
          stdout.puts line
        end
        OK
      end
    end

    # The pending queue, one record per unresolved row.
    #
    # ## The shape, and why it is not columns
    #
    # A conflict has three sides and every side is *text somebody wrote*:
    # it can be empty, it can be long, and it can contain newlines. A
    # table would have to truncate all three to fit, and reading them is
    # the one thing this listing exists for. So each side gets its own
    # lines, and a multi-line side gets one output line per input line
    # under a repeated gutter:
    #
    #     conflict 17  note "Old idea" (a1b2c3d4e5f6…)  block 9c1d2e3f4a5b…
    #       base   | one
    #              | two
    #       mine   | one, mine
    #       theirs : absent (deleted here; theirs edited it)
    #
    # `|` introduces a line of somebody's text; `:` introduces a note
    # *about* the side. That distinction is load-bearing rather than
    # decoration: `base_text` and `mine_text` are nilable for two
    # different reasons (no common ancestor; a deletion that lost to an
    # edit — `Burl::Conflicts::Pending` spells both out), and rendering
    # either as an empty string would make it indistinguishable from a
    # side whose text really is empty, which is a thing a person can type.
    private def self.conflicts(path : String, stdout : IO) : Int32
      with_reader(path) do |db|
        pending = db.pending_conflicts
        if pending.empty?
          stdout.puts "no conflicts"
          next OK
        end

        pending.each_with_index do |row, index|
          stdout.puts if index > 0
          # A scalar row parks the *note's* stable id in
          # `block_stable_id` (see `Burl::Conflicts`), so printing it as
          # "block …" would name the note twice and a block never. The
          # word changes with the row.
          #
          # Three words since #525, not two: a guidance line is a block
          # object with a block's stable id, and calling it "block"
          # would send somebody looking in `blocks`, which is the one
          # table it is not in. This is the ternary the column exists to
          # make three-valued, and `#guidance?` is what orders the test
          # so a scalar row cannot reach the guidance arm.
          subject =
            if row.scalar?
              "note fields"
            elsif row.guidance?
              "guidance #{short(row.block_stable_id)}"
            elsif cell = row.cell
              # One table cell (plan 1009, TABLE-RESOLVE): the three
              # sides below are that cell's values, not the line's.
              "table cell #{row.column || "column #{cell + 1}"} of row " \
              "#{(row.row_label || "?").inspect}, block #{short(row.block_stable_id)}"
            else
              "block #{short(row.block_stable_id)}"
            end
          title = one_line(row.note_title || "(deleted)")
          stdout.puts "conflict #{row.id}  note #{title.inspect} " \
                      "(#{short(row.note_stable_id)})  #{subject}"
          if row.nothing_to_decide?
            # #385's empty question, printed rather than shown as three
            # blank gutters. A scalar row whose fields all converged on
            # theirs after it was queued still has to be retired, and
            # `:` is the mark for a note about a side rather than a line
            # of somebody's text.
            stdout.puts "  fields : nothing left to decide; the note already holds theirs"
          elsif lane = row.lane
            # The card's line is the same on every side, so the lanes are
            # the question.
            stdout.puts "  card   : #{row.theirs_text}"
            stdout.puts "  lane   : was #{lane.base || "(not on the board)"}; here #{lane.mine || "(unknown)"}; " \
                        "the copy #{lane.theirs}"
          else
            render_side(stdout, "base", row.base_text, "absent (new on both sides)")
            render_side(stdout, "mine", row.mine_text, "absent (deleted here; theirs edited it)")
            render_side(stdout, "theirs", row.theirs_text, "absent")
          end
          # The context half of a scalar row (#385): fields this row was
          # queued for whose value the note already carries from theirs.
          # Printed under the sides rather than folded into them,
          # because the three sides above are now exactly the fields
          # still being asked about and putting these back among them is
          # the bug the ticket names.
          unless row.settled_fields.empty?
            stdout.puts "  settled: #{row.settled_fields.join(", ")} (already theirs')"
          end
        end
        CONFLICTS
      end
    end

    # Every copy this database has published and not forgotten.
    #
    # Always `OK`, never `CONFLICTS`: a pinned copy is not something
    # waiting for a person the way a queued conflict is. It is a fact
    # about the file, and a script that lists copies is asking a
    # question, not checking a gate.
    private def self.copies(rest : Array(String), stdout : IO, stderr : IO) : Int32
      return usage(stderr) unless rest.size == 1
      path = rest[0]
      with_reader(path) do |db|
        rows = db.published_copies
        if rows.empty?
          stdout.puts "no published copies"
          next OK
        end
        rows.each do |row|
          state = row.consumed? ? "drained #{row.consumed_at}" : "never drained"
          line = "#{row.copy_id}  published #{row.created_at}  #{state}"
          if note = Fork.note_of(db, row)
            line += "  fork of #{note}"
          end
          stdout.puts line
        end
        stdout.puts
        stdout.puts "#{rows.size} copy(s) pinned — each holds a tree this database cannot free."
        stdout.puts "burl-backend forget #{path} COPY_ID  releases one, permanently."
        OK
      end
    end

    # The forks a serve made for a phone, and what each one holds (plan
    # 280, ORPHANFORKS; Paul, 2026-11-19: "List only, I'll forget by
    # hand"). A phone that loses its copy, a pull lost on the way, or one
    # the phone cancels leaves its fork pinned here, and only `forget`
    # releases it. Opened with `.with_source`, read-only, so listing never
    # writes the notebook. `copies` lists every copy; this lists the
    # served forks alone, with the size forgetting each would free.
    private def self.forks(rest : Array(String), stdout : IO, stderr : IO) : Int32
      return usage(stderr) unless rest.size == 1
      path = rest[0]
      with_source(path) do |db|
        served = Fork.served_ids(db)
        rows = db.published_copies.select { |row| served.includes?(row.copy_id) }
        if rows.empty?
          stdout.puts "no forks served to a phone"
          next OK
        end
        sizes = db.merkle.held_only_by(rows.map { |row| "fork:#{row.copy_id}" })
        rows.each do |row|
          objects, bytes = sizes["fork:#{row.copy_id}"]? || {0_i64, 0_i64}
          state = row.consumed? ? "drained #{row.consumed_at}" : "never drained"
          line = "#{row.copy_id}  served #{row.created_at}  #{state}"
          if note = Fork.note_of(db, row)
            line += "  fork of #{note}"
          end
          stdout.puts "#{line}  holds #{objects} object(s), #{bytes} bytes"
        end
        stdout.puts
        stdout.puts "#{rows.size} fork(s) served to a phone. The newest is usually the one a phone holds;"
        stdout.puts "burl-backend forget #{path} COPY_ID  releases one, permanently."
        OK
      end
    end

    # Release a copy's fork pin.
    #
    # The warning in the output is not decoration. Forgetting is the one
    # verb here that cannot be undone and whose cost is invisible at the
    # moment you pay it: nothing changes in the tree, nothing is deleted,
    # and the price arrives weeks later as a refusal on a file the person
    # still has. Saying so at the point of the write is the only place it
    # can be said usefully.
    #
    # The wording is careful about what #195 left it able to promise: the
    # pin goes and the stamp goes, and a drain of that copy refuses once
    # nothing here still names the tree they parted at. It is not "never
    # again" any more — `Import` can discover a base from a shared root,
    # and while home is still sitting on the fork tree its own live root
    # is one. `Database#forget_copy!` carries the argument.
    private def self.forget(path : String, copy_id : String,
                            stdout : IO, stderr : IO) : Int32
      with_database(path) do |db|
        unless db.forget_copy!(copy_id)
          stderr.puts "no published copy #{copy_id} — burl-backend copies #{path} lists them"
          next REFUSED
        end
        save_written(db, stderr)
        stdout.puts "forgot #{copy_id}; nothing here holds its fork tree, " \
                    "and draining that copy is not allowed once this database moves on"
        OK
      end
    end

    # The notes past drains deleted that neither side had deleted (BUG
    # MERKLEORPHAN, plan 280). Opened with `.with_source`, read-only, so a
    # notebook somebody is worried about is never written by the check.
    # One line per drain, then one per lost note under it, then a count.
    private def self.audit_drains(rest : Array(String), stdout : IO, stderr : IO) : Int32
      return usage(stderr) unless rest.size == 1
      with_source(rest[0]) do |db|
        findings = DrainAudit.run(db)
        findings.each do |finding|
          head = "drain #{finding.import_id[0, 8]}  #{finding.started_at}  copy #{short(finding.copy_id)}"
          case finding.state
          in .clean?
            stdout.puts "#{head}  clean"
          in .unfinished?
            stdout.puts "#{head}  never finished; nothing to check"
          in .unknown?
            stdout.puts "#{head}  cannot be checked: #{trees_gone(finding.missing)}"
          in .unreadable?
            # With only the merged tree damaged, the trees before it still
            # say what the merged-tree-gone case says, in its words.
            stdout.puts "#{head}  cannot be checked: #{finding.unreadable}#{"; #{both_sides_gone(finding)}" if finding.partial}"
            audit_lines(finding, stdout)
          in .suspect?
            stdout.puts "#{head}  #{trees_gone(finding.missing)}; #{both_sides_gone(finding)}"
            audit_lines(finding, stdout)
          in .lossy?
            stdout.puts "#{head}  lost #{finding.lost.size} note(s)"
            audit_lines(finding, stdout)
          end
        end
        counts = findings.group_by(&.state).transform_values(&.size)
        suspect = findings.count { |f| f.state.suspect? && !f.lost.empty? }
        # A drain whose trees hold a note that cannot be read may have lost
        # notes too, so it is counted with those and exits LOST.
        unreadable = counts[DrainAudit::State::Unreadable]? || 0
        stdout.puts "#{findings.size} drain(s): #{counts[DrainAudit::State::Lossy]? || 0} with lost notes, " \
                    "#{suspect + unreadable} that may have, " \
                    "#{counts[DrainAudit::State::Clean]? || 0} clean, " \
                    "#{(counts[DrainAudit::State::Suspect]? || 0) - suspect} partly checked with nothing missing, " \
                    "#{counts[DrainAudit::State::Unknown]? || 0} cannot be checked, " \
                    "#{counts[DrainAudit::State::Unfinished]? || 0} never finished"
        counts.has_key?(DrainAudit::State::Lossy) || suspect + unreadable > 0 ? LOST : OK
      end
    end

    private def self.both_sides_gone(finding : DrainAudit::Finding) : String
      "#{finding.lost.size} note(s) both sides had are not in the notebook now, deleted by the drain or since"
    end

    private def self.trees_gone(missing : Array(String)) : String
      names = missing.size > 1 ? "#{missing[0..-2].join(", ")} and #{missing.last}" : missing.first
      "the #{names} #{missing.size > 1 ? "trees are" : "tree is"} no longer kept"
    end

    private def self.audit_lines(finding : DrainAudit::Finding, stdout : IO) : Nil
      finding.lost.each do |lost|
        kept = lost.text ? "text kept in the tree before the drain" : "text no longer kept"
        here = lost.at_home ? "back in the notebook now" : "not in the notebook now"
        stdout.puts "  #{lost.stable_id}  #{one_line(lost.title).inspect}  #{kept}; #{here}"
      end
    end

    private def self.render_side(stdout : IO, name : String, text : String?, absent : String) : Nil
      unless text
        stdout.puts "  #{name.ljust(6)} : #{absent}"
        return
      end
      # `"".lines` is `[]`, which would print no gutter at all and read as
      # a missing side rather than an empty one — the exact confusion the
      # `|`/`:` split exists to prevent.
      rows = text.lines
      rows = [""] if rows.empty?
      rows.each_with_index do |line, index|
        stdout.puts "  #{(index.zero? ? name : "").ljust(6)} | #{line}"
      end
    end

    # Retire one queued row.
    # Takes back the answer to conflict ID (MR-UNDO, note 1066; Paul, REVIEW
    # 2339 Q1): that item goes back to how it was just before the answer
    # and waits again. Nothing else in the notebook moves.
    private def self.undo(path : String, id : String, stdout : IO, stderr : IO) : Int32
      row_id = id.to_i64?
      unless row_id
        stderr.puts "burl-backend: #{id.inspect} is not a conflict id -- see burl-backend conflicts #{path}"
        return REFUSED
      end
      with_database(path) do |db|
        begin
          Proposals.undo!(db, row_id)
        rescue ex : Conflicts::UndoNotAllowed
          stderr.puts ex.reason
          next REFUSED
        end
        save_written(db, stderr)
        stdout.puts "undid the answer to conflict #{row_id}; it waits again"
        CONFLICTS
      end
    end

    # Takes back proposal PROPOSAL's whole arrival (Paul, REVIEW 2339 Q2):
    # home goes back to just before it, and the copy's next arrival asks
    # again.
    private def self.undo_arrival(path : String, id : String, stdout : IO, stderr : IO) : Int32
      with_database(path) do |db|
        begin
          Proposals.undo_arrival!(db, id)
        rescue ex : Conflicts::UndoNotAllowed
          stderr.puts ex.reason
          next REFUSED
        end
        save_written(db, stderr)
        stdout.puts "undid proposal #{id}; its copy's next arrival asks again"
        OK
      end
    end

    private def self.resolve(path : String, id : String, side : String,
                             stdout : IO, stderr : IO) : Int32
      # Both parsed before the database is opened: each is a typo somebody
      # makes at the shell, and neither is worth touching a file to
      # discover.
      row_id = id.to_i64?
      unless row_id
        stderr.puts "burl-backend: #{id.inspect} is not a conflict id — " \
                    "see burl-backend conflicts #{path}"
        return REFUSED
      end
      resolution = Conflicts::Resolution.parse?(side)
      unless resolution
        stderr.puts "burl-backend: #{side.inspect} is not a side — use mine or theirs"
        return REFUSED
      end

      with_database(path) do |db|
        db.resolve_conflict!(row_id, resolution)
        # `Conflicts.resolve!` writes rows — and, for `theirs`, block text
        # and note fields — so it owes the file the same save `merge`
        # does. Including the `mine` case, which writes no note text but
        # does stamp the queue row and can retire two pins.
        save_written(db, stderr)
        stdout.puts "resolved conflict #{row_id} as #{resolution.to_column}"
        remaining = db.pending_conflict_count
        if remaining.zero?
          stdout.puts "no conflicts"
          OK
        else
          stdout.puts "#{remaining} conflict(s) still queued"
          CONFLICTS
        end
      end
    end

    # --- reading (#308) ---

    # What this file is made of, as one JSON object.
    #
    # One record, so one line — the same rule the other two read verbs
    # keep, with the record count that happens to be one. `jq
    # .objects.count`, `jq .reclaim.share`, `jq -e .reclaim.needs_compaction`.
    #
    # The measuring is `Burl::Stats`' and none of it is here, which is
    # what lets a spec assert the numbers without parsing this line (that
    # is what #306's counted-work assertions want) and what would let a
    # panel in `ui/` render them without reimplementing them. What *is*
    # here is the shape, because a shape is a promise to a caller and
    # this is the only surface that has one.

    # `burl-backend guidance PATH NOTE (show|accept|unaccept|stop|unstop|enable|disable)`.
    #
    # `show` prints the cascade as a person would need to read it before
    # agreeing to it — every level, outermost first, with the note it
    # came from — or, when a level is unaccepted, says which and prints
    # **no guidance text at all**. That is the same refusal
    # `burl_guidance_read` makes and for the same reason: a cascade
    # missing its outer levels is different guidance, not less, because
    # the outer levels are where the prohibitions live.
    private def self.guidance_verb(path : String, note_ref : String, verb : String,
                                   stdout : IO, stderr : IO) : Nil
      with_guidance_db(path, verb) do |db|
        notes = Notes.new(db.db)
        # `resolve_note` raises `BadArgument` on a name that is neither
        # an id nor a stable id, which the caller already renders.
        note = resolve_note(notes, note_ref)
        guidance = Guidance.new(db.db)
        case verb
        when "accept"
          guidance_accept(db, guidance, note, stdout, stderr)
        when "unaccept", "stop", "unstop", "enable", "disable"
          guidance_change(db, guidance, note, verb, stdout, stderr)
        when "show"
          guidance_show(guidance, note, path, stdout)
        else
          stderr.puts "unknown guidance verb #{verb.inspect} " \
                      "(show|accept|unaccept|stop|unstop|enable|disable)"
        end
      end
    end

    # What `guidance ... show` prints, extracted from the verb dispatch.
    #
    # **Extracted rather than excused.** `checks.burl-shape` refused
    # `#guidance_verb` at over sixty code lines once #525's `enable`
    # arm and the per-kind remedy below went in, and the gate was
    # describing real growth rather than complaining about a number:
    # reporting a cascade is a different job from dispatching a verb,
    # and only one of them grows every time a `BlockedKind` is added.
    #
    # The contrast with the other baseline decision in this ticket is
    # the useful part. `@mode` acquiring a 22nd writing file was a
    # baseline RAISE, because `app_guidance.cr` transitions its own
    # surface's mode exactly as twenty-one others do -- the new thing
    # is genuinely like its peers. This is an EXTRACT, because the new
    # thing is a second job wearing the first one's name. Two gates,
    # two directions, both deliberate.
    private def self.guidance_show(guidance : Guidance, note : Note, path : String,
                                   stdout : IO) : Nil
      result = guidance.cascade(note.id)
      unless blocked = result.blocked
        stdout.puts "  stops at: #{result.stopped_at}" if result.stopped_at
        if result.segments.empty?
          stdout.puts "  (no guidance governs this note)"
        else
          result.segments.each do |segment|
            stdout.puts "  #{segment.note_title} |"
            segment.text.each_line { |line| stdout.puts "           | #{line}" }
          end
        end
        return
      end
      # `Blocked#reason`, not a sentence composed here. This arm used
      # to say "has guidance this machine has not accepted" for every
      # block, which was true while there were two kinds and one of
      # them was `Unreadable`. #525's `enable` pin makes a third, and
      # the hardcoded sentence would have told somebody to accept
      # guidance that acceptance cannot turn on -- and sent them to a
      # verb that would have silently succeeded while nothing changed.
      #
      # The record builds the sentence once so every surface says the
      # same thing; this is the surface that had drifted.
      stdout.puts "  blocked : #{blocked.reason}"
      case blocked.kind
      in Guidance::BlockedKind::Unaccepted
        stdout.puts "          : accept it with " \
                    "`burl-backend guidance #{path} <note> accept`"
      in Guidance::BlockedKind::Disabled
        stdout.puts "          : turn it on with " \
                    "`burl-backend guidance #{path} <note> enable`"
      in Guidance::BlockedKind::Unreadable
        stdout.puts "          : nothing to accept -- the rows are stored and " \
                    "the object naming them is not"
      end
      # No text. Deliberately — see `#guidance_verb`'s header.
    end

    # `burl-backend recipes due PATH` lists the scheduled recipes with an
    # occurrence due now and writes nothing; `recipes run-due PATH` runs
    # them and records each (plan 430 slice 6, ADR-0061). `--now` pins the
    # clock, as a zone-less stamp, for a script or a spec; without it the
    # machine's local time. A notebook older than this burl's format is
    # refused in one line for both: neither upgrades it. `run-due` with
    # nothing due only reads (plan 430 RECIPE-TIMERS T1).
    #
    # `recipes timer on|off|status|run` is the timer that runs them while
    # burl is closed (`Burl::RecipeTimer`, REVIEW 2188).
    private def self.recipes(argv : Array(String), stdout : IO, stderr : IO) : Int32
      argv = argv.map { |argument| {"--plan", "--text"}.includes?(argument) ? "#{argument}=true" : argument }
      positional, flags = options(argv, %w[now only-for plan text])
      plan = boolean(flags, "plan") || false
      text = boolean(flags, "text") || false
      return recipe_ir(positional[1..], plan, text, stdout, stderr) if positional[0]? == "ir"
      return usage(stderr) if flags.has_key?("plan") || flags.has_key?("text")
      now = if text = flags["now"]?
              Recipe::Schedule.parse_now(text) || raise BadArgument.new("--now is written YYYY-MM-DDTHH:MM, without a zone")
            else
              local = Time.local
              Time.utc(local.year, local.month, local.day, local.hour, local.minute,
                local.second, nanosecond: local.nanosecond)
            end
      return recipes_timer(positional[1..], now, flags["only-for"]?, stdout, stderr) if positional[0]? == "timer"
      return usage(stderr) unless positional.size == 2 && {"due", "run-due"}.includes?(positional[0])
      path = positional[1]
      if positional[0] == "due"
        with_reader(path) do |db|
          notes = Notes.new(db.db)
          acceptance = Recipe::Acceptance.new(db.db, notes)
          log = Recipe::Schedule::TableRunLog.new(db.db)
          whens = Recipe::Schedule.pending(notes, acceptance, log, now)
          todos = Recipe::TodoSchedule.render_due(notes, acceptance, log, now.to_s("%F"))
          # A recipe that would start by itself and is not accepted here is
          # named after them.
          waits = Recipe::Schedule.render_unaccepted(Recipe::Schedule.unaccepted(notes, acceptance), notes)
          listed = (whens.empty? ? "" : Recipe::Schedule.render_pending(whens, notes)) + todos + waits
          stdout.print(listed.empty? ? "nothing is due\n" : listed)
        end
      else
        if File.file?(path) && (stamped = Migrate.stamped_version(path)) && stamped > Migrate::CURRENT_VERSION
          raise NewerNotebook.new(path, stamped)
        end
        if with_reader(path) { |db| RecipeTimer::Check.due_in(db, now) }.zero?
          stdout.print Recipe::Schedule.render_done([] of Recipe::Schedule::Done)
          return OK
        end
        with_database(path) do |db|
          notes = Notes.new(db.db)
          done = Recipe::TodoSchedule.run_all!(notes, Recipe::Acceptance.new(db.db, notes), Recipe::Schedule::TableRunLog.new(db.db), now)
          save_written(db, stderr)
          stdout.print Recipe::Schedule.render_done(done, notes)
        end
      end
      OK
    end

    private def self.recipes_timer(argv : Array(String), now : Time, only_for : String?, stdout : IO, stderr : IO) : Int32
      case {argv[0]?, argv.size}
      when {"on", 2}
        path = argv[1]
        raise Database::NotFoundError.new(path) unless File.file?(path)
        require_notebook_file!(path)
        RecipeTimer.turn_on(path, RecipeTimer.service, stdout, stderr)
      when {"off", 2}    then RecipeTimer.turn_off(argv[1], RecipeTimer.service, stdout)
      when {"status", 1} then RecipeTimer.status(nil, RecipeTimer.service, stdout)
      when {"status", 2} then RecipeTimer.status(argv[1], RecipeTimer.service, stdout)
      when {"run", 1}    then RecipeTimer.run(now, stdout, stderr, RecipeTimer.desktop)
      when {"remove", 1} then RecipeTimer.remove(RecipeTimer.service, only_for, stdout)
      else                    usage(stderr)
      end
    end

    # Its options are read here, where burl-man-verbs looks for them; the
    # rest is in `cli_recipe_counts.cr`.
    private def self.recipe_counts(argv : Array(String), stdout : IO, stderr : IO) : Int32
      argv = argv.map { |argument| {"--json", "--delete"}.includes?(argument) ? "#{argument}=true" : argument }
      paths, flags = options(argv, %w[json delete])
      json = boolean(flags, "json") || false
      delete = boolean(flags, "delete") || false
      if paths.size != 1 || (json && delete)
        stderr.puts RECIPE_COUNTS_USAGE
        return REFUSED
      end
      recipe_counts_of(paths[0], json, delete, stdout, stderr)
    end

    private def self.stats(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, _ = options(argv, %w[])
      return usage(stderr) unless positional.size == 1

      with_reader(positional[0]) do |db|
        render_stats(Stats.of(db), stdout)
      end
    end

    # Written as a pure function of a `Stats` for `.render_report`'s
    # reason: a spec can hand it one it built by hand, including the
    # shapes a fixture cannot be manoeuvred into (a file with a quarter
    # of itself on the freelist, a store with no `root` objects).
    def self.render_stats(stats : Stats, stdout : IO) : Int32
      stdout.puts(JSON.build do |json|
        json.object do
          json.field "path", stats.path
          json.field "schema_version", stats.schema_version
          json.field "file_bytes", stats.file_bytes
          json.field "database_bytes", stats.database_bytes
          json.field "page_size", stats.page_size
          json.field "page_count", stats.page_count
          json.field "notes", stats.notes
          json.field "blocks", stats.blocks
          json.field "objects" do
            json.object do
              json.field "count", stats.object_count
              json.field "bytes", stats.object_bytes
              json.field "by_kind" do
                json.object do
                  stats.objects.each do |kind, group|
                    json.field kind do
                      json.object do
                        json.field "count", group.count
                        json.field "bytes", group.bytes
                      end
                    end
                  end
                end
              end
            end
          end
          json.field "object_edges", stats.object_edges
          json.field "edge_copies", stats.edge_copies
          json.field "roots" do
            json.object do
              json.field "count", stats.root_count
              json.field "by_kind" do
                json.object { stats.roots.each { |kind, count| json.field kind, count } }
              end
            end
          end
          # The compaction gate's inputs, its verdict, and both of its
          # thresholds together, because the verdict is not readable
          # without them: `share` above `min_ratio` with
          # `needs_compaction` false means the byte floor is what said
          # no, and a report that printed the verdict alone would have a
          # reader hunting a bug in `#needs_compaction?`.
          json.field "reclaim" do
            json.object do
              json.field "freelist_bytes", stats.freelist_bytes
              json.field "garbage_bytes", stats.garbage_bytes
              json.field "bytes", stats.reclaimable_bytes
              json.field "share", stats.reclaimable_share
              json.field "needs_compaction", stats.needs_compaction
              json.field "min_bytes", stats.compact_min_bytes
              json.field "min_ratio", stats.compact_min_ratio
              json.field "min_size_bytes", stats.compact_size_bytes
              json.field "rule", stats.compaction_rule
            end
          end
          # #387: objects whose `kind` column and body tag disagree.
          # Always emitted, `[]` in the ordinary case, because a field
          # that appears only when something is wrong is a field nobody
          # writes a `jq` expression against until the day they need it
          # -- and because "this file was checked and has none" and
          # "this burl is too old to have looked" are different answers
          # a reader must be able to tell apart.
          #
          # A count *and* the rows. The count is what a CI job compares
          # between two files; the rows are what makes one actionable,
          # since the hash is the only handle a person has on an object
          # that is by definition unreadable by the parser.
          json.field "tag_mismatches" do
            json.object do
              json.field "count", stats.tag_mismatches.size
              # Two weights out of one count (`Merkle::TagMismatch#status`):
              # `unreadable` is the defect number and should be 0;
              # `stale` is objects a reader still accepts under an
              # older tag -- large right after a serialisation bump,
              # decaying as retained roots retire -- and is normal.
              json.field "unreadable", stats.tag_mismatches.count(&.unreadable?)
              json.field "stale", stats.tag_mismatches.count(&.stale?)
              json.field "objects" do
                json.array do
                  stats.tag_mismatches.each do |row|
                    json.object do
                      json.field "hash", row.hash
                      json.field "kind", row.kind
                      json.field "tag", row.tag
                      json.field "expected", Merkle.expected_tag(row.kind)
                      json.field "status", row.status.to_s.downcase
                    end
                  end
                end
              end
            end
          end
          # #445, beside the tag check and read the same way: a count a
          # CI job compares between two files, and the rows that make
          # one actionable. `note_id` rather than only the hash here,
          # because unlike a tag mismatch the handle a person has on
          # this is the note -- they can open it and look.
          json.field "body_mismatches" do
            json.object do
              json.field "count", stats.body_mismatches.size
              # Split the same way `tag_mismatches` splits, and for the
              # same reason: `differs` is the defect #445 is named for
              # and should be 0, while `unhashed` is a note nothing ever
              # hashed -- reported so that "checked, none" is a claim
              # about every note rather than about the ones that had a
              # row to compare.
              json.field "differs", stats.body_mismatches.count(&.differs?)
              json.field "unhashed", stats.body_mismatches.count(&.unhashed?)
              json.field "notes" do
                json.array do
                  stats.body_mismatches.each do |row|
                    json.object do
                      json.field "note_id", row.note_id
                      json.field "stable_id", row.stable_id
                      json.field "hash", row.hash
                      json.field "reason", row.reason.to_s.downcase
                    end
                  end
                end
              end
            end
          end
          # Plan 280 (lane-unreadname): each note whose live object does
          # not parse, named by its row and by the sentence burl-ui's
          # footer and burl-mcp say. Always emitted, empty in the ordinary
          # case, on `body_mismatches`' "checked, none" reason. A live
          # object in an older or a newer note tag is listed too, and
          # `form` says which of the three it is (lane-unreadactions).
          json.field "unreadable_notes" do
            json.array do
              stats.unreadable_notes.each do |row|
                json.object do
                  json.field "id", row.note_id
                  json.field "title", row.title
                  json.field "message", row.message
                  json.field "reason", row.reason
                  json.field "form", row.form.to_json_value
                end
              end
            end
          end
          # Plan 281, OPENFAST: rows whose foreign key names a row that is
          # not there, by table and the table they point into, with what
          # to do about them. Always emitted, `count` 0 in the ordinary
          # case; the remedy only when there is something to remedy.
          json.field "dangling_references" do
            json.object do
              # Rows, each once (`Stats#dangling_rows`); a row in two
              # `references` groups is one row here.
              json.field "count", stats.dangling_rows
              json.field "references" do
                json.array do
                  stats.dangling_references.each do |row|
                    json.object do
                      json.field "table", row.table
                      json.field "parent", row.parent
                      json.field "rows", row.rows
                    end
                  end
                end
              end
              json.field "remedy", Stats::DANGLING_REMEDY unless stats.dangling_references.empty?
            end
          end
        end
      end)
      OK
    end

    # The task list, one JSON object per task.
    #
    # Every filter goes straight through to `Burl::Tasks`, which is where
    # their semantics are documented and argued for — `project` and
    # `context` are the tag *without* its sigil, matching is exact
    # including case, `--done=false` selects open tasks rather than
    # meaning "no filter", and the three vocabulary filters never match a
    # markdown item burl has not written (`Task#adopted?`, #292).
    # `--due-before` goes through `Todotxt.parse_date` for the reason
    # `burl_task_list` does: this file must not become a second place
    # with an opinion about whether a date token is a date.
    #
    # `--source` has no equivalent on the MCP side and that is a finding
    # rather than an addition: `Tasks#all` has taken a `source` since
    # #273 and `burl_task_list`'s schema never exposed it, so the
    # parameter has had exactly one caller — the UI's task panel, which
    # passes `todotxt` because it cannot yet colour a task that has no
    # `+tags`. A parameter with one caller is a parameter shaped to that
    # caller, which is the whole of #308 in one argument.
    private def self.tasks(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, opts =
        options(argv, %w[note project context done due-before source])
      return usage(stderr) unless positional.size == 1

      project = opts["project"]?
      context = opts["context"]?
      done = boolean(opts, "done")
      due_before = date(opts, "due-before")
      source = task_source(opts)
      note_id = integer(opts, "note")

      with_reader(positional[0]) do |db|
        found =
          if note_id
            # `Tasks#of` would answer this in one round trip and is
            # deliberately not used, for `burl_task_list`'s reason: it
            # returns an empty array both for a note with no tasks and
            # for a note no grammar even reads, and the second of those
            # is a lie to a script that will believe it. The refusal
            # below is the same rule `MCP::Tools#task_note` keeps,
            # asking `Tasks.reads?` rather than spelling the formats
            # out a second time.
            note = note_at(Notes.new(db.db), note_id)
            unless Tasks.reads?(note.format)
              raise BadArgument.new(
                "note #{note_id} has format #{note.format.inspect}, so it holds no tasks — " \
                "only #{Tasks::FORMAT} and #{Tasks::MARKDOWN_FORMAT} notes do")
            end
            rows = Tasks.of_body(note.id, note.title, note.body, note.format,
              project: project, context: context, done: done, due_before: due_before)
            # `.of_body` takes no `source`: the note's format already
            # decides it, so a filter here can only ever keep the whole
            # list or none of it. Applied anyway so that `--source` means
            # one thing with `--note` and without it.
            source ? rows.select { |task| task.source == source } : rows
          else
            Tasks.new(db.db).all(project: project, context: context,
              done: done, due_before: due_before, source: source)
          end

        found.each { |task| stdout.puts(JSON.build { |json| task.to_json(json) }) }
        OK
      end
    end

    # A note, or a note and its descendants, one JSON object each.
    #
    # ## Why a body arrives inside an object rather than as text
    #
    # `export` is the verb the ticket described as "a note or subtree as
    # text", and the text is in there — `jq -r .body` is the whole of
    # getting it out. What it is not is *raw* on stdout, and the subtree
    # case is why: two bodies concatenated have no boundary in them, so
    # the moment there is more than one note the raw form is not
    # parseable at all, and a person would have to invent a separator
    # that some note eventually contains. One verb with two output
    # shapes, picked by how many notes matched, is worse than one shape
    # that always frames the body — and a body is exactly the value the
    # framing has to survive, since it is the one field in this whole
    # surface guaranteed to contain newlines.
    #
    # ## `NOTE` is an id or a stable id
    #
    # `notes.id` is a rowid and local to one database (ADR-0016 part 1) —
    # two devices both create a note and both get 42 — so a CI job with a
    # note it wants to watch across a fork, a drain or a rebuilt fixture
    # has to name it by `stable_id`. Both are accepted and they cannot be
    # confused: a stable id is 32 hex characters, and the only 32-digit
    # strings are far past `Int64`, so "parses as an id" is decided
    # first and answers no for every stable id there is.
    private def self.export(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, opts = options(argv, %w[depth])
      return usage(stderr) unless positional.size == 2
      depth = depth_of(opts)

      with_reader(positional[0]) do |db|
        notes = Notes.new(db.db)
        note = resolve_note(notes, positional[1])
        write_note(stdout, note)
        # Depth 0 is the note alone, and `#subtree` says so itself: its
        # recursion stops at `depth < 0` and its projection drops the
        # seed row, so this needs no guard to mean "just this one".
        notes.subtree(note.id, depth).each { |child| write_note(stdout, child) }
        OK
      end
    end

    # The HTML export as a verb (#583; the coordinator's ruling,
    # 2026-09-26). It was only the File menu's until now, and the link-path
    # option Paul asked for -- relative or absolute, chosen at export time
    # -- needed a home that a script can reach.
    #
    # **Its own verb, not a flag on `export`.** `export` writes JSON to
    # stdout; this writes a directory tree. Two outputs behind one name
    # would make the positional arity depend on a flag.
    #
    # `--depth` without `--root` is refused rather than ignored: it only
    # means something below a note, and a silently dropped option reads
    # as a smaller export than the one that was written. Likewise
    # `--base-url` with relative links, which would be ignored.
    # `--links=absolute` WITHOUT `--base-url` is not refused: it writes
    # every link under the export directory's own absolute path (Paul,
    # 2026-09-26: "export absolute to the export location").
    private def self.export_html(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, opts = options(argv, %w[root depth links base-url css])
      return usage(stderr) unless positional.size == 2
      if opts.has_key?("depth") && !opts.has_key?("root")
        raise BadArgument.new("--depth needs --root: it counts levels below a note")
      end
      links = opts["links"]? || "relative"
      unless links.in?("relative", "absolute")
        raise BadArgument.new("--links must be relative or absolute, got #{links.inspect}")
      end
      base_url = opts["base-url"]?
      raise BadArgument.new("--base-url is only used with --links=absolute") if links == "relative" && base_url
      depth = opts.has_key?("depth") ? depth_of(opts) : Database::HTML_EXPORT_MAX_DEPTH
      css = opts["css"]?
      raise BadArgument.new("--css names no file: #{css}") if css && !File.file?(css)

      with_reader(positional[0]) do |db|
        root_id = opts["root"]?.try { |argument| resolve_note(Notes.new(db.db), argument).id }
        db.export_html(positional[1], root_id, depth, links == "absolute", base_url, stylesheet: css)
        stdout.puts positional[1]
        OK
      end
    end

    # `parent_id` and not a path, so a caller can rebuild the tree
    # without this verb having to pick a separator that no title
    # contains. `stable_id` beside `id` for `.export`'s reason — the
    # first is what survives a copy, the second is what the other verbs
    # and every MCP tool address a note by.
    private def self.write_note(stdout : IO, note : Note) : Nil
      stdout.puts(JSON.build do |json|
        json.object do
          json.field "id", note.id
          json.field "parent_id", note.parent_id
          json.field "stable_id", note.stable_id
          json.field "title", note.title
          json.field "format", note.format
          json.field "extension", note.extension
          json.field "body", note.body
        end
      end)
    end

    private def self.resolve_note(notes : Notes, argument : String) : Note
      if id = argument.to_i64?
        return note_at(notes, id)
      end
      if id = notes.resolve_stable_id(argument)
        return note_at(notes, id)
      end
      raise BadArgument.new(
        "#{argument.inspect} names no note: expected a note id, or the 32-character " \
        "stable id burl-backend export reports")
    end

    private def self.note_at(notes : Notes, id : Int64) : Note
      notes.find(id) || raise BadArgument.new("no note #{id} in this database")
    end

    # --- over the network (ADR-0034, ticket #323) ---

    # Listen, and print the code a client needs.
    #
    # **This verb is the whole of "nothing listens by default".** There is
    # no setting, no environment variable and no daemon: a socket exists
    # while somebody is running this and not otherwise, and the bind
    # address defaults to loopback so that even running it does not reach
    # the network until a second flag says so. ADR-0034 §6 argues why that
    # is stronger than a switch — a switch is a thing a mistyped
    # environment can flip, and this is the first listening socket burl
    # has ever had.
    #
    # Blocks until interrupted, which is what makes the code on screen
    # mean something: the pairing lives exactly as long as the process,
    # the secret is in memory and never in the `.burl`, and stopping the
    # server ends it.
    private def self.serve(argv : Array(String), stdout : IO, stderr : IO) : Int32
      argv = Serve::CodeLines.bare_flag(argv)
      positional, flags = options(argv, %w[bind port receive forks no-migrate print-code])
      return usage(stderr) unless positional.size == 1

      bind = flags["bind"]? || Serve::Host::DEFAULT_BIND
      port = (flags["port"]? || Serve::Host::DEFAULT_PORT.to_s).to_i?
      raise BadArgument.new("--port takes a number, not #{flags["port"]?.inspect}") unless port
      # `false` by default -- ADR-0034 §6's rule applied to the second
      # direction: reaching further is always a second, explicit
      # decision, and "serves read-only" has to stay a real thing
      # `serve` can mean rather than something #448 quietly retired.
      receive = boolean(flags, "receive") || false
      # The same rule for the phone's fork-on-request route (plan 1507,
      # DROID-PULL): it writes at home, so it is off unless asked for.
      forks = boolean(flags, "forks") || false
      print_code = boolean(flags, Serve::CodeLines::FLAG) || false
      # Refuse a notebook in any other format before anything opens it,
      # since opening is what migrates (REVIEW 1586). The phone's serve is
      # started by hand with it (`just serve-phone`).
      if boolean(flags, "no-migrate")
        if refusal = Migrate.no_migrate_refusal(positional[0], "burl-backend upgrade #{positional[0]}")
          stderr.puts refusal
          return REFUSED
        end
      end

      with_database(positional[0]) do |db|
        # No code until one is asked for, at this terminal or with
        # `burl-backend code` (REVIEW 2939).
        gate = Serve::Gate.new(on_demand: true)
        Serve::CodeShowTrace.watch(gate)
        # The persistent key, minted on first serve and read back after.
        # `Serve::Host` defaults to an unsaved one so that constructing a
        # server is never a side effect on the machine; persistence
        # belongs here, in the verb somebody typed.
        host_key = Serve::HostKey.load
        # Signed requests from machines linked with this file's root are
        # admitted here as in burl-ui (plan 411, SLICE ID1-PAIR), and the
        # Stop list is honoured. Pairing is not: nothing headless can press
        # Accept, so `/pair` says so rather than leaving the asker waiting.
        identity = Identity::Store.new
        stopped = Serve::Stopped.new
        notebook = Identity::Link.notebook_of(db.db)
        host = Serve::Host.new(db, gate, host_key: host_key, receive_enabled: receive, forks_enabled: forks,
          home_root: -> { identity.for_file(db.path) },
          stopped: ->(fingerprint : String) { stopped.stopped?(fingerprint, notebook) },
          pairing: false)
        # Home's root's statement for this host key, as stored, read at each /host
        # and never signed here (plan 2622, HK7).
        host.statement_reader = ->(root : Identity::Root) { Serve::HostStatement.stored(root, host_key.pair) }
        address = host.bind(bind, port)
        # What `burl-backend code` asks about the code (N4 part D).
        code_socket = Serve::CodeSocket.new(gate, File.realpath(positional[0]), address.port, log: stderr).start
        code_socket.asked = -> { host.phone_asked_sentence("it") }

        stdout.puts "serving #{positional[0]} on http://#{address.address}:#{address.port}"
        # What a fetch hands over beyond the notes (#420, #433), the
        # line after the address as plan 285's sheet 6 drew it, and only
        # when there is something to say.
        if carried = Serve.carries("a copy", *Serve.carry_counts(db))
          stdout.puts carried
        end
        unless loopback?(address.address)
          # Said out loud rather than left to be inferred. ADR-0034's
          # security section is a set of bounded claims and this is the
          # moment every one of them starts applying: a page in a browser
          # is not encrypted, what another burl asks is, and anyone who can
          # see this screen can fetch the whole database.
          stdout.puts "this is reachable from the network; browser pages are not encrypted"
        end
        if receive
          # The one line that used to be an unconditional claim and is
          # not any more (#448) -- said out loud for the same reason the
          # network-reachability line above is, rather than left to be
          # noticed by someone reading the source.
          stdout.puts "routes #{Serve::Host::ROUTES.join(", ")} -- " \
                      "receiving is enabled: other devices can send changes back into #{positional[0]}"
        else
          stdout.puts "routes #{Serve::Host::ROUTES.join(", ")} -- nothing here writes to #{positional[0]}"
        end
        SignKeyCLI.not_signed_line(positional[0], identity.for_file(db.path), host_key).try { |line| stdout.puts line }
        stdout.flush

        spawn { host.listen }
        close_on_signal(host, code_socket, db, stdout, positional[0])
        compact_on_usr1(db, stdout, positional[0])
        # Printed once, immediately above the first code, which is what
        # "shown beside the code" has to mean for a value that does not
        # rotate: repeating 50 characters every 30 seconds would bury the
        # six that do change. A client compares it on first use and pins
        # it; after that a change is the client's refusal, not this
        # screen's.
        stdout.puts "host #{host_key.shown_fingerprint}"
        Serve::CodeLines.forever(gate, stdout, print_code, log: stderr)
      end
      OK
    end

    # Ctrl-C and SIGTERM stop a running serve. Closing the host sends the
    # mDNS goodbye: without it a browser would keep listing this host until
    # its records expired (plan 411 D1-1).
    private def self.close_on_signal(host : Serve::Host, code_socket : Serve::CodeSocket, db : Database,
                                     stdout : IO, path : String) : Nil
      {Signal::INT, Signal::TERM}.each do |signal|
        signal.trap do
          host.close
          code_socket.close
          # Compacts only when the file needs it (plan 280, Paul
          # 2026-11-22: "Only when serve stops or when the CLI backend
          # says to"), as burl-ui does on close.
          Serve::Compaction.on_stop(db, stdout, path)
          exit 0
        end
      end
    end

    # SIGUSR1 is the "compact now" a running serve takes from a timer:
    # `systemctl --user kill -s USR1 <unit>`. The whole process stands still
    # while it runs, so a request arriving meanwhile is answered after it
    # (`Serve::Compaction`).
    private def self.compact_on_usr1(db : Database, stdout : IO, path : String) : Nil
      Signal::USR1.trap do
        stdout.puts Serve::Compaction.run(db).sentence(path)
        stdout.flush
      end
    end

    # `router`: with a sub-verb, the router's list of notebooks
    # (`Router::CLI`); with none, the router service, which listens until
    # interrupted. The second serves through `Router::Run`, whose `Hosts`
    # builds each notebook's `Serve::Host` in `router/hosts.cr` (ADR-0034
    # §6, amended 2026-11-21).
    private def self.router(argv : Array(String), stdout : IO, stderr : IO) : Int32
      first = argv.first?
      return Router::CLI.run(argv, stdout, stderr) if first && !first.starts_with?("--")
      argv = Serve::CodeLines.bare_flag(argv)
      positional, flags = options(argv, %w[bind port print-code])
      return usage(stderr) unless positional.empty?
      port = (flags["port"]? || Router::DEFAULT_PORT.to_s).to_i?
      raise BadArgument.new("--port takes a number, not #{flags["port"]?.inspect}") unless port
      Router::Run.call(flags["bind"]?, port, stdout, stderr, boolean(flags, Serve::CodeLines::FLAG) || false)
    end

    # `code`: every running serve's code and whether each router notebook
    # shows one; `code NAME` shows that notebook's, `code NAME --hide` ends
    # it (`CodeCLI`, N4 part D; plan 2583, PF2).
    private def self.code(argv : Array(String), stdout : IO, stderr : IO) : Int32
      argv = argv.map { |argument| argument == "--hide" ? "--hide=true" : argument }
      positional, flags = options(argv, %w[hide])
      hide = boolean(flags, "hide") || false
      return usage(stderr) if positional.size > 1 || (hide && positional.empty?)
      CodeCLI.run(stdout, stderr, positional.first?, hide)
    end

    # What a host names, without moving the database.
    #
    # ADR-0034 §2: two `.burl` files are reintegrable iff their
    # `merkle_roots` sets intersect on a non-trivial tree, and the newest
    # shared tree is the merge base. This is the cheap half of that
    # question, and asking it before a transfer is the point of the route
    # existing.
    private def self.peer_roots(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[code fingerprint])
      return usage(stderr) unless positional.size == 1
      code = flags["code"]? || raise BadArgument.new("--code=NNNNNN is required")

      identity = host_identity(positional[0], code, flags, stdout)
      answer = Serve::Client.roots(positional[0], code, identity)
      stdout.puts "live #{short(answer.live)}"
      answer.roots.each do |root|
        stdout.puts "  #{root.kind.ljust(10)}  #{short(root.hash)}  #{root.created_at}  #{root.name}"
      end
      stdout.puts "#{answer.roots.size} root(s)"
      OK
    end

    # Fetch a host's snapshot, verifying before keeping it.
    #
    # The destination is a path that must not exist. `Serve::Client` does
    # the refusing, for `Database#save_copy_to`'s reason: a fetched
    # database landing on one somebody has been editing is the worst
    # thing this could do and there is no undo for it.
    #
    # `--resume=false` is the *restart*, and it discards before it asks
    # for anything: a partial that is being deliberately abandoned should
    # be gone whether or not the host answers this time.
    private def self.fetch(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[code resume fingerprint])
      return usage(stderr) unless positional.size == 2
      code = flags["code"]? || raise BadArgument.new("--code=NNNNNN is required")
      resume = boolean(flags, "resume")
      resume = true if resume.nil?

      identity = host_identity(positional[0], code, flags, stdout)

      destination = positional[1]
      unless resume
        stdout.puts "discarded a partial fetch of #{destination}" if Serve::Client.discard_partial(destination)
      end
      parked = resume ? Serve::Client.parked(destination) : nil
      if parked
        stdout.puts "resuming at #{parked[:have]} of #{parked[:length]} bytes"
      end

      fetched = Serve::Client.fetch(positional[0], code, destination,
        resume: resume, identity: identity)
      Serve::RecentHosts.record!(positional[0])
      # The line above is printed before the transfer, because a transfer
      # takes time and a person watching wants to know it is not starting
      # from zero. It can turn out to have been wrong: `If-Range` may not
      # match, in which case the host quite correctly sends the whole file
      # and the resume became a restart. Saying so is cheaper than a
      # message that only tells the truth some of the time.
      if parked && !fetched.resumed?
        stdout.puts "the host's snapshot had moved, so that partial was discarded"
      end
      stdout.puts "#{fetched.path}: #{fetched.bytes} bytes, sha256 verified"
      OK
    end

    # Is that host's `.burl` reintegrable with this one, and at what base?
    #
    # **This is the whole of phase 2's first item and it downloads
    # nothing.** ADR-0034 §5 made `/roots` a route for exactly this: "the
    # shared-root question must be askable before tens of megabytes
    # move". A host answers with the trees it names; this database
    # intersects that locally (§2 -- the caller intersects, never the
    # host) and `Import.shared_base` applies the same rule
    # `Import.discover_base` would apply to the file itself.
    #
    # A refusal here is the cheapest possible one: it costs two small
    # requests and says which of the two meanings "no shared root" has.
    private def self.related(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[code fingerprint])
      return usage(stderr) unless positional.size == 2
      code = flags["code"]? || raise BadArgument.new("--code=NNNNNN is required")

      # The local database first, before a packet moves. A path that
      # names nothing is the one refusal available for free, and getting
      # it out of the way keeps a typo from being announced to a host
      # and from putting a line on stdout ahead of the refusal.
      with_reader(positional[0]) do |db|
        identity = host_identity(positional[1], code, flags, stdout)
        answer = Serve::Client.roots(positional[1], code, identity)
        shared = answer.shared_with(db.merkle.roots.map(&.hash))
        # Raises `Import::Refused` -- and does so *before* anything is
        # printed about how much is shared, because a base that turns out
        # to be only the empty forest is not "one shared root", it is no
        # shared history at all.
        base = Import.shared_base(db, answer.roots.map(&.hash))

        stdout.puts "theirs #{short(answer.live)}  mine #{short(db.merkle.root_hash)}"
        stdout.puts "#{shared.size} shared root(s); a merge would use #{short(base)}"
        stdout.puts "nothing was fetched -- `burl-backend pull` is the next step"
      end
      OK
    end

    # Fetch a host's snapshot and report what draining it **would** do.
    #
    # ## Three refusals before a byte moves, then no drain at all
    #
    # The order is the design. Relatedness is asked first, off `/roots`,
    # because a fetch that was never going to be drainable is tens of
    # megabytes nobody needed. Then the host is verified and the bytes
    # are checked. Then `Import.report` runs on the file that landed --
    # and **that is where this verb stops**.
    #
    # Applying is `burl-backend merge PATH FETCHED`, which already exists,
    # takes a local file, and knows nothing about a network. That is not
    # an accident of sequencing, it is the answer to "a drain is never a
    # side effect of a fetch": there is **no network verb that applies**,
    # so a remote drain cannot be reached without typing a second command
    # naming a file on this disk. #149 kept reintegration read-only over
    # MCP because "both answers to a conflict discard something somebody
    # wrote"; ADR-0034 §5 held the same line over the route table; this is
    # the third place the rule holds, and it holds by there being nothing
    # here to relax.
    #
    # The conflicts the report predicts stay predicted. Nothing here
    # resolves one, and `merge` does not either -- it queues them for the
    # resolver, which binds `Enter` to neither answer.
    private def self.pull(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[code fingerprint resume])
      return usage(stderr) unless positional.size == 3
      code = flags["code"]? || raise BadArgument.new("--code=NNNNNN is required")
      resume = boolean(flags, "resume")
      resume = true if resume.nil?

      path, url, destination = positional[0], positional[1], positional[2]

      # `related`'s ordering, for its reason: the free refusal first.
      with_database(path) do |db|
        identity = host_identity(url, code, flags, stdout)
        answer = Serve::Client.roots(url, code, identity)
        base = Import.shared_base(db, answer.roots.map(&.hash))
        stdout.puts "related: a merge would use base #{short(base)}"

        unless resume
          stdout.puts "discarded a partial fetch of #{destination}" if Serve::Client.discard_partial(destination)
        end
        unless pull_by_diff(db, url, code, identity, answer, destination, stdout)
          if resume && (parked = Serve::Client.parked(destination))
            stdout.puts "resuming at #{parked[:have]} of #{parked[:length]} bytes"
          end
          fetched = Serve::Client.fetch(url, code, destination,
            resume: resume, identity: identity)
          stdout.puts "#{fetched.path}: #{fetched.bytes} bytes, sha256 verified"
        end
        Serve::RecentHosts.record!(url)
        stdout.puts

        refuse_fetched_non_notebook!(destination, url)
        status = render_report(db.import_report(destination), path, destination, stdout)
        stdout.puts
        stdout.puts "to apply it: burl-backend merge #{path} #{destination}"
        return status
      end
      OK
    end

    # A pull by diff (plan 247, slice B; design note 1930, "Pull and send
    # by diff"): home sends only what `db` lacks, and home is rebuilt at
    # `destination` from that and what `db` holds, so `report` and `merge`
    # read it as they read a whole snapshot. False, with nothing written,
    # when home has no such route or does not serve `db`'s notebook, a whole download is already parked at
    # `destination`, or home failed to send an attachment its tree named
    # even after planning again (`Serve::Client.pull_by_diff`): the caller
    # then downloads the snapshot as before, resuming it if it can.
    #
    # `fetch` keeps the whole download. Its file becomes a notebook of its
    # own, and a rebuilt one would not carry home's notebook id (ADR-0059)
    # or the rows a drain never reads.
    private def self.pull_by_diff(db : Database, url : String, code : String,
                                  identity : Serve::Client::Identity, answer : Serve::Client::Roots,
                                  destination : String, stdout : IO) : Bool
      return false if File.exists?(destination) || Serve::Client.parked(destination)
      got = Serve::Client.pull_by_diff(db, url, code, identity, answer, destination) || return false
      got.missed.each_with_index do |hash, i|
        stdout.puts(i == 0 ? "home could not send attachment #{hash}; asking again" : "home still could not send attachment #{hash}; downloading the whole notebook instead")
      end
      size = got.size || return false
      stdout.puts "#{destination}: #{size} bytes, rebuilt from #{got.received} bytes received " \
                  "(#{got.wanted} of home's root(s) and #{got.objects} object(s) new here)"
      true
    end

    # Send PATH to a serving host, which merges it into its own notebook
    # through `POST /receive` (plan 412 F3 and plan 411 SERVEPUSH, one
    # gesture, ruled "Send" by Paul on 2026-11-16, REVIEW note 1317).
    #
    # ## `pull`'s order, run the other way
    #
    # The local database first, so a path that names nothing is refused
    # for free. Then the host proves its key and is pinned
    # (`host_identity`). Then `/roots` decides relatedness, and
    # `Import.shared_base` refuses a host with no shared history before
    # anything is sent. That is the drain's own "no shared root"
    # refusal, asked from this side, so an unrelated host never
    # receives the file. Only then is a snapshot taken and sent.
    #
    # ## A snapshot, never PATH's own bytes
    #
    # `publish_snapshot_to`, for its documented reason: it is a
    # complete `.burl` that includes committed WAL content, and it
    # stamps nothing. A fork keeps the lineage it already carries, so
    # home recognises it by its own record. A copy stamped here would
    # mint a lineage home has never heard of, and a pinned tree in PATH
    # for every send.
    #
    # ## The host applies; this verb does not resolve
    #
    # The merge runs on the host, against the host's notebook, and only
    # because the host switched receiving on. A conflicting line keeps
    # the host's text and waits there for its owner. Nothing here
    # answers a conflict, on either side (#149).
    #
    # ## PATH is opened read-only
    #
    # `with_source`, as report and snapshot open it, never
    # `with_database`: `Database.open` migrates an older schema and saves,
    # switches a non-WAL file to WAL, and checkpoints on close. Each of
    # those writes PATH, and a fork made by an older burl would be
    # rewritten by sending it (burl-support's F2 on 21b43c18).
    #
    # Nothing answering at the address is `Serve::Client::Unreachable`,
    # caught here around every request so it is one line rather than a
    # socket backtrace (REVIEW note 1317, item 4).
    private def self.send_to(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[code fingerprint anyway])
      return usage(stderr) unless positional.size == 2
      code = flags["code"]? || raise BadArgument.new("--code=NNNNNN is required")
      path, url = positional
      anyway = boolean(flags, "anyway") || false

      with_source(path) do |db|
        begin
          identity = host_identity(url, code, flags, stdout)
          answer = Serve::Client.roots(url, code, identity)
          # A file from before burl recorded history (no `merkle_roots`)
          # shares none with anything. `with_database` would have migrated
          # it, which is the write this verb must not make; read-only, the
          # store's first query would fail on the missing table instead.
          unless db.db.scalar("SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'merkle_roots'").as(Int64) > 0
            raise Import::Refused.new("no shared root: #{path} was written by a burl too old to " \
                                      "record history, so it shares none with that host. Nothing was sent")
          end
          base = Import.shared_base(db, answer.roots.map(&.hash), "Nothing was sent")
          if waits = Proposals.send_waits(Proposals.waiting_from(db, answer.roots.map(&.hash))) # rule:sendwaits
            raise Import::Refused.new("#{waits} burl-backend conflicts #{path} lists what waits")
          end
          # Asked of this send's own `/roots`; `--anyway` is for this send.
          if !anyway && !answer.keeps_files && Attachments.lacks_contents?(db.db)
            raise Import::Refused.new("#{Serve::Client::SEND_OLDER_RECEIVER} Nothing was sent. " \
                                      "To send it anyway, add --anyway=true.")
          end
          stdout.puts "related: a merge would use base #{short(base)}"

          # By diff first (design note 1930, "Up by diff"): the objects of
          # PATH's live tree that home's roots PATH holds do not reach. An
          # older home (404) or a refused drain from objects (409) gets the
          # whole snapshot, as before.
          held = answer.roots.map(&.hash).uniq!.select { |hash| db.merkle.object_kind(hash) }
          sent = Serve::Client.send_up(url, code, db, held, proved: identity) # rule:deskup
          # The snapshot sits in a directory only this user can enter.
          sent ||= PrivateTemp.within(Dir.tempdir, "send.burl", "burl-send") do |snapshot|
            db.publish_snapshot_to(snapshot)
            Serve::Client.send(url, code, snapshot, proved: identity)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError | Serve::Client::Unreachable
          raise Serve::Client::Unreachable.new(Serve::Client.unreachable_sentence(url, path))
        rescue ex : Serve::Client::OlderHome
          # Send's own words for it (R3).
          raise Serve::Client::OlderHome.new(ex.computer, Serve::Client::SEND_NEEDS_UPDATE)
        end
        Serve::RecentHosts.record!(url)
        stdout.puts sent_line(sent)
      end
      OK
    end

    # The Serve panel prints the same line (`Client::Sent#line`).
    private def self.sent_line(sent : Serve::Client::Sent) : String
      sent.line
    end

    # What a stripped export left handles for, and nothing else
    # (ticket #337, ADR-0038).
    #
    # ## Local, and that is the point
    #
    # This is `/roots`' argument one layer down: ADR-0034 SS5 made the
    # root set a route so the shared-root question could be asked before
    # tens of megabytes moved. The same holds for bytes -- what a
    # re-hydration would cost is knowable from the light copy alone,
    # because the whole premise of ADR-0037 is that the handle survives.
    # So this contacts nothing, needs no code, and answers on a `.burl`
    # sitting on a laptop with the network off.
    #
    # A read verb, so it emits one JSON object per line and exits `OK`
    # even when everything in the file is absent -- `copies`' precedent:
    # a script asking what is in a file is asking a question, not
    # checking a gate.
    private def self.absent(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, _flags = options(argv, [] of String)
      return usage(stderr) unless positional.size == 1

      with_reader(positional[0]) do |db|
        Serve::Rehydrate.plan(db).each do |handle|
          stdout.puts(JSON.build { |json| handle.to_json(json) })
        end
      end
      OK
    end

    # `burl-backend trust`, whose work is in cli_trust.cr (plan 411, frame
    # cli-c1-trust). The entry and its options are here because
    # checks.burl-man-verbs reads each verb's options off this file. The
    # frame writes `--verified` bare, and `options` takes `--name=value`
    # only, so the bare flag is spelled out before it is read.
    # `burl-backend upgrade PATH [--yes] [--no-backup]` (plan 1723 UPGRADE):
    # brings one notebook that is not attached to a router up to this
    # build's format, on purpose. Prints the file and both formats, asks
    # unless `--yes`, and keeps the file as it was beside it unless
    # `--no-backup` (`Upgrade.run`).
    #
    # The two flags are taken bare, as Paul wrote them and as the router's
    # verbs take theirs (`router compact --force`), and also as `--yes=true`
    # like this CLI's other flags: a bare one is spelled out before
    # `.options` reads it, so `.options` still refuses anything else, and
    # burl-man-verbs reads the list.
    private def self.upgrade(argv : Array(String), stdout : IO, stderr : IO) : Int32
      argv = argv.map { |argument| {"--yes", "--no-backup"}.includes?(argument) ? "#{argument}=true" : argument }
      paths, flags = options(argv, %w[yes no-backup])
      return usage(stderr) unless paths.size == 1
      path = paths.first
      backup = !boolean(flags, "no-backup")
      Upgrade.drive([{path, path}], boolean(flags, "yes") || false, stdout, stderr) do |_, each|
        Upgrade.run(each, backup: backup)
      end
    end

    # `guidance` takes PATH NOTE VERB, or PATH sign-again [--list]
    # (`cli_guidance_sign.cr`).
    private def self.guidance(rest : Array(String), stdout : IO, stderr : IO) : Int32
      argv = rest.map { |arg| arg == "--list" ? "--list=true" : arg }
      positional, opts = options(argv, %w[list])
      list = boolean(opts, "list") == true
      if positional.size == 2 && positional[1] == "sign-again"
        guidance_sign_again(positional[0], list, stdout, stderr)
      elsif positional.size == 3 && !list
        guidance_verb(positional[0], positional[1], positional[2], stdout, stderr)
      else
        return usage(stderr)
      end
      OK
    end

    private def self.trust(rest : Array(String), stdout : IO, stderr : IO) : Int32
      argv = rest.map { |arg| arg == "--verified" ? "--verified=true" : arg }
      positional, opts = options(argv, %w[name verified])
      trust_verb(positional, opts["name"]?, boolean(opts, "verified") == true, stdout)
    end

    # Fetch every absent attachment's bytes from a host that still has
    # them, verifying each against the handle before it lands
    # (ticket #337, ADR-0038).
    #
    # ## Why this one applies where `pull` stops
    #
    # `pull` fetches a whole database and refuses to drain it, because
    # both answers to a conflict discard something somebody wrote (#149,
    # ADR-0034 SS5). Re-hydration has no two answers: a byte string
    # either hashes to the handle or it does not, nothing is overwritten,
    # and the only transition available is absent to present. So the
    # verb that fetches is also the verb that writes, and there is
    # nothing here for a person to be asked to choose between.
    #
    # **No `/roots` call, deliberately.** Every other network verb asks
    # relatedness first; this one does not need to, and
    # `Serve::Rehydrate`'s header argues it at length -- relatedness is a
    # question about history, a re-hydration writes none, and a related
    # host can no more forge a preimage than an unrelated one.
    #
    # The save is `merge`'s, for `merge`'s reason: filling chunks is an
    # ordinary write, and a CLI process that exited without saving would
    # leave the committed pages in the `-wal` sidecar and hand back a
    # `.burl` that is not the self-contained file ADR-0010 promises.
    # Skipped when nothing was filled, so a re-hydration that found
    # nothing to do does not rewrite the file it was asked about.
    private def self.rehydrate(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[code fingerprint resume])
      return usage(stderr) unless positional.size == 2
      code = flags["code"]? || raise BadArgument.new("--code=NNNNNN is required")
      resume = boolean(flags, "resume")
      resume = true if resume.nil?

      path, url = positional

      # `related`'s ordering: the local database first, so a path that
      # names nothing is refused for free and before a host hears about
      # it.
      with_database(path) do |db|
        handles = Serve::Rehydrate.plan(db)
        if handles.empty?
          stdout.puts "nothing is absent in #{path}"
          next OK
        end

        # Before the host is contacted, and before the count below, for
        # `fetch --resume=false`'s reason: a partial being deliberately
        # abandoned should be gone whether or not the host answers.
        unless resume
          discarded = Serve::Rehydrate.discard_partials(db)
          stdout.puts "discarded #{discarded} partial fetch(es)" if discarded > 0
        end

        identity = host_identity(url, code, flags, stdout)
        stdout.puts "#{handles.size} absent attachment(s), #{handles.sum(&.size_raw)} bytes named"
        # Printed before the transfer, `fetch`'s reason: a person
        # watching a slow one wants to know it is not starting from zero.
        Serve::Rehydrate.parked(db).each do |hash, have|
          stdout.puts "resuming #{hash[0, 12]}... at #{have} bytes"
        end

        report = Serve::Rehydrate.apply!(db, url, code, identity, handles, resume: resume)
        report.filled.each { |h| stdout.puts "filled  #{TerminalText.line(h.name_hint)} (#{h.size_raw} bytes, sha256 verified)" }
        report.already.each { |h| stdout.puts "present #{TerminalText.line(h.name_hint)} (nothing to do)" }
        report.unavailable.each { |h| stdout.puts "absent  #{TerminalText.line(h.name_hint)} -- that host does not have it" }

        save_written(db, stderr) unless report.filled.empty?

        stdout.puts "#{report.filled.size} filled, #{report.unavailable.size} still absent"
        OK
      end
    end

    # Learn which machine answered, refuse if it is not the one the caller
    # named or the one this machine pinned last time, and say which of
    # the three things happened.
    #
    # Every network verb goes through this, so host verification is not
    # something a caller can forget to ask for -- which is the difference
    # between a check and an option. `--fingerprint` only *adds* a
    # comparison against something read off the host's screen; the pin
    # store is consulted either way.
    private def self.host_identity(base_url : String, code : String,
                                   flags : Hash(String, String),
                                   stdout : IO) : Serve::Client::Identity
      # Before anything is sent, so that it can still be stopped.
      Serve::Client.web_server_warning(base_url, code: true).try { |line| stdout.puts line; stdout.flush }
      identity, verdict = Serve::Client.authenticate(base_url, code, flags["fingerprint"]?)
      # The host's new key when it offers one, as its own screen shows.
      shown = identity.shown_fingerprint
      case verdict
      in Serve::KnownHosts::Verdict::Matched
        stdout.puts "host #{shown} (pinned)"
      in Serve::KnownHosts::Verdict::Pinned
        # A new key is kept in known_host_keys, beside the old key's pin
        # in known_hosts, so its line names the folder both are in.
        where = identity.public_key ? Burl::Paths.config_dir : Serve::KnownHosts.path
        stdout.puts "host #{shown} (new; pinned in #{where})"
      in Serve::KnownHosts::Verdict::Unpinnable
        # A URL with no host to key on. Rare, and named rather than
        # silently skipped: "not pinned" is a weaker guarantee than the
        # line above it and the reader should be able to tell.
        stdout.puts "host #{shown} (not pinned: #{base_url} names no host)"
      in Serve::KnownHosts::Verdict::Unpinned
        # Only an `https://` address is left so: nothing is kept from
        # behind a web server.
        stdout.puts "host #{shown} (not pinned: a web server answers at #{base_url})"
      end
      if verdict.matched? && (identity.meeting.try(&.learned?) || identity.meeting.try(&.moved?))
        stdout.puts Serve::Client.new_key_line(identity.name || Serve::KnownHosts.host_of(base_url) || base_url)
      end
      identity
    end

    # Write a whole `.burl` somewhere else, optionally without the
    # attachment bytes (ticket #333, ADR-0037).
    #
    # ## Why this is not `export --without-attachments`
    #
    # #333 proposes that spelling and it is taken. `burl-backend export`
    # is `export PATH NOTE [--depth]`, which writes a note subtree to
    # stdout as JSON; it exports *notes*, not a database. Overloading it
    # would give one verb two incompatible arities and two different
    # kinds of output, distinguished only by whether the second argument
    # happened to name a note or a path that did not exist yet -- which
    # is exactly the "a typo opens the wrong file" failure `.options`
    # refuses unknown flags to avoid.
    #
    # `snapshot` instead, because ADR-0034 already spent a section
    # establishing the word: a snapshot is a complete copy published to a
    # fresh inode that mints no lineage, and it is `#publish_snapshot_to`
    # in the library. A stripped snapshot is that with the bytes left
    # behind. The verb also fills a real gap -- there was no way to ask
    # for a snapshot from the command line at all, only over HTTP.
    #
    # `--without-attachments=true` rather than a bare `--without-
    # attachments`, and it is this module's one-rule-instead-of-two: see
    # its header on why every flag here takes a value.
    #
    # **The source is never written.** It is opened with `.with_source`
    # (cli_spec, "leaves an older-schema source byte-identical"), so a
    # copy of an older file keeps that schema, its roots and its
    # checkpoints, and the next burl to open the copy migrates it. The
    # strip runs on the copy, so nothing here can delete an attachment,
    # which was the owner's explicit requirement.
    # The Fork dialog as a verb (plan 412, F1). Each box is a
    # `--name=true|false` flag starting where the dialog's box starts.
    # `--depth` with `--children=false` is refused rather than ignored,
    # for `export_html`'s reason: a dropped option reads as a different
    # fork from the one that was written.
    #
    # `.with_database`, not `.with_source`: a fork writes home's record
    # of it into PATH, so PATH has to be opened for writing.
    private def self.fork(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, opts = options(argv, %w[children depth links-out backlinks guidance last-accepted stamp answer])
      return usage(stderr) unless positional.size == 3
      path, note_arg, destination = positional
      # `!= false` is "ticked unless the flag says false": absent and
      # `=true` both start ticked, as the dialog's boxes do.
      children = boolean(opts, "children") != false
      if !children && opts.has_key?("depth")
        raise BadArgument.new("--depth counts levels of children, and --children=false carries none")
      end
      choices = Fork::Choices.new(
        children: children,
        links_out: boolean(opts, "links-out") != false,
        backlinks: boolean(opts, "backlinks") == true,
        guidance: boolean(opts, "guidance") != false,
        depth: opts.has_key?("depth") ? depth_of(opts) : Int32::MAX,
        last_accepted: boolean(opts, "last-accepted") == true)

      if said = opts["answer"]?
        return fork_answer(path, note_arg, destination, choices, said, boolean(opts, "stamp"), stdout)
      end

      report = ->(note : Note, result : Fork::Result) do
        stdout.puts(JSON.build do |json|
          json.object do
            json.field "source", path
            json.field "fork", result.path
            json.field "note", note.stable_id
            json.field "notes", result.note_count
            json.field "bytes", result.bytes
            json.field "copy_id", result.copy_id
            json.field "root", result.root
            json.field "guidance", result.guidance
          end
        end)
      end

      # `--stamp=false` (plan 1507, BUG syncfreeze): build the fork and
      # record nothing at home. PATH is then opened as a reader
      # (`.open_source`, never written) so a burl-ui can run this as a
      # child while it holds PATH, and adopts the file itself
      # (`Fork.adopt!`). Absent and `=true` stamp, as before.
      if boolean(opts, "stamp") == false
        require_notebook_file!(path)
        reader = open_source(path)
        begin
          note = resolve_note(Notes.new(reader.db), note_arg)
          report.call(note, Fork.build_only!(reader, note.id, destination, choices))
        ensure
          reader.close
        end
        return OK
      end

      with_database(path) do |db|
        note = resolve_note(Notes.new(db.db), note_arg)
        result = Fork.write!(db, note.id, destination, choices)
        save_written(db, stderr)
        report.call(note, result)
        OK
      end
    end

    # `fork --answer=FORMAT`, with `--stamp=false` and `-` for DESTINATION:
    # no fork file. The sync answer is worked out (`Fork.answer`) for a
    # peer at that format and written to standard output.
    private def self.fork_answer(path : String, note_arg : String, destination : String,
                                 choices : Fork::Choices, said : String, stamp : Bool?, stdout : IO) : Int32
      format = said.to_i?
      raise BadArgument.new("--answer takes a notebook format, a number") unless format
      unless stamp == false && destination == "-"
        raise BadArgument.new("--answer goes with --stamp=false and - for DESTINATION")
      end
      require_notebook_file!(path)
      reader = open_source(path)
      begin
        asked = resolve_note(Notes.new(reader.db), note_arg)
        Fork.write_answer(Fork.answer(reader, asked.id, choices, format), stdout)
      ensure
        reader.close
      end
      OK
    end

    private def self.snapshot(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[without-attachments])
      return usage(stderr) unless positional.size == 2
      path, destination = positional
      without = boolean(flags, "without-attachments") || false

      # Asked here rather than left to `VACUUM INTO`'s own refusal, for
      # `Database#save_copy_to`'s reason: publishing over a `.burl`
      # somebody has been editing is the worst thing this could do and
      # there is no undo. `#publish_stripped_snapshot_to` renames into
      # place, and `rename(2)` clobbers unconditionally.
      if File.exists?(destination)
        raise Import::Refused.new("#{destination} already exists; snapshot never overwrites")
      end

      with_source(path) do |db|
        report = without ? db.publish_stripped_snapshot_to(destination) : begin
          db.publish_snapshot_to(destination)
          nil
        end
        # A snapshot copies the shortcuts table and both conflict queues
        # whole, stripped or not, so the source's counts are the copy's
        # (#420, #433). The strip deletes only from `sqlar` and
        # `file_chunks`.
        conflicts, shortcuts = Serve.carry_counts(db)
        render_snapshot(path, destination, report, stdout, shortcuts, conflicts)
      end
    end

    # Written as a pure function of the report for `.render_stats`'
    # reason -- a spec can hand it one it built by hand.
    #
    # `bytes_left_behind` is the stored size that did not travel and
    # `bytes_named` the original size the handles still claim; the two
    # differ by however well the content compressed, and printing only
    # one of them would make a stripped export of already-compressed
    # media look like it saved nothing.
    #
    # `shortcuts` (#420) is printed for every snapshot, stripped or not,
    # with `shortcuts_note` saying what they are when there are any: a
    # shortcut is a path on this machine, so in the copy it is a row that
    # can never open, and the person making the copy is told.
    #
    # `conflicts_note` (#433) is `Serve.carries`' conflict clause, the
    # line `burl-backend serve` prints, and is there only when the copy
    # carries open conflicts. It is called rather than reworded so the two
    # verbs cannot drift apart. Shortcuts go to it as 0 because
    # `shortcuts_note` already says what they are.
    def self.render_snapshot(path : String, destination : String,
                             report : Strip::Report?, stdout : IO,
                             shortcuts : Int32 = report.try(&.shortcuts) || 0,
                             conflicts : Int32 = 0) : Int32
      stdout.puts(JSON.build do |json|
        json.object do
          json.field "source", path
          json.field "snapshot", destination
          json.field "bytes", File.size(destination)
          json.field "shortcuts", shortcuts
          Strip.shortcuts_sentence(shortcuts).try { |note| json.field "shortcuts_note", note }
          Serve.carries("a copy", conflicts, 0).try { |note| json.field "conflicts_note", note }
          json.field "attachments" do
            if report
              report.to_json(json)
            else
              json.scalar nil
            end
          end
        end
      end)
      OK
    end

    # Whether an address the kernel bound is one only this machine can
    # reach. Asked of the *bound* address rather than the flag, so
    # `--bind=localhost` and `--bind=127.0.0.1` get the same answer and a
    # resolver that surprises us cannot make the warning wrong.
    private def self.loopback?(address : String) : Bool
      Socket::IPAddress.new(address, 0).loopback?
    rescue
      false
    end

    # --- options ---

    # Split `argv` into positional arguments and `--name=value` options,
    # refusing anything `allowed` does not name.
    #
    # Hand-rolled rather than `OptionParser`, which writes its own errors
    # to `STDOUT` and calls `exit` — both of which this module exists to
    # not do. `Burl::CLI.run` is a function of an `argv` and two `IO`s so
    # that a spec can be the shell without there being a shell, and a
    # parser that reached for the process would take that back.
    #
    # An unknown option is a refusal and not a positional argument. That
    # is the whole reason `allowed` is passed in: a typo'd `--projekt=x`
    # silently treated as a path is a run that opens the wrong file, and
    # a typo'd filter silently ignored is a report that is quietly about
    # every task instead of some of them — which a CI job would publish
    # without ever suspecting it.
    private def self.options(argv : Array(String),
                             allowed : Array(String)) : {Array(String), Hash(String, String)}
      positional = [] of String
      found = {} of String => String

      argv.each do |argument|
        unless argument.starts_with?("--")
          positional << argument
          next
        end
        name, separator, value = argument[2..].partition('=')
        if separator.empty?
          raise BadArgument.new("#{argument} takes a value — write #{argument}=VALUE")
        end
        unless allowed.includes?(name)
          raise BadArgument.new(
            "unknown option #{argument.inspect}; #{describe(allowed)}")
        end
        if found.has_key?(name)
          raise BadArgument.new("--#{name} given twice, with #{found[name].inspect} " \
                                "and #{value.inspect}")
        end
        found[name] = value
      end

      {positional, found}
    end

    private def self.describe(allowed : Array(String)) : String
      return "this command takes no options" if allowed.empty?
      "this command takes #{allowed.map { |name| "--#{name}" }.join(", ")}"
    end

    # `--done=true` / `--done=false`, and nothing else — not `yes`, not
    # `1`. `Tasks`' `done` is `Bool?` and the third state is *omitting*
    # the flag, so the two spellings that exist are the two that mean
    # something.
    private def self.boolean(opts : Hash(String, String), name : String) : Bool?
      value = opts[name]?
      return nil unless value
      case value
      when "true"  then true
      when "false" then false
      else
        raise BadArgument.new("--#{name} must be true or false, got #{value.inspect}")
      end
    end

    private def self.integer(opts : Hash(String, String), name : String) : Int64?
      value = opts[name]?
      return nil unless value
      value.to_i64? || raise BadArgument.new("--#{name} must be a note id, got #{value.inspect}")
    end

    private def self.date(opts : Hash(String, String), name : String) : Time?
      value = opts[name]?
      return nil unless value
      Todotxt.parse_date(value) ||
        raise BadArgument.new("--#{name} must be a YYYY-MM-DD date, got #{value.inspect}")
    end

    # Validated against `Tasks.reads?` rather than against a list spelled
    # out here: the legal values *are* the note formats that hold tasks,
    # and there is no second set to keep in step with the first.
    private def self.task_source(opts : Hash(String, String)) : String?
      value = opts["source"]?
      return nil unless value
      return value if Tasks.reads?(value)
      raise BadArgument.new("--source must be #{Tasks::FORMAT} or " \
                            "#{Tasks::MARKDOWN_FORMAT}, got #{value.inspect}")
    end

    # `--depth=all` is a word rather than a number a caller has to guess
    # is big enough. The tree cannot cycle (`Notes#would_cycle?` is what
    # enforces that before a move), so `Int32::MAX` levels is every
    # descendant and terminates; making a caller write a magic number for
    # the commonest case — export this subtree — is how a magic number
    # ends up copied into every script that ever needed one.
    private def self.depth_of(opts : Hash(String, String)) : Int32
      value = opts["depth"]?
      return 0 unless value
      return Int32::MAX if value == "all"
      depth = value.to_i32?
      unless depth && depth >= 0
        raise BadArgument.new("--depth must be a whole number of levels or all, " \
                              "got #{value.inspect}")
      end
      depth
    end

    # --- shared ---

    # What both drain verbs say when the engine reports the non-event and
    # declines to name an earlier import — which happens on a copy
    # published and handed straight back, with no `imports` row to point
    # at.
    UNMOVED = "the copy has not changed since it was published"

    # `burl-backend repair-guidance PATH [--keep=HASH]` (plan 280, BUG
    # GUIDANCEDUP AC 3). The dry run reads through `.with_source`, which
    # does not migrate, so a file a newer build has not yet upgraded keeps
    # its format and every older burl can still open it. The apply needs
    # `.with_database`, which would upgrade it one way, so it refuses an
    # older format first and leaves the upgrade to the person.
    private def self.repair_guidance(argv : Array(String), stdout : IO, stderr : IO) : Int32
      positional, flags = options(argv, %w[keep])
      return usage(stderr) unless positional.size == 1
      path = positional.first
      unless keep = flags["keep"]?
        found = with_source(path) { |db| GuidanceRepair.scan(db) }
        render_guidance_scan(path, found, stdout)
        return found.doubled.empty? ? OK : DOUBLED
      end
      version = with_source(path) { |db| db.db.scalar("PRAGMA user_version").as(Int64) }
      if version < Migrate::CURRENT_VERSION
        raise Import::Refused.new("#{path} is in an older format than this burl writes; " \
                                  "upgrade burl on this machine first, then run this again")
      end
      with_database(path) do |db|
        applied = GuidanceRepair.apply!(db, keep)
        # The repair has committed by here. A reader holding the file stops
        # only the checkpoint into PATH, and CheckpointBusy's own sentence,
        # "nothing was written", would then be false (burl-support, P5).
        pending = begin
          db.save
          false
        rescue Database::CheckpointBusy
          true
        end
        stdout.puts "note #{applied.title.inspect}: kept #{applied.kept.hash[0, GuidanceRepair::KEEP_MIN]} " \
                    "(#{applied.kept.rows.size} lines), removed #{applied.removed} lines; " \
                    "the tree before is kept as #{applied.pin}"
        if pending
          stdout.puts "the repair is written, but another program holds #{path} open, so it waits " \
                      "in #{path}-wal until a burl saves the file"
        end
      end
      OK
    end

    private def self.render_guidance_scan(path : String, found : GuidanceRepair::Scan, stdout : IO) : Nil
      carry = "#{found.carriers} #{found.carriers == 1 ? "note carries" : "notes carry"} guidance"
      if found.doubled.empty?
        # A first line that read "no doubled guidance" above a note it then
        # says cannot be repaired read as all clear (plan 280 backlog,
        # GUIDANCEREPAIR cosmetics (b)). Said as what the run found.
        suspect = found.ambiguous.size + found.unconfirmed.size + found.hints.size
        if suspect.zero?
          stdout.puts "no doubled guidance (#{carry})"
        else
          stdout.puts "nothing can be repaired automatically, but #{suspect} #{suspect == 1 ? "note's guidance looks" : "notes' guidance looks"} " \
                      "doubled (#{carry}):"
        end
      end
      found.doubled.each do |doubled|
        stdout.puts "note #{doubled.note_id} #{doubled.title.inspect} (#{doubled.note_stable_id[0, 8]}…): " \
                    "guidance is two versions interleaved, #{doubled.line_count} lines"
        doubled.halves.each do |half|
          stdout.puts "  #{half.hash[0, GuidanceRepair::KEEP_MIN]}  #{half.rows.size} lines  #{half.origin}" \
                      "  (accepted here: #{half.accepted ? "yes" : "no"})"
        end
        x, y = doubled.halves
        [{x, y}, {y, x}].each do |(half, other)|
          only = half.rows.map(&.[1]) - other.rows.map(&.[1])
          next if only.empty?
          stdout.puts "  only in #{half.hash[0, GuidanceRepair::KEEP_MIN]}: #{only.size} #{only.size == 1 ? "line" : "lines"}, " \
                      "first: #{one_line(only.first).inspect}"
        end
        stdout.puts "  to keep one: burl-backend repair-guidance #{path} --keep=HASH"
      end
      found.ambiguous.each do |ambiguous|
        stdout.puts "note #{ambiguous.note_id} #{ambiguous.title.inspect}: two different pairs of earlier " \
                    "versions explain its guidance, so nothing can be repaired automatically"
      end
      found.unconfirmed.each do |unconfirmed|
        stdout.puts "note #{unconfirmed.note_id} #{unconfirmed.title.inspect}: its guidance is the two versions " \
                    "#{unconfirmed.hashes.map(&.[0, GuidanceRepair::KEEP_MIN]).join(" and ")} that the drain of " \
                    "#{unconfirmed.joined_at} joined, but the tree before that drain is gone, so a doubling cannot " \
                    "be told from two real additions; nothing can be repaired automatically"
      end
      found.hints.each do |hint|
        if joined_at = hint.joined_at
          stdout.puts "note #{hint.note_id} #{hint.title.inspect}: it holds lines of two versions the drain of " \
                      "#{joined_at} joined, edited since, so nothing can be repaired automatically"
        else
          stdout.puts "note #{hint.note_id} #{hint.title.inspect}: #{hint.repeats} non-blank lines repeat; " \
                      "no two earlier versions explain it, so nothing can be repaired automatically"
        end
      end
      stdout.puts "nothing written"
    end

    # `pull`'s download is a file the host chose the bytes of: its sha256
    # only says they arrived as sent, not that they are a notebook
    # (NOTBURL-FETCH, plan 412). A host serving something else is refused
    # here, before `Import.report` opens it.
    #
    # The download is REMOVED. `Serve::Client.fetch` refuses a destination
    # that exists, so a kept file would make the retry fail on its own
    # name; it is not a notebook, so there is nothing to merge or inspect
    # in it; and this command created it (`fetch` refused an existing one),
    # so no file of anyone's is deleted. `fetch` itself keeps what it
    # downloads, because it makes no claim about what the file is.
    private def self.refuse_fetched_non_notebook!(destination : String, url : String) : Nil
      require_notebook_file!(destination, "compare")
    rescue NotANotebook
      File.delete?(destination)
      raise NotANotebook.new(destination, message: "#{destination} is not a burl notebook: the host at #{url} " \
                                                   "served something else, so nothing was compared or written, " \
                                                   "and the download was removed so you can pull again to the same name")
    end

    private def self.with_database(path : String, &)
      require_notebook_file!(path)
      db = Database.open(path)
      begin
        yield db
      ensure
        db.close
      end
    end

    # A file that exists and is not a burl notebook gets `NotANotebook`
    # before any verb opens it (NOTBURL, plan 412). Three shapes:
    #
    #   - no bytes: SQLite reads it as an empty database, and the opens
    #     below would migrate it into a new notebook, so a verb that was
    #     handed it by mistake wrote to it;
    #   - bytes without SQLite's header: text, or some other format;
    #   - SQLite's header and no `notes` table. Only a file stamped
    #     `user_version` 0 is asked: a notebook is stamped from v1 on, and
    #     a v0 notebook is the one old shape that still has the table, so
    #     the table is what tells it from any other SQLite file.
    #
    # A missing file is not this check's to report
    # (`Database::NotFoundError` says it). `create` never calls this: an
    # empty or missing file is what it makes a notebook of.
    def self.require_notebook_file!(path : String, purpose : String = "read") : Nil
      return unless File.file?(path)
      stamped = File.size(path).zero? ? nil : Migrate.stamped_version(path)
      raise NotANotebook.new(path, purpose) unless stamped
      raise NotANotebook.new(path, purpose) if stamped.zero? && !v0_notes_table?(path)
    end

    # Whether a file stamped 0 has a `notes` table, asked through the
    # read-only handle `.with_source` uses, so nothing is written. When
    # SQLite cannot answer (busy, hot journal, unwritable folder) this says
    # yes and leaves the verb's own open to name the real reason, in its
    # own typed line.
    private def self.v0_notes_table?(path : String) : Bool
      db = open_source(path)
      begin
        db.db.scalar("SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'notes'").as(Int64) > 0
      ensure
        db.close
      end
    rescue SQLite3::Exception
      true
    end

    # PATH for a verb that only reads it: opened `.with_source`, never
    # migrated, and refused in one line when it is older than this build,
    # because the verbs that use it read the current schema (plan 285,
    # REVIEW 1604 Q19). A newer file is left to the open, as before.
    private def self.with_reader(path : String, &)
      require_notebook_file!(path)
      if File.file?(path) && (stamped = Migrate.stamped_version(path)) && stamped < Migrate::CURRENT_VERSION
        raise OlderNotebook.new(path, stamped)
      end
      with_source(path) { |db| yield db }
    end

    # `guidance show` reads and its siblings write, through one dispatch.
    private def self.with_guidance_db(path : String, verb : String, &)
      if verb == "show"
        with_reader(path) { |db| yield db }
      else
        with_database(path) { |db| yield db }
      end
    end

    # PATH for a verb that copies it and must never write it: report and
    # snapshot. Not `.with_database`, because `Database.open` migrates an
    # older schema and then saves, and the save prunes checkpoints.
    # `checkpoint_on_close: false` because a PATH a crash left with WAL
    # frames would otherwise be rewritten when this handle closes.
    # `query_only: false` because SQLite refuses `VACUUM INTO` under
    # `query_only`, although it writes only the new file. `read_only: true`
    # opens PATH `SQLITE_OPEN_READONLY` instead, so SQLite refuses any write
    # through this handle while `VACUUM INTO` still runs (plan 285 Backlog,
    # lane-readonlyopen).
    #
    # A bare SQLITE_BUSY becomes `Database::OpenBusy`, the one line
    # naming PATH that `Database.open` gives a held file. `.open_reader`
    # does not convert it, and a reader meets it when a writer has PATH
    # exclusively, as on a rollback-journal file mid-commit (cli_spec,
    # "report on a busy PATH"). A typed refusal is re-raised as it is.
    #
    # This handle reports extended result codes (existing_file_connection.cr),
    # so BUSY is compared on its low byte, as every BUSY variant was before.
    #
    # SQLITE_READONLY_ROLLBACK becomes `HotJournal`. A read-only handle
    # cannot roll a hot journal back, so SQLite refuses even a SELECT, and
    # the read-write open this replaced rolled it back silently, which
    # wrote PATH (R1, cli_spec, "on a PATH with a hot journal").
    # SQLITE_READONLY_DIRECTORY becomes `ReadOnlyFolder`. The code is
    # SQLite's own verdict. Finding a `-journal` beside PATH is not: a stale
    # one sits beside a WAL notebook in a read-only folder too (D1).
    #
    # A `-wal` with no `-shm` in such a folder is the one case SQLite gives
    # no extended reason for: a plain SQLITE_CANTOPEN on the first read.
    # So `WalWithoutShm` is decided from the files, and only from exactly
    # that state, so every clause of its line is true when it prints:
    # the `-wal` is there and can be read (so it can be copied), the `-shm`
    # is not, and the folder is not writable (CANTOPENWAL).
    private def self.with_source(path : String, &)
      require_notebook_file!(path)
      db = open_source(path)
      begin
        yield db
      ensure
        db.close
      end
    rescue ex : SQLite3::Exception
      raise ex unless ex.class == SQLite3::Exception
      raise Database::OpenBusy.new(path) if ex.code & 0xff == Database::SQLITE_BUSY
      raise HotJournal.new(path) if ex.code == SQLITE_READONLY_ROLLBACK
      raise ReadOnlyFolder.new(path) if ex.code == SQLITE_READONLY_DIRECTORY
      raise WalWithoutShm.new(path) if ex.code == SQLITE_CANTOPEN && wal_without_shm_in_read_only_folder?(path)
      raise ex
    end

    # Readable too: an unreadable `-wal` gives the same 14, in any folder,
    # and the line's advice to copy it would then fail (W1).
    private def self.wal_without_shm_in_read_only_folder?(path : String) : Bool
      File.exists?("#{path}-wal") && File::Info.readable?("#{path}-wal") &&
        !File.exists?("#{path}-shm") &&
        !File::Info.writable?(File.dirname(File.expand_path(path)))
    end

    # SQLite's extended codes for a read refused on a read-only handle:
    # a hot journal it may not roll back, and a WAL file whose `-wal` it
    # may not create. And the plain code a `-wal` with no `-shm` gets.
    SQLITE_READONLY_ROLLBACK  =  776
    SQLITE_READONLY_DIRECTORY = 1544
    SQLITE_CANTOPEN           =   14

    # The handle `.with_source` opens, on its own so a spec can try to
    # write through it (cli_spec, "the handle report and snapshot open
    # refuses a write").
    def self.open_source(path : String) : Database
      Database.open_reader(path, query_only: false, checkpoint_on_close: false, read_only: true)
    end

    # A hash, shortened the way every message in `Burl::Import` shortens
    # one: enough to name a root in a sentence, never enough to paste
    # back. No verb here takes a hash as an argument, so there is no round
    # trip for the truncation to break.
    private def self.short(hash : String?) : String
      return "(none)" unless hash
      hash.size > 12 ? "#{hash[0, 12]}…" : hash
    end

    # A title or a preview, flattened to one line.
    #
    # A note title cannot contain a newline but a block preview can, and
    # both arrive here from listings whose contract is one change per
    # line. Flattened rather than truncated: a caller counting lines is
    # what a stray newline breaks, and a caller wanting the full text of a
    # conflicted block has `conflicts` to ask.
    private def self.one_line(text : String) : String
      text.scrub.gsub(/\s*\n\s*/, " ")
    end
  end
end
