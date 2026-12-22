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

    # One step's preview as things stand now, writing nothing: what
    # step-through shows before a set step runs, its changes under each
    # row (REVIEW 2153, frame rl4-02).
    def preview_step(step : Step) : Foresight
      forget_writes!
      sight(compile_step(step, {} of String => Int32))
    end
  end
end
