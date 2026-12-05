module BurlRecipe
  module Clause
    # A checked clause: whether it is true, and what was found, said in
    # the clause's own words with the number or text found (Paul, REVIEW
    # 2149: "use real words"): "Inbox has 0 open tasks, not 1" when false,
    # "Inbox has 1 open task" when true. `past` says it as a record of a
    # run says it afterwards: "Inbox had 0 open tasks, not 1".
    record Verdict, truth : Bool, says : String, past : String

    # The verbs a verdict is said with, and what each reads as afterwards.
    PAST = {"has" => "had", "reads" => "read", "is" => "was", "exists" => "existed"}

    # A verdict on `subject`, said with `verb` and then `rest`.
    def self.verdict(truth : Bool, subject : String, verb : String, rest : String = "") : Verdict
      tail = rest.empty? ? "" : " #{rest}"
      Verdict.new(truth, "#{subject} #{verb}#{tail}", "#{subject} #{PAST[verb]}#{tail}")
    end

    # Checks `clause` against the notebook `run`'s host reads, writing
    # nothing. A link may use the run's date words and bound names
    # (`[[Journal > {today}]]`), filled as a quoted value is.
    def self.check(clause : Any, run : Run) : Verdict
      Check.new(run).verdict(clause)
    end

    # One check. A note the link names that does not exist makes every
    # clause about it false, saying so; `exists` is the one that asks.
    private struct Check
      def initialize(@run : Run)
      end

      def verdict(clause : Any) : Verdict
        case clause
        in Missed
          Clause.verdict(@run.late?, "this run", "is", @run.late? ? "late" : "on time")
        in Exists
          found, called = note(clause.note)
          found ? Clause.verdict(true, called, "exists") : missing(called)
        in Count
          about(clause.note) { |id, name| count(clause, id, name) }
        in Child
          about(clause.note) { |id, name| child(clause, id, name) }
        in Line
          about(clause.note) { |id, name| line(clause, id, name) }
        in Cell
          about(clause.note) { |id, name| cell(clause, id, name) }
        end
      end

      private def missing(name : String) : Verdict
        Clause.verdict(false, "there", "is", "no note #{name}")
      end

      private def about(token : Token, & : Int64, String -> Verdict) : Verdict
        id, name = note(token)
        return missing(name) unless id
        yield id, name
      end

      # The note a link names, and what to call it: its title, or the
      # link's text when no note has it.
      private def note(token : Token) : {Int64?, String}
        ref = token.ref
        target = ref.try(&.target) || token.text.lchop("[[").rchop("]]")
        id = if target.includes?('{')
               begin
                 @run.resolve_path(@run.expand(target))
               rescue Run::PathMissing
                 nil
               end
             else
               ref.try { |r| @run.host.resolve(r) }
             end
        {id, id.try { |i| @run.host.title(i) } || @run.expand(target)}
      end

      private def count(clause : Count, id : Int64, name : String) : Verdict
        found = counted(clause.counted, id) ||
                return Clause.verdict(false, name, "has", "no table")
        found_words = "#{found} #{clause.counted.noun(found)}"
        return Clause.verdict(true, name, "has", found_words) if clause.compare.holds?(found, clause.n)
        Clause.verdict(false, name, "has", "#{found_words}, not #{clause.compare.words(clause.n)}")
      end

      # How many of `what` note `id` has; nil for rows of a note with no
      # table.
      private def counted(what : Counted, id : Int64) : Int32?
        host = @run.host
        case what
        in Counted::OpenTasks then host.task_counts(id).try(&.[0]) || 0
        in Counted::DoneTasks then host.task_counts(id).try(&.[1]) || 0
        in Counted::Tasks     then host.task_counts(id).try(&.sum) || 0
        in Counted::Children  then host.child_count(id) || 0
        in Counted::Rows      then table(id).try(&.rows.size)
        end
      end

      private def child(clause : Child, id : Int64, name : String) : Verdict
        title = @run.expand(clause.title)
        return Clause.verdict(true, name, "has", "a child #{title.inspect}") if @run.host.child(id, title)
        Clause.verdict(false, name, "has", "no child #{title.inspect}")
      end

      private def line(clause : Line, id : Int64, name : String) : Verdict
        want = @run.expand(clause.text)
        lines = @run.host.note_text(id).try(&.[1].split('\n')) || [] of String
        text = lines[clause.n - 1]? || return Clause.verdict(false, name, "has", "no line #{clause.n}")
        matched(text.strip == want.strip, "line #{clause.n} of #{name}", text.strip, want)
      end

      private def cell(clause : Cell, id : Int64, name : String) : Verdict
        want = @run.expand(clause.text)
        table = table(id) || return Clause.verdict(false, name, "has", "no table")
        column = table.header.index(clause.column) ||
                 return Clause.verdict(false, name, "has", "no column #{clause.column}")
        row = table.rows[clause.row - 1]? || return Clause.verdict(false, name, "has", "no row #{clause.row}")
        text = row.cells[column]? || ""
        matched(text == want.strip, "cell #{clause.column} of row #{clause.row} of #{name}", text, want)
      end

      # "<subject> reads "found"", and when it is not what was wanted,
      # ", not "wanted"".
      private def matched(truth : Bool, subject : String, found : String, want : String) : Verdict
        rest = truth ? found.inspect : "#{found.inspect}, not #{want.inspect}"
        Clause.verdict(truth, subject, "reads", rest)
      end

      # The note's first table, read as markdown reads it; nil when the
      # note is in another format or has none.
      private def table(id : Int64) : BurlMd::Table?
        format, body = @run.host.note_text(id) || return nil
        return nil unless format == "markdown"
        BurlMd.tables(body).first?
      end
    end
  end
end
