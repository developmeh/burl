module BurlRecipe
  class Run
    # What Find gives: what the host finds in the note, or in every note of
    # a list, as one list in their order.
    private def read_find(step : Step) : Value
      written = Places.of(step.slots, Find::SLOT)
      source = written.source || raise PathMissing.new("this step names no note")
      notes = case held = slot_value(*source)
              when Int64 then [held]
              when Notes then listed(held, written)
              else            raise PathMissing.new("a note, or a list of notes, is needed here")
              end
      want = step.signature.result || Kind::Lines
      lists = find_in(notes, written).map do |note, value|
        kind = Run.kind_of(value)
        unless kind == want
          raise Refused.new("#{@host.title(note) || "note #{note}"} gives #{Linter.a(kind)} here, not #{Linter.a(want)}")
        end
        value
      end
      Run.joined(lists) || Run.nothing(want)
    end

    # `Find note linking to`. Across the notebook, archived notes only when
    # the words ask; with `in`, what is directly under, as `Find note named`
    # reads a note. Never the recipe's own note.
    private def read_linking(step : Step) : Value
      given = step.slots.to_h { |slot, token| {slot.name, slot_value(slot, token)} }
      target = given["to"]?.as?(Int64) || raise PathMissing.new("a note is needed here")
      found = @host.linking(target).items
      items = case within = given["n"]?
              when Nil   then step.signature.pattern.ends_with?(Find::ARCHIVED) ? found : found.reject(&.archived)
              when Int64 then under([within], found)
              when Notes then under(within.items.map(&.id), found)
              else            raise PathMissing.new("a note, or a list of notes, is needed here")
              end
      Notes.new(items.reject { |item| item.id == step.recipe })
    end

    # Of the notes directly under each of `parents`, in their order, those
    # among `found`. No parents is no notes, never the whole notebook.
    private def under(parents : Array(Int64), found : Array(NoteItem)) : Array(NoteItem)
      wanted = found.map(&.id).to_set
      kids = parents.uniq.flat_map { |id| (@host.placed(id) || notes_of(id)).items }
      kids.select { |item| wanted.includes?(item.id) }.uniq!(&.id)
    end

    # The notes of a list `Find` looks in. Asked for by its words, a thing is
    # looked for only in the notes that can hold it. A query is read by every
    # note as its own format reads it.
    private def listed(notes : Notes, written : Places::Written) : Array(Int64)
      type = written.type
      return notes.items.map(&.id) if type.nil? || written.query
      holding(notes.items, type)
    end

    # The notes a step passed over, of the `notes` in its list: `over` of
    # them can hold no `what`, "tasks".
    record Passed, notes : Int32, over : Int32, what : String

    # The step being read, when it passed notes over; its preview says so.
    @passed : Passed? = nil

    # Each note of `items` once, without those whose format can hold no
    # `type`. In a list such a note gives nothing and the step goes on, where
    # one note named alone is a mistake (burl-coordinator, 2026-12-22).
    private def holding(items : Array(NoteItem), type : String) : Array(Int64)
      notes = items.uniq(&.id)
      what = nil.as(String?)
      kept = notes.reject do |item|
        missing = item.format.try { |format| Places.missing(type, format) }
        what = missing if missing
        !!missing
      end
      what.try { |word| @passed = Passed.new(notes.size, notes.size - kept.size, word) }
      kept.map(&.id)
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

    # Lists of one kind as one, joined once, so many notes cost what their
    # items do. Rows of several tables have the columns of all of them, and
    # a row is empty in one its own table has not got. Nil for no lists.
    def self.joined(lists : Array(Value)) : Value?
      first = lists.first? || return nil
      return first if lists.size == 1
      case first
      when Rows
        rows = lists.map(&.as(Rows))
        columns = rows.flat_map(&.columns).uniq!
        Rows.new(columns, rows.flat_map(&.items).map { |row| row.copy_with(cells: columns.to_h { |name| {name, row.cells[name]? || ""} }) })
      when Tasks       then Tasks.new(lists.flat_map(&.as(Tasks).items))
      when Notes       then Notes.new(lists.flat_map(&.as(Notes).items))
      when Attachments then Attachments.new(lists.flat_map(&.as(Attachments).items))
      when Headings    then Headings.new(lists.flat_map(&.as(Headings).items))
      when Codes       then Codes.new(lists.flat_map(&.as(Codes).items))
      when Lines       then Lines.new(lists.flat_map(&.as(Lines).items))
      else                  first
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
