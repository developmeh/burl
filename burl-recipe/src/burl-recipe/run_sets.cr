module BurlRecipe
  class Run
    # A step given a set (plan 430, RL4; ADR-0064, ruling 8). Since RL8 unit
    # 4b1 no built-in takes a set: burl's steps that go through a list are
    # its own verb text (`Stdlib`), a list call that runs the host's step
    # for one item per item, all in one write. What is left here reads the
    # set a step is given, for the slot that takes rows and for the panel.

    # The rows `token` holds, each cell filled as a quote is, once: a value
    # in one is text from then on. The linter has marked JSON that is not
    # rows, so a run never meets one; this says why if it does.
    private def rows_of(token : Token) : Rows
      rows = Sets.from_json(token.text)
      raise PathMissing.new(rows) if rows.is_a?(String)
      Rows.new(rows.columns, rows.items.map { |row| row.copy_with(cells: row.cells.transform_values { |cell| expand(cell) }) })
    end

    # A step given a row, or rows, fails when a word in braces in one of its
    # texts is both a column of it and a bound name: which was meant is not
    # burl's to guess. The linter marks one whose columns the step writes
    # itself, and those of a row a name holds are known only here.
    private def check_columns!(step : Step) : Nil
      columns = given_columns(step)
      return if columns.empty?
      step.slots.each do |slot, token|
        next if slot.literal || token.block.try(&.fence) || !(token.kind.quoted? || token.kind.block?)
        words = token.kind.block? ? Braces.of_block(token.text).map(&.word) : Braces.of(token.text).map(&.word)
        twice = words.find { |word| columns.includes?(word) && @bindings.has_key?(word) && !Linter::DATE_WORDS.includes?(word) }
        raise Refused.new(Linter.two_meanings(twice)) if twice
      end
    end

    # The column names of the row or the rows `step` is given. A row whose
    # cells have no names gives none.
    private def given_columns(step : Step) : Array(String)
      step.slots.flat_map do |slot, token|
        next [] of String unless slot.kind.row? || slot.kind.rows?
        next Sets.fields(token.text) if token.kind.json?
        case value = token.kind.word? ? named(token.text) : nil
        when Row  then value.named ? value.cells.keys : [] of String
        when Rows then value.items.first?.try(&.named) ? value.columns : [] of String
        else           [] of String
        end
      end
    end

    # One step's preview as things stand now, writing nothing: what
    # step-through shows before a set step runs, its changes under each
    # row (REVIEW 2153, frame rl4-02).
    def preview_step(step : Step) : Foresight
      forget_writes!
      sight(compile_step(step, {} of String => Int32))
    end
  end
end
