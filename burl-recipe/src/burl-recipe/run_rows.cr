module BurlRecipe
  class Run
    # What `Rows from ... taking` makes: for each item, a row for every way
    # to pick one of each thing taken, the first changing slowest.
    private def read_rows_from(step : Step) : Rows
      list = nil.as(Value?)
      taken = [] of {Slot, Token}
      step.slots.each do |slot, token|
        slot.part ? (taken << {slot, token}) : (list = slot_value(slot, token))
      end
      items = Run.items(list || raise PathMissing.new("a list is needed here"))
      found = taken.map { |slot, token| slot.part.try(&.role.field?) ? nil : asked(items, slot, token) }
      rows = items.flat_map do |item|
        cells = taken.map_with_index { |(slot, token), k| cells(item, slot, token, found[k]) }
        Indexable.cartesian_product(cells).map { |row| Made.row(row) }
      end
      Rows.new((1..taken.size).map(&.to_s), rows)
    end

    # What the query at `token` finds in each of `items`, which are notes:
    # one read of them all.
    private def asked(items : Array(Value), slot : Slot, token : Token) : Hash(Int64, Value)
      notes = items.compact_map(&.as?(Int64)).uniq!
      return {} of Int64 => Value if notes.empty?
      @host.things(notes, Ask.new(notes[0], query: filled(slot, token), days: date_words))
    end

    # What one thing taken gives for `item`: a field's one cell, a count's
    # one, or a cell for each thing the query found in it. With `or blank`
    # after the query, nothing found is one empty cell.
    private def cells(item : Value, slot : Slot, token : Token, found : Hash(Int64, Value)?) : Array(String)
      unless found
        name = token.text.lchop('.')
        value = Fields.read(item, name, @host) || raise Refused.new("#{written(item)} has no #{name}")
        return [one_line(written(value) || "", name)]
      end
      things = item.is_a?(Int64) ? found[item]?.as?(SetValue) : nil
      return [(things.try(&.count) || 0).to_s] if slot.part.try(&.role.count?)
      return slot.part.try(&.blank) ? [""] : [] of String if things.nil? || things.count == 0
      RowsFrom.problem(Run.kind_of(things.as(Value))).try { |problem| raise Refused.new(problem) }
      things.item_labels.map { |text| one_line(text, "it") }
    end

    private def one_line(text : String, name : String) : String
      return text unless text.includes?('\n')
      raise Refused.new("#{name} has more than one line here, and a cell holds one")
    end

    # The items of a list, each as a name holds one; one note is itself.
    def self.items(value : Value) : Array(Value)
      all = [] of Value
      case value
      when Notes       then value.items.each { |item| all << item.id }
      when Rows        then value.items.each { |item| all << item }
      when Tasks       then value.items.each { |item| all << item }
      when Attachments then value.items.each { |item| all << item }
      when Headings    then value.items.each { |item| all << item }
      when Codes       then value.items.each { |item| all << item }
      when Lines       then value.items.each { |item| all << item }
      else                  all << value
      end
      all
    end
  end
end
