module BurlRecipe
  # What kind of value a slot takes. The kinds are Paul's (2026-10-15):
  # note, attachment, date and text. ADR-0064's ruling 6 adds item and set
  # kinds: a row and rows (plan 430, RL4), and a task, tasks, notes and
  # attachments (RL5). A heading, a line and a code block of a note, and
  # lists of them, are epic RECIPES 2's.
  enum Kind
    Note
    Attachment
    Date
    Text
    Row
    Rows
    Task
    Tasks
    Notes
    Attachments
    Heading
    Headings
    Line
    Lines
    Code
    Codes

    # How a value of this kind travels as JSON. A note goes by its id. An
    # attachment has no id of its own: it is named by its filename, on the
    # note a sibling note slot names, so it goes as a string, as dates and
    # text do. A row, a task or a thing in a note is an object of fields, and
    # a set a list.
    def json_type : String
      return "integer" if note?
      return "object" if row? || task? || heading? || line? || code?
      set? ? "array" : "string"
    end

    # Whether a value of this kind is a set, which a step runs its verb
    # over once per item (ADR-0064, ruling 8).
    def set? : Bool
      rows? || tasks? || notes? || attachments? || headings? || lines? || codes?
    end

    # The set of this item kind, or the item of this set kind: row and
    # rows, task and tasks, note and notes, attachment and attachments.
    # Nil for a kind with no pair.
    def pair : Kind?
      case self
      in .row?          then Rows
      in .rows?         then Row
      in .task?         then Tasks
      in .tasks?        then Task
      in .note?         then Notes
      in .notes?        then Note
      in .attachment?   then Attachments
      in .attachments?  then Attachment
      in .heading?      then Headings
      in .headings?     then Heading
      in .line?         then Lines
      in .lines?        then Line
      in .code?         then Codes
      in .codes?        then Code
      in .date?, .text? then nil
      end
    end
  end

  # One typed slot of a pattern: `{title: text}`. An `empty` slot is a
  # list kind written `no <kind>`, `{items: no tasks}`: the slot of a
  # verb's clause for an empty list (RL8, REVIEW 2468 item 2). Its kind
  # is the list's.
  #
  # The rest is set as a step is read, never by a pattern. `part` is which
  # part of a place the value is, and `each` that several values fill the
  # slot, one token each (`ShapeRead`). `literal` is a text written as typed.
  # `words` is a name standing where a pattern goes, whose value is words to
  # look for and no pattern (`Filled`).
  record Slot, name : String, kind : Kind, empty : Bool = false, part : Part? = nil,
    each : Bool = false, literal : Bool = false, words : Bool = false do
    # Whether a name that holds a value of kind `other` fills this slot. A
    # place takes a name that holds any one thing in a note, or a list of
    # such things, which the run stops at unless it holds one.
    def takes?(other : Kind?) : Bool
      return false unless other
      return Places.held?(other) if part.try(&.role.held?)
      other == kind || (other.note? && note?)
    end

    # Whether one note fills this slot: a note's, or the source of a place
    # that may also be a list of them.
    def note? : Bool
      kind.note? || (kind.notes? && !part.nil?)
    end
  end

  # A pattern that does not read: a `{` with no `}`, a slot with no
  # `name: kind`, or a kind that is not one of `Kind`'s.
  class BadPattern < Exception
  end

  # A verb's pattern: literal words and typed slots, as in
  # `Rename {id: note} to {title: text}` (ADR-0064, section 5).
  module Pattern
    SLOT = /\{([^{}]*)\}/

    # The typed slots of `pattern`, in order. Raises `BadPattern` on a
    # pattern that does not read.
    def self.slots(pattern : String) : Array(Slot)
      if pattern.gsub(SLOT, "").matches?(/[{}]/)
        raise BadPattern.new("#{pattern.inspect}: an unmatched brace")
      end
      pattern.scan(SLOT).map { |match| slot(pattern, match) }
    end

    # The pattern's words and slots, in order, the way a step is matched
    # against it.
    def self.elements(pattern : String) : Array(String | Slot)
      slots = slots(pattern)
      out = [] of String | Slot
      pattern.split(SLOT).each_with_index do |piece, i|
        if i.odd?
          out << slots[i // 2]
        else
          piece.split.each { |word| out << word }
        end
      end
      out
    end

    private def self.slot(pattern : String, match : Regex::MatchData) : Slot
      name, colon, kind = match[1].partition(':')
      raise BadPattern.new("#{pattern.inspect}: #{match[0]} is not {name: kind}") if colon.empty?
      name = name.strip
      raise BadPattern.new("#{pattern.inspect}: #{match[0]} has no name") if name.empty?
      # A leading `_` is burl's: the runner passes context such as
      # `_run_today` beside a verb's own arguments, so no slot may be named
      # that way and collide with it (plan 430, slice 6).
      if name.starts_with?('_')
        raise BadPattern.new("#{pattern.inspect}: #{match[0]} starts with _, and names starting with _ are burl's")
      end
      kind = kind.strip
      empty = kind.starts_with?("no ")
      kind = kind.lchop("no ").strip if empty
      parsed = Kind.parse?(kind) || raise BadPattern.new("#{pattern.inspect}: #{kind.inspect} is not a kind")
      if empty && !parsed.set?
        raise BadPattern.new("#{pattern.inspect}: #{match[0]} says no #{kind}, and only a list can be empty")
      end
      Slot.new(name, parsed, empty)
    end
  end
end
