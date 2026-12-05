module BurlRecipe
  # What an example's `Expect` line says (ADR-0064, section 8 and ruling
  # 5; plan 430, RL7): a clause from the built-in set conditions use
  # (`Clause`, slice RL6), or one about the run itself:
  #
  # ```
  # Expect [[Today]] has 1 open task
  # Expect the run changed nothing
  # Expect the run fails at line 4
  # ```
  #
  # `missed` is a condition's alone: an example has no schedule to miss.
  module Expectations
    # `the run changed nothing`.
    record Unchanged

    # `the run fails at line N`.
    record FailsAt, n : Int32

    alias Any = Clause::Any | Unchanged | FailsAt

    # The mark on an `Expect` line that says nothing burl can check.
    def self.help : String
      counted = Clause::Counted.values.map(&.noun(2)).join(" / ")
      ["burl cannot check this. Write one of these:",
       "[[note]] has N #{counted}",
       "[[note]] exists        [[note]] has a child \"title\"",
       "line N of [[note]] reads \"text\"",
       "cell <column> of row N of [[note]] reads \"text\"",
       "the run changed nothing        the run fails at line N",
       "(N may be a number, \"no\", \"at least N\" or \"at most N\")"].join('\n')
    end

    MISSED = "\"missed\" is for Skip if and Only if: an example has no schedule to miss."

    # The clause `tokens` say, after `Expect`, or the mark's text.
    def self.parse(tokens : Array(Token)) : Any | String
      words = tokens.map { |t| t.kind.word? ? t.text.downcase : "" }
      if words[0, 2]? == ["the", "run"]
        return Unchanged.new if words == ["the", "run", "changed", "nothing"]
        if words.size == 6 && words[2, 3] == ["fails", "at", "line"]
          n = words[5].to_i? || return help
          return n < 1 ? help : FailsAt.new(n)
        end
        return help
      end
      case clause = Clause.parse(tokens)
      when String         then help
      when Clause::Missed then MISSED
      else                     clause
      end
    end

    # Checks `clause` against the finished `run`, whose host is still the
    # example's notebook. `changed` is how many notes the run made,
    # changed or deleted there.
    def self.check(clause : Any, run : Run, changed : Int32) : Clause::Verdict
      case clause
      in Unchanged
        return said(true, "the run changed nothing") if changed.zero?
        said(false, "the run changed #{changed} #{changed == 1 ? "note" : "notes"}, not nothing")
      in FailsAt
        at = run.records.find(&.outcome.failed?).try(&.step.line)
        return said(true, "the run fails at line #{clause.n}") if at == clause.n
        return said(false, "the run fails at line #{at}, not #{clause.n}") if at
        said(false, "the run does not fail")
      in Clause::Count, Clause::Child, Clause::Exists, Clause::Line, Clause::Cell, Clause::Missed
        Clause.check(clause, run)
      end
    end

    private def self.said(truth : Bool, text : String) : Clause::Verdict
      Clause::Verdict.new(truth, text, text)
    end
  end
end
