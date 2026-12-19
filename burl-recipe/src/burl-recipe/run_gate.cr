module BurlRecipe
  class Run
    # A recipe's `Skip if <clause>` or `Only if <clause>` line: its note
    # line, which of the two it is, and the clause (ADR-0064, section 7).
    record Condition, line : Int32, skip : Bool, clause : Clause::Any

    # One condition checked: the clause's verdict, and whether it stops
    # the run. `Only if` stops it when false, `Skip if` when true.
    record Checked, condition : Condition, verdict : Clause::Verdict do
      def stops? : Bool
        condition.skip == verdict.truth
      end
    end

    # The recipe's conditions, checked in order before its first step.
    property conditions = [] of Condition

    # Whether this run is a late occurrence of its schedule: what
    # `missed` reads.
    property? late = false

    # The conditions checked so far, in order, the one that skipped the
    # run last. Empty until the run starts.
    getter checked = [] of Checked

    getter host : Host

    @gated = false

    # Checks the conditions, once, before the first step: every one must
    # let the run go on, and the first that does not skips it, named in
    # `#checked`'s last entry (REVIEW 2149: a skipped run writes nothing
    # and offers no override). Step-through calls this first, so it stops
    # on the conditions before any step runs. A run that goes on compiles
    # its plan here (`compile.cr`). True when the run goes on.
    def gate! : Bool
      return !@status.skipped? if @gated
      @gated = true
      @conditions.each do |condition|
        checked = Checked.new(condition, Clause.check(condition.clause, self))
        @checked << checked
        if checked.stops?
          @status = Status::Skipped
          return false
        end
      end
      # Going on, so the run compiles its plan against the notebook as it
      # is now, and follows that plan from here.
      compile_start!
      # Checked and going on: paused before the first step, as step-through
      # shows it, until a step runs.
      @status = Status::Paused unless @conditions.empty? || @records.empty?
      true
    end

    # Whether the conditions have been checked, let the run go on, and no
    # step has run yet: step-through stopped on them (rl6-06).
    def at_gate? : Bool
      @status.paused? && !@checked.empty? && @records.all?(&.outcome.pending?)
    end

    # The condition that skipped the run, or nil.
    def skipped_by : Checked?
      @checked.last? if @status.skipped?
    end

    # The conditions as a preview would find them, run or not, checking
    # each until one stops the run. Nothing is written or remembered.
    def foresee_conditions : Array(Checked)
      out = [] of Checked
      @conditions.each do |condition|
        out << Checked.new(condition, Clause.check(condition.clause, self))
        break if out.last.stops?
      end
      out
    end

    # The conditions of a recipe `parsed` from its text, in order. A line
    # that reads no clause is left out: the linter has marked it, and a
    # marked recipe runs nothing.
    def self.conditions(parsed : NoteModule) : Array(Condition)
      block = parsed.export || return [] of Condition
      return [] of Condition unless block.kind.recipe?
      block.lines.compact_map do |line|
        next unless line.is_a?(Meta) && Steps::CONDITIONS.includes?(line.key)
        clause = Clause.parse(Lexer.tokens(line.value))
        next if clause.is_a?(String)
        Condition.new(line.line, line.key == "Skip if", clause)
      end
    end
  end
end
