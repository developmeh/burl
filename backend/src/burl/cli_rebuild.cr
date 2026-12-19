require "./import"
require "./cli_trust"

module Burl
  module CLI
    # `burl-backend merge PATH COPY --rebuild-record` and `report` with the
    # same flag (plan 2542, REBUILDWAY; DESIGN 2689, frame 3). A copy whose
    # lines do not match its own record is stopped. With the flag, `merge`
    # says what it will do and waits for `rebuild` typed at the terminal
    # itself, through the reader `trust add` uses (`.trust_tty`), never
    # stdin: a script or an agent with no terminal cannot turn the stop
    # into a merge. `report` writes nothing, so it asks nothing. On a copy
    # that matches its record the flag does nothing. A fork has no way
    # through, and is told so.
    REBUILD_FLAG  = "--rebuild-record"
    REBUILD_HINT  = "Its lines can still be merged, as an unsigned copy: add #{REBUILD_FLAG}."
    REBUILD_FORK  = "A fork's lines cannot be imported this way."
    REBUILD_WILL  = "Its record will be rebuilt from its lines, and it will be merged as an unsigned copy."
    REBUILD_ASK   = "Type rebuild to merge it: "
    REBUILD_WORD  = "rebuild"
    REBUILD_NOTTY = "merging a rebuilt copy needs a terminal to type into. Import it in the app instead."
    REBUILD_NO    = "nothing was merged."

    # The stop as this surface words it: the engine's sentence and, under
    # it, what the person can do. Printed by `.run`'s rescue as any refusal.
    class RebuildRefused < Import::Refused
    end

    # Whether `rest` is PATH COPY, or PATH COPY and the flag.
    private def self.rebuild_args?(rest : Array(String)) : Bool
      rest.size == 2 || (rest.size == 3 && rest[2] == REBUILD_FLAG)
    end

    # Runs `plain`, the verb as it always ran. When the copy is stopped
    # for its record: without the flag, or for a fork, the stop with its
    # second line; with it, the two lines, `ask`, then `rebuilt`.
    private def self.rebuilding(copy : String, flag : Bool, stdout : IO, ask : Proc(Nil), plain : Proc(T),
                                rebuilt : Proc(T)) : T forall T
      plain.call
    rescue stopped : Import::RecordMismatch
      raise RebuildRefused.new("#{stopped.message}\n#{REBUILD_FORK}") unless stopped.way_through?
      raise RebuildRefused.new("#{stopped.message}\n#{REBUILD_HINT}") unless flag # rule:rebuildflag
      stdout.puts "#{copy} does not match its own record of its notes."
      stdout.puts REBUILD_WILL
      ask.call
      rebuilt.call
    end

    # The typed word, or the refusal: no terminal, or any other answer.
    private def self.rebuild_word! : Nil
      answer = trust_tty.call(REBUILD_ASK) || raise RebuildRefused.new(REBUILD_NOTTY)
      raise RebuildRefused.new(REBUILD_NO) unless answer.strip == REBUILD_WORD # rule:rebuildword
    end

    private def self.merge_import(db : Database, copy : String, flag : Bool, stdout : IO) : Import::Result
      rebuilding(copy, flag, stdout, -> { rebuild_word! },
        -> { db.import_from!(copy) }, -> { db.import_from!(copy, rebuild_record: true) })
    end

    private def self.report_import(db : Database, copy : String, flag : Bool, stdout : IO) : Import::Report
      rebuilding(copy, flag, stdout, -> { nil },
        -> { db.import_report(copy) }, -> { db.import_report(copy, rebuild_record: true) })
    end
  end
end
