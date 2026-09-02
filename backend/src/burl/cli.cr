require "./database"
require "./import"
require "./conflicts"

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
  module CLI
    # Done, and nothing is waiting.
    OK = 0
    # Refused: a precondition failed and nothing was written.
    REFUSED = 1
    # Succeeded, and conflicts are waiting for a person.
    CONFLICTS = 2

    USAGE = <<-TEXT
      usage: burl-backend (create|open) PATH
             burl-backend (report|merge) PATH COPY
             burl-backend conflicts PATH
             burl-backend resolve PATH ID (mine|theirs)
             burl-backend copies PATH
             burl-backend forget PATH COPY_ID

      exit: 0 nothing waiting, 1 refused (nothing written), 2 conflicts waiting
      TEXT

    # The whole program, minus the process. `argv` is `ARGV` — without
    # the program name, as Crystal already hands it over — and the two
    # `IO`s are the split this module's comment describes.
    def self.run(argv : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      command = argv[0]?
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
        return usage(stderr) unless rest.size == 2
        report(rest[0], rest[1], stdout)
      when "merge"
        return usage(stderr) unless rest.size == 2
        merge(rest[0], rest[1], stdout)
      when "conflicts"
        return usage(stderr) unless rest.size == 1
        conflicts(rest[0], stdout)
      when "resolve"
        return usage(stderr) unless rest.size == 3
        resolve(rest[0], rest[1], rest[2], stdout, stderr)
      when "copies"
        return usage(stderr) unless rest.size == 1
        copies(rest[0], stdout)
      when "forget"
        return usage(stderr) unless rest.size == 2
        forget(rest[0], rest[1], stdout, stderr)
      else
        usage(stderr)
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


    rescue e : Import::Error | Conflicts::Error | Database::NotFoundError | Database::AlreadyExistsError
      stderr.puts "burl-backend: #{e.message}"
      REFUSED
    end

    private def self.usage(stderr : IO) : Int32
      stderr.puts USAGE
      REFUSED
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
      with_database(path) { |db| count_line(db, path, stdout) }
    end

    private def self.count_line(db : Database, path : String, stdout : IO) : Int32
      stdout.puts "#{path}: #{db.db.scalar("SELECT count(*) FROM notes").as(Int64)} note(s)"
      OK
    end

    # --- reintegration ---

    # The dry run: what draining `copy` into `path` *would* do.
    #
    # The engine half of this is `Database#import_report`, which is where
    # "writes nothing" is actually guaranteed; this side's only
    # obligation is not to undo that, which means no `#save` and no
    # second verb on the way past. Opening the home database at all still
    # runs `Migrate.run` — `Database.open` brings an older schema forward
    # and saves it — and that is not an exception being carved out here
    # so much as the price of opening the file, paid identically by
    # `burl-backend open`. Nothing touches the copy.
    private def self.report(path : String, copy : String, stdout : IO) : Int32
      with_database(path) { |db| render_report(db.import_report(copy), path, copy, stdout) }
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
      stdout.puts

      if report.empty?
        stdout.puts "nothing would change"
        stdout.puts
        stdout.puts "nothing was written"
        return OK
      end

      stdout.puts "notes"
      if report.notes.empty?
        stdout.puts "  (none)"
      else
        report.notes.each do |note|
          stdout.puts "  #{note.kind.ljust(8)}  #{one_line(note.title)}  (#{short(note.stable_id)})"
        end
      end
      stdout.puts

      stdout.puts "blocks"
      if report.blocks.empty?
        stdout.puts "  (none)"
      else
        report.blocks.each do |block|
          stdout.puts "  #{block.kind.ljust(8)}  #{one_line(block.note_title)} / " \
                      "#{short(block.block_stable_id)}  #{one_line(block.preview)}"
        end
      end
      stdout.puts

      stdout.puts "#{report.notes.size} note change(s), " \
                  "#{report.blocks.size} block change(s), " \
                  "#{report.conflict_count} conflict(s)"
      # Said outright rather than left to be inferred. The whole hazard of
      # a preview verb is that its output reads exactly like the real
      # one's, and the last line is the one a person scrolls back to.
      stdout.puts "nothing was written"

      report.clean? ? OK : CONFLICTS
    end

    # Do the drain.
    private def self.merge(path : String, copy : String, stdout : IO) : Int32
      with_database(path) do |db|
        result = db.import_from!(copy)

        if result.nothing_to_do
          # The friendly non-event, and `OK` rather than `REFUSED`: a
          # nightly `merge` of a copy nobody touched has done exactly what
          # it was asked to, and a script that treated this as failure
          # would page somebody every night the laptop stayed shut.
          stdout.puts "nothing to do: #{result.detail || UNMOVED}"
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
        db.save

        stdout.puts "merged #{copy} into #{path}"
        stdout.puts "import #{result.import_id}"
        stdout.puts "root   #{short(result.merged_root)}"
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
      with_database(path) do |db|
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
          subject = row.scalar? ? "note fields" : "block #{short(row.block_stable_id)}"
          title = one_line(row.note_title || "(deleted)")
          stdout.puts "conflict #{row.id}  note #{title.inspect} " \
                      "(#{short(row.note_stable_id)})  #{subject}"
          render_side(stdout, "base", row.base_text, "absent (new on both sides)")
          render_side(stdout, "mine", row.mine_text, "absent (deleted here; theirs edited it)")
          render_side(stdout, "theirs", row.theirs_text, "absent")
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
    private def self.copies(path : String, stdout : IO) : Int32
      with_database(path) do |db|
        rows = db.published_copies
        if rows.empty?
          stdout.puts "no published copies"
          next OK
        end
        rows.each do |row|
          state = row.consumed? ? "drained #{row.consumed_at}" : "never drained"
          stdout.puts "#{row.copy_id}  published #{row.created_at}  #{state}"
        end
        stdout.puts
        stdout.puts "#{rows.size} copy(s) pinned — each holds a tree this database cannot free."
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
        db.save
        stdout.puts "forgot #{copy_id}; nothing here holds its fork tree, " \
                    "and draining that copy refuses once this database moves on"
        OK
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
        db.save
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

    # --- shared ---

    # What both drain verbs say when the engine reports the non-event and
    # declines to name an earlier import — which happens on a copy
    # published and handed straight back, with no `imports` row to point
    # at.
    UNMOVED = "the copy has not changed since it was published"

    private def self.with_database(path : String, &)
      db = Database.open(path)
      begin
        yield db
      ensure
        db.close
      end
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
      text.gsub(/\s*\n\s*/, " ")
    end
  end
end
