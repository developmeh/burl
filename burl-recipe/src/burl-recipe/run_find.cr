module BurlRecipe
  class Run
    # What Find gives: what the host finds in the note, or in every note of
    # a list, as one list in their order.
    private def read_find(step : Step) : Value
      written = Places.of(step.slots, Find::SLOT)
      source = written.source || raise PathMissing.new("this step names no note")
      notes = case held = slot_value(*source)
              when Int64 then [held]
              when Notes then held.items.map(&.id)
              else            raise PathMissing.new("a note, or a list of notes, is needed here")
              end
      want = step.signature.result || Kind::Lines
      all = nil.as(Value?)
      find_in(notes, written).each do |note, value|
        kind = Run.kind_of(value)
        unless kind == want
          raise Refused.new("#{@host.title(note) || "note #{note}"} gives #{Linter.a(kind)} here, not #{Linter.a(want)}")
        end
        before = all
        all = before ? Run.joined(before, value) : value
      end
      all || Run.nothing(want)
    end

    # `First of calls` and `Last 3 of calls`: the items at that end of the
    # list, in its order, and all of them when it has fewer.
    private def read_cut(step : Step) : Value
      many = 1
      list = nil.as(Value?)
      step.slots.each do |slot, token|
        if slot.name == "n"
          many = token.text.to_i? || raise Refused.new("#{token.text} is too many")
        else
          list = slot_value(slot, token)
        end
      end
      given = list || raise PathMissing.new("a list is needed here")
      Run.cut(given, many, last: step.signature.name == Find::CUT_LAST)
    end

    # Each note that holds what is asked for, in the order of `notes`, and
    # what it holds. Notes and files are looked for by their names, directly
    # under each note; the host finds the rest, in one read of them all.
    private def find_in(notes : Array(Int64), written : Places::Written) : Array({Int64, Value})
      words = written.words.try { |given| filled(*given) }
      case written.type
      when "note"
        notes.compact_map do |note|
          items = notes_of(note).items.select { |item| named?(item.title, written.how, words) }
          {note, Notes.new(items).as(Value)} unless items.empty?
        end
      when "attachment"
        notes.compact_map do |note|
          items = attachments_of(note).items.select { |item| named?(item.filename, written.how, words) }
          {note, Attachments.new(items).as(Value)} unless items.empty?
        end
      else
        return [] of {Int64, Value} if notes.empty?
        ask = Ask.new(notes[0], written.type, written.how, words, written.query.try { |query| filled(*query) }, date_words)
        found = @host.things(notes.uniq, ask)
        notes.compact_map { |note| found[note]?.try { |value| {note, value.as(Value)} } }
      end
    end

    private def named?(name : String, how : String?, words : Filled?) : Bool
      return true unless words
      how == "like" ? words.glob.matches?(name) : name.compare(words.text, case_insensitive: true) == 0
    end

    # The kind of a value `Find` was given: always a list.
    def self.kind_of(value : Value) : Kind
      case value
      when Rows        then Kind::Rows
      when Tasks       then Kind::Tasks
      when Notes       then Kind::Notes
      when Attachments then Kind::Attachments
      when Headings    then Kind::Headings
      when Codes       then Kind::Codes
      else                  Kind::Lines
      end
    end

    # An empty list of `kind`.
    def self.nothing(kind : Kind) : Value
      case kind
      when .rows?        then Rows.new([] of String, [] of Row)
      when .tasks?       then Tasks.new([] of Task)
      when .notes?       then Notes.new([] of NoteItem)
      when .attachments? then Attachments.new([] of Attached)
      when .headings?    then Headings.new([] of HeadingItem)
      when .codes?       then Codes.new([] of CodeItem)
      else                    Lines.new([] of LineItem)
      end
    end

    # Two lists of one kind as one. Rows of two tables have the columns of
    # both, and a row is empty in one its own table has not got.
    def self.joined(a : Value, b : Value) : Value
      case a
      when Rows
        other = b.as(Rows)
        columns = a.columns | other.columns
        Rows.new(columns, (a.items + other.items).map { |row| row.copy_with(cells: columns.to_h { |name| {name, row.cells[name]? || ""} }) })
      when Tasks       then Tasks.new(a.items + b.as(Tasks).items)
      when Notes       then Notes.new(a.items + b.as(Notes).items)
      when Attachments then Attachments.new(a.items + b.as(Attachments).items)
      when Headings    then Headings.new(a.items + b.as(Headings).items)
      when Codes       then Codes.new(a.items + b.as(Codes).items)
      when Lines       then Lines.new(a.items + b.as(Lines).items)
      else                  b
      end
    end

    # `many` items from one end of a list, as a list of the same kind.
    def self.cut(value : Value, many : Int32, last : Bool) : Value
      case value
      when Rows        then Rows.new(value.columns, ends(value.items, many, last))
      when Tasks       then Tasks.new(ends(value.items, many, last))
      when Notes       then Notes.new(ends(value.items, many, last))
      when Attachments then Attachments.new(ends(value.items, many, last))
      when Headings    then Headings.new(ends(value.items, many, last))
      when Codes       then Codes.new(ends(value.items, many, last))
      when Lines       then Lines.new(ends(value.items, many, last))
      else                  raise PathMissing.new("a list is needed here")
      end
    end

    private def self.ends(items : Array(T), many : Int32, last : Bool) : Array(T) forall T
      last ? items.last(many) : items.first(many)
    end
  end
end
