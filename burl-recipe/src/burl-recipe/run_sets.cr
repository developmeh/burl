module BurlRecipe
  class Run
    # A set step (plan 430, RL4; ADR-0064, ruling 8): a built-in given a
    # set runs once per item, every item in one write window, so the step
    # writes all of them or none. Each item is passed as the hidden
    # argument `_item`, an object of strings: a row's cells, filled as a
    # quote is. In the step's own quotes, `{field}` reads the item's
    # field, which wins over a name an earlier step bound.

    # The token filling `step`'s set slot, or nil for a step given no set.
    private def set_token(step : Step) : Token?
      step.slots.each { |slot, token| return token if slot.kind.set? }
      nil
    end

    # The rows `token` holds. The linter has marked JSON that is not rows,
    # so a run never meets one; this says why if it does.
    private def rows_of(token : Token) : Rows
      rows = Sets.from_json(token.text)
      raise PathMissing.new(rows) if rows.is_a?(String)
      rows
    end

    # The verb's arguments for one row: the step's own, read with the
    # row's fields bound, and the row as `_item`.
    private def item_args(step : Step, row : Row) : JSON::Any
      filled = {} of String => String
      row.cells.each { |field, cell| filled[field] = expand(cell) }
      outer = @bindings
      scope = outer.dup
      filled.each { |field, cell| scope[field] = cell }
      @bindings = scope
      hash = begin
        arguments(step).try(&.as_h) || {} of String => JSON::Any
      ensure
        @bindings = outer
      end
      hash["_item"] = JSON::Any.new(filled.transform_values { |cell| JSON::Any.new(cell) })
      JSON::Any.new(hash)
    end

    # The items a set step is given: the rows written on its line or under
    # it, or the tasks or rows a name holds (plan 430, RL5).
    private def set_items(step : Step) : Array(Row) | Array(Task)
      token = set_token(step).not_nil!
      return rows_of(token).items if token.kind.json?
      bound = @bindings[token.text]? || raise PathMissing.new("#{token.text} has no value")
      case bound
      when Tasks then bound.items
      when Rows  then bound.items
      else            raise PathMissing.new("#{token.text} is not tasks or rows")
      end
    end

    # A task's label is its text, as a row's is its key.
    private def item_label(item : Row | Task) : String
      item.is_a?(Row) ? item.key : item.text
    end

    # The verb's arguments for one task: the step's own, and the task as
    # `_item` (plan 430, RL5).
    private def item_args(step : Step, task : Task) : JSON::Any
      hash = arguments(step).try(&.as_h) || {} of String => JSON::Any
      hash["_item"] = task.to_json_any
      JSON::Any.new(hash)
    end

    # Each row's preview, in order, writing nothing, as one node. What the
    # verb cannot predict is said once for the step, not once per row.
    private def compile_set(step : Step, verb : String) : Plan::Node
      items = [] of Item
      at = 0
      begin
        set_items(step).each_with_index do |row, k|
          at = k + 1
          preview = @host.preview(verb, item_args(step, row))
          items << Item.new(at, item_label(row), preview.changes, preview.unpredicted)
        end
      rescue ex : Refused | PathMissing
        return Plan::Refused.new(step, "would fail: #{ex.message}", slot_notes(step), items, at)
      end
      changes = items.flat_map(&.changes)
      Plan::Write.new(step, changes, items.flat_map(&.unpredicted).uniq!, changes.map(&.note_id).uniq!, items)
    end

    # Runs every row in one write window. A row that fails rolls back the
    # rows before it, so nothing from the step is kept; the record lists
    # those rows, none kept, and the row it failed at.
    private def execute_set(record : Record, step : Step, verb : String) : Nil
      items = [] of Item
      at = 0
      begin
        @host.atomically do
          set_items(step).each_with_index do |row, k|
            at = k + 1
            args = item_args(step, row)
            preview = @host.preview(verb, args)
            done = preview.changes.empty? ? nil : @host.run(verb, args).copy_with(item: item_label(row))
            items << Item.new(at, item_label(row), preview.changes, preview.unpredicted, done)
          end
        end
      rescue ex : Refused | PathMissing
        record.items = items.map(&.copy_with(done: nil))
        record.failed_item = at
        return fail(record, ex.message || "refused")
      end
      record.items = items
      record.changes = items.flat_map(&.changes)
      record.unpredicted = items.flat_map(&.unpredicted).uniq!
      record.outcome = items.any?(&.done) ? Outcome::Written : Outcome::AlreadyDone
      record.bindings = @bindings.dup
      record.kinds = @kinds.dup
    end
  end
end

module BurlRecipe
  class Run
    # One step's preview as things stand now, writing nothing: what
    # step-through shows before a set step runs, its changes under each
    # row (REVIEW 2153, frame rl4-02).
    def preview_step(step : Step) : Foresight
      @written = {} of Int64 => Int32
      sight(compile_step(step, {} of String => Int32))
    end

    # The rows a set step is given, or nil for a step given none.
    def rows_given(step : Step) : Rows?
      token = set_token(step) || return nil
      rows = Sets.from_json(token.text)
      rows.is_a?(Rows) ? rows : nil
    end
  end
end
