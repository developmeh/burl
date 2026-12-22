module BurlRecipe
  class Run
    # One of a step's split names, the value it takes and its kind.
    record Part, name : String, value : Value, kind : Kind

    # What each of `step`'s split names takes from `value`, the value the
    # step read (RL8, REVIEW 2468 item 1). On a list, the names before the
    # last take one item each, in order, and the last takes the rest, as
    # a list. `Destructure` names a row's cells in its columns' order, as
    # text, and fewer names take the first columns (item 8); on a task it
    # names its parts by name (RL8 unit 5c). `_` takes its place and gives
    # nothing, so what it stands for is in no part (Paul, 2026-12-21).
    #
    # Raises `Refused` for a list with fewer items than the names before
    # the rest (item 7) or a row with fewer columns than the names, so a
    # preview says so first. The linter cannot know either: a list's
    # length and a table's columns are known only once they are read.
    def split(step : Step, value : Value) : Array(Part)
      taken(step, value).reject(&.name.==(NOTHING))
    end

    private def taken(step : Step, value : Value) : Array(Part)
      names = step.split
      if step.signature.origin.built_in? && TaskSets::DESTRUCTURES.includes?(step.signature.name)
        return value.is_a?(Task) ? parts(names, value) : cells(step, names, value)
      end
      need = names.size - 1
      parts = [] of Part
      case value
      when Tasks
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |task, k| parts << Part.new(names[k], task, Kind::Task) }
        parts << Part.new(names[-1], value.rest(need), Kind::Tasks)
      when Rows
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |row, k| parts << Part.new(names[k], row, Kind::Row) }
        parts << Part.new(names[-1], value.rest(need), Kind::Rows)
      when Attachments
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |file, k| parts << Part.new(names[k], file, Kind::Attachment) }
        parts << Part.new(names[-1], value.rest(need), Kind::Attachments)
      when Notes
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |note, k| parts << Part.new(names[k], note.id, Kind::Note) }
        parts << Part.new(names[-1], value.rest(need), Kind::Notes)
      when Headings
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |item, k| parts << Part.new(names[k], item, Kind::Heading) }
        parts << Part.new(names[-1], value.rest(need), Kind::Headings)
      when Lines
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |item, k| parts << Part.new(names[k], item, Kind::Line) }
        parts << Part.new(names[-1], value.rest(need), Kind::Lines)
      when Codes
        short!(step, value.noun, need) if value.count < need
        value.head(need).each_with_index { |item, k| parts << Part.new(names[k], item, Kind::Code) }
        parts << Part.new(names[-1], value.rest(need), Kind::Codes)
      else
        raise PathMissing.new("#{source(step)} is not a list, so it cannot be split")
      end
      parts
    end

    # A task's parts, each by its name (REVIEW 2772 Q1): a date part as a
    # date, the rest as text, and a part the task has not got empty (Q2).
    private def parts(names : Array(String), task : Task) : Array(Part)
      names.map { |name| Part.new(name, TaskSets.part(task, name), TaskSets.part_kind(name) || Kind::Text) }
    end

    private def cells(step : Step, names : Array(String), value : Value) : Array(Part)
      row = value.as?(Row) || raise PathMissing.new("a row is needed here")
      cells = row.cells.values
      if names.size > cells.size
        columns = cells.size == 1 ? "1 column" : "#{cells.size} columns"
        raise Refused.new("#{source(step)} has #{columns}; this names #{names.size}")
      end
      names.map_with_index { |name, k| Part.new(name, cells[k], Kind::Text) }
    end

    # "items has 2 tasks; this needs at least 3" (Paul, REVIEW 2468 item 7).
    private def short!(step : Step, noun : String, need : Int32) : NoReturn
      raise Refused.new("#{source(step)} has #{noun}; this needs at least #{need}")
    end

    # What a message calls the value a step splits: the name it was given,
    # or the step's own words when it read the list itself.
    private def source(step : Step) : String
      step.slots.each { |_, token| return token.text if bare?(token) }
      step.signature.label
    end
  end
end
