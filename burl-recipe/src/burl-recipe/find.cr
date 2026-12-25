module BurlRecipe
  # `Find` (SPEC 2, *Finding things in a note*), which always gives a list,
  # and the steps that cut one, `First of calls` and `Last 3 of calls`
  # (Paul, 2026-12-21, a remark in REVIEW 2890: "Maybe we should not allow
  # for the mutation of find and instead provide a way to slice the first
  # off an array which would still be an array of 1").
  module Find
    FIND = "find"
    # `Find note linking to`, which needs no `in` (Paul, note 3043): the
    # notes that link to a note.
    FIND_LINKING = "find.linking"
    # The words that bring archived notes back (Paul, note 3070).
    ARCHIVED = "including archived"
    # The slot that says what to find and where.
    SLOT = "what"

    CUT_FIRST = "first.of"
    CUT_LAST  = "last.of"
    CUTS      = {CUT_FIRST => "First", CUT_LAST => "Last"}
    STEPS     = [FIND, FIND_LINKING, CUT_FIRST, CUT_LAST]

    # `Find`, whose result is what each step asks for (`Linter#giving`), and
    # each cut once for every kind of list, with a number and without, tasks
    # first, whose words the step list shows.
    def self.signatures : Array(Signature)
      find = Signature.new("Find {what: text}", FIND, Kind::Lines, Origin::BuiltIn, shapes: {SLOT => Shape::Places})
      cuts = CUTS.flat_map do |name, word|
        ([Kind::Tasks] + Kind.values.select(&.set?)).uniq!.flat_map do |kind|
          list = kind.to_s.downcase
          [Signature.new("#{word} of {x: #{list}}", name, kind, Origin::BuiltIn),
           Signature.new("#{word} {n: text} of {x: #{list}}", name, kind, Origin::BuiltIn, shapes: {"n" => Shape::Number})]
        end
      end
      [find] + linking + cuts
    end

    # With `in`, a find reads what is directly under, archived ones
    # included, so it takes no `#{ARCHIVED}`.
    # Whether a step finds across the whole notebook: a find with no `in`.
    def self.across?(signature : Signature) : Bool
      signature.name == FIND_LINKING && !signature.pattern.split.includes?("in")
    end

    # Whether any of `steps`, or of the steps a verb among them runs, does.
    def self.across?(steps : Array(Run::Step)) : Bool
      waiting = steps.dup
      while step = waiting.pop?
        return true if across?(step.signature)
        waiting.concat(step.inner)
      end
      false
    end

    # Until many writes make one tree update (BATCH-TREE, note 3044), a run
    # nobody pressed that finds across the notebook takes none of these.
    NOT_BY_ITSELF = {"delete.note", "note.archive", "note.move"}
    # What such a run records.
    PRESS_RUN = "This recipe finds notes across the whole notebook and deletes, moves or archives. " \
                "It cannot do that by itself yet. Press run."

    # The mark on that step, true of a recipe whatever runs it.
    PRESS_RUN_MARK = "This works when you press run. A schedule, a trigger or a to-do line cannot run it yet."

    # The first of a recipe's `steps` that keeps it from running by itself,
    # nil when none does. A call to a verb note is named for what it runs.
    def self.not_by_itself(steps : Array(Run::Step)) : Run::Step?
      return unless across?(steps)
      steps.find { |step| deletes_or_moves?(step) }
    end

    private def self.deletes_or_moves?(step : Run::Step) : Bool
      NOT_BY_ITSELF.includes?(step.signature.name) || step.inner.any? { |inner| deletes_or_moves?(inner) }
    end

    private def self.linking : Array(Signature)
      words = "Find note linking to {to: note}"
      [words, "#{words} #{ARCHIVED}", "#{words} in {n: note}", "#{words} in {n: notes}"].map do |pattern|
        Signature.new(pattern, FIND_LINKING, Kind::Notes, Origin::BuiltIn)
      end
    end

    DOCS = {
      FIND_LINKING => %(Gives the notes that link to a note, by title, as Find note linking to [[Roadmap]]. ) +
                      %(Add #{ARCHIVED} to get those in Archive too, or in [[Home]] to get only the notes just under it.),
      FIND => %(Gives what a note holds as a list: heading, h1 to h6, table, code, line, task, note or attachment, ) +
              %(told apart by named or like, as Find heading named "Log" in [[Plan]], ) +
              %(or by a query, as Find "h2[Costs] table" in [[Plan]].),
      CUT_FIRST => "Gives the first item of a list, or the first few, as a list. A list with fewer gives what it has.",
      CUT_LAST  => "Gives the last item of a list, or the last few, as a list. A list with fewer gives what it has.",
    }

    # A step whose Find gives an empty list as the notes are now
    # (burl-coordinator, 2026-12-21). It is a gray note and no problem,
    # since the notes can change before the run. `stops` is whether the step
    # gives several names, which an empty list cannot be split into. `start`
    # and `stop` are the columns of the words after Find.
    record Nothing, line : Int32, start : Int32, stop : Int32, stops : Bool do
      def self.of(raw : String, read : StepRead, stops : Bool) : Nothing
        after = read.words[0][1]
        from = after + raw[after..].size - raw[after..].lstrip.size
        to = read.names.first?.try { |name| raw[0...name.start].rstrip.rchop("as").rstrip.size } || raw.rstrip.size
        new(read.line, from, to, stops)
      end

      def message : String
        stops ? "This finds nothing now, so a run would stop here." : "This finds nothing now."
      end
    end

    # The kind of list Find gives for a thing of kind `one`. A table is its
    # rows, which are one.
    def self.gives(one : Kind) : Kind
      one.set? ? one : one.pair || one
    end

    # What `Find first ...` is marked with: Find gives them all, and the step
    # after it cuts the list `name` holds.
    def self.first_problem(name : String?) : String
      name ||= "found"
      "Find gives a list. Leave out first, end the step with as #{name}, and write First of #{name} on the next line."
    end
  end
end
