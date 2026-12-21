require "burl-md"

module Burl
  # The table a recipe step names (plan 430, RL9a; slice 2478): the first
  # table under the `{table}` heading the name finds in a note. A step
  # writes the heading's text, `with table "Filed calls"`, and saving the
  # recipe pins it to the heading's line id, `"Filed calls::<id>"`, as a
  # link is pinned to its note's (`Recipe::TableRefs`). A pinned name is
  # found by its id first, then by its name; a name is matched ignoring
  # case (Paul, 2026-12-21, REVIEW 2792 Q4).
  module TableNames
    SEPARATOR = "::"

    # What a name finds in a note: the table's index among the note's
    # tables (`BurlMd.tables`), or why there is none.
    enum Status
      Found
      # No heading carries the name, and a pinned id finds none.
      Gone
      # Two or more headings carry the name.
      Two
      # The heading has no table under it.
      Empty
    end

    record Finding, status : Status, name : String, index : Int32 = -1, heading : BurlMd::NamedTable? = nil

    # `ref` split into its name and its pinned id, if any.
    def self.split(ref : String) : {String, String?}
      at = ref.rindex(SEPARATOR) || return {ref, nil}
      id = ref[(at + SEPARATOR.size)..]
      return {ref, nil} unless id.size == 32 && id.each_char.all?(&.hex?)
      {ref[0, at], id}
    end

    # What `ref` finds in the note whose lines are `lines` (each its line
    # id and text).
    def self.find(lines : Array({String?, String}), ref : String) : Finding
      body = lines.map(&.[1]).join('\n')
      named = BurlMd.named_tables(body)
      name, id = split(ref)
      heading = id.try { |pin| named.find { |t| lines[t.line]?.try(&.[0]) == pin } }
      unless heading
        same = named.select { |t| t.name.compare(name, case_insensitive: true) == 0 }
        return Finding.new(Status::Two, name) if same.size > 1
        heading = same.first? || return Finding.new(Status::Gone, name)
      end
      table = heading.table || return Finding.new(Status::Empty, name, heading: heading)
      index = BurlMd.tables(body).index { |t| t.line == table.line } || return Finding.new(Status::Gone, name)
      Finding.new(Status::Found, name, index, heading)
    end

    # A note's lines as `find` takes them.
    def self.lines_of(notes : Notes, id : Int64) : Array({String?, String})
      notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
    end

    # The reason a step cannot use what `finding` found, in the words the
    # run and the lint give: AC 5's sentence once the recipe's title is
    # known, the short line where no step is shown (REVIEW 2792 Q1), and
    # Q2's sentence for a heading with no table.
    def self.reason(finding : Finding, note : String, recipe : String? = nil, verb : String = "reads") : String?
      case finding.status
      in .found? then nil
      in .two?   then %(Two tables in #{note} are named "#{finding.name}". Rename one.)
      in .empty? then "#{finding.heading.try(&.name) || finding.name} has no table under it."
      in .gone?
        recipe ? "#{recipe} #{verb} the table #{finding.name} in #{note}, which is gone." : "The table pinned here is gone."
      end
    end
  end
end
