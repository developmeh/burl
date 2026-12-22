require "burl-md"

module Burl
  # The table a recipe step names (plan 430, RL9a; slice 2478): the first
  # table under the heading the name finds in a note. The heading carries
  # no mark (Paul, 2026-12-21, REVIEW 2867 Q6). A step writes its text,
  # `table named "Filed calls"`, and saving the recipe pins it to the
  # heading's line id, `"Filed calls::<id>"`, as a link is pinned to its
  # note's (`Recipe::TableRefs`). A pinned name is found by its id first,
  # then by its name; a name is matched ignoring case (Paul, 2026-12-21, REVIEW 2792 Q4).
  module TableNames
    SEPARATOR = "::"

    # What a name finds in a note: the table's index among the note's
    # tables (`BurlMd.tables`), or why there is none.
    enum Status
      Found
      # No heading has the name, and a pinned id finds none.
      Gone
      # Two or more headings with the name each have a table.
      Two
      # The heading has no table under it.
      Empty
    end

    record Finding, status : Status, name : String, index : Int32 = -1, heading : BurlMd::NamedTable? = nil

    # `ref` split into its name and its pinned id, if any. A quote may hold
    # several ids, `"Filed calls::<table>::<heading>"`: the heading's is the
    # last, and an id before it is one this burl does not know (note 2861,
    # *Where it is kept*).
    def self.split(ref : String) : {String, String?}
      m = PINNED.match(ref) || return {ref, nil}
      {ref[0, m.begin], m[1]}
    end

    PINNED = /(?:::[0-9a-f]{32})*::([0-9a-f]{32})\z/i

    # Whether a quote can hold `name` and be read back as it: a quote has
    # no escapes, and braces and links in it are filled in.
    def self.quotable?(name : String) : Bool
      !name.matches?(/["{}]|\[\[/)
    end

    # The headings of `named` called `name` that have a table, each table
    # once. Of a heading and one under it with the same words and the same
    # table, the lower, which is nearer the table.
    def self.called(named : Array(BurlMd::NamedTable), name : String) : Array(BurlMd::NamedTable)
      named.select { |t| t.table && t.name.compare(name, case_insensitive: true) == 0 }.reverse!.uniq!(&.table.try(&.line)).reverse!
    end

    # What `ref` finds in the note whose lines are `lines` (each its line
    # id and text).
    def self.find(lines : Array({String?, String}), ref : String) : Finding
      body = lines.map(&.[1]).join('\n')
      named = BurlMd.named_tables(body)
      name, id = split(ref)
      heading = id.try { |pin| named.find { |t| lines[t.line]?.try(&.[0]) == pin } }
      unless heading
        same = called(named, name)
        return Finding.new(Status::Two, name) if same.size > 1
        heading = same.first? || named.find { |t| t.name.compare(name, case_insensitive: true) == 0 } || return Finding.new(Status::Gone, name)
      end
      table = heading.table || return Finding.new(Status::Empty, name, heading: heading)
      index = BurlMd.tables(body).index { |t| t.line == table.line } || return Finding.new(Status::Gone, name)
      Finding.new(Status::Found, name, index, heading)
    end

    # A note's lines as `find` takes them: in a list call, as its steps left
    # them.
    def self.lines_of(notes : Notes, id : Int64) : Array({String?, String})
      Verbs::LineRuns.of(notes, id)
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
