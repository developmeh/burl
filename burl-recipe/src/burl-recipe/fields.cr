module BurlRecipe
  # A field of what a name holds: `task.due`, or a row's column in
  # brackets, `call[Due date]` (SPEC 1, *The fields of each type*). It is
  # one word to the lexer, which cannot know the names a recipe binds, so
  # whoever reads one asks whether the part before the dot is bound:
  # `todo.txt` has the same shape and is a word.
  module Fields
    record Ref, name : String, field : String

    SHAPE = /\A([A-Za-z_][A-Za-z0-9_]*)(?:\.([A-Za-z_][A-Za-z0-9_]*)|\[(.+)\])\z/

    # Each type's fields and their kinds, in the order a mark lists them:
    # the one list the linter, the run and the value card read. A row is
    # not here, since its fields are its columns, and neither is a list,
    # which has none.
    OF = {
      Kind::Note => {
        "title" => Kind::Text, "link" => Kind::Text, "path" => Kind::Text, "format" => Kind::Text,
        "status" => Kind::Text, "created" => Kind::Date, "updated" => Kind::Date,
        "parent" => Kind::Note, "icon" => Kind::Text, "extension" => Kind::Text,
      },
      Kind::Task => {
        "text" => Kind::Text, "words" => Kind::Text, "project" => Kind::Text, "projects" => Kind::Text,
        "context" => Kind::Text, "contexts" => Kind::Text, "due" => Kind::Date, "priority" => Kind::Text,
        "status" => Kind::Text, "created" => Kind::Date, "completed" => Kind::Date, "note" => Kind::Note,
      },
      Kind::Attachment => {"name" => Kind::Text, "note" => Kind::Note, "type" => Kind::Text, "added" => Kind::Date},
      Kind::Heading    => {"words" => Kind::Text, "text" => Kind::Text, "level" => Kind::Text, "note" => Kind::Note},
      Kind::Code       => {"language" => Kind::Text, "text" => Kind::Text, "note" => Kind::Note},
      Kind::Line       => {"text" => Kind::Text, "note" => Kind::Note},
    }

    # `text` split at its dot or bracket, or nil when it has neither.
    def self.ref(text : String) : Ref?
      m = text.match(SHAPE) || return nil
      Ref.new(m[1], (m[2]? || m[3]).strip)
    end

    # The kind of a value of kind `kind`'s field `name`, or nil when it has
    # no such field. Any name may be a row's column: which ones it has is
    # known once it is read.
    def self.kind(kind : Kind, name : String) : Kind?
      return Kind::Text if kind.row?
      OF[kind]?.try(&.[name]?)
    end

    # What `value`'s field `name` reads, or nil when it has none of that
    # name. A step and the value card both read a field here. `host` is the
    # notebook, for what a value does not carry itself: every field of a
    # note, a heading's `text`, and an attachment's `type` and `added`.
    # Without one those are nil.
    def self.read(value : Run::Value, name : String, host : Run::Host? = nil) : Run::Value?
      case value
      when Task
        return value.note if name == "note"
        TaskSets.part(value, name) if TaskSets::PARTS.includes?(name)
      when Row
        value.cells[name]? if value.named
      when HeadingItem, LineItem, CodeItem, Run::Attached
        held(value, name) || host.try(&.field(value, name))
      when Int64
        host.try(&.field(value, name))
      end
    end

    # A field the value carries itself, or nil when the notebook has it.
    private def self.held(value : HeadingItem | LineItem | CodeItem | Run::Attached, name : String) : Run::Value?
      return value.note if name == "note"
      case value
      in HeadingItem
        {"words" => value.words, "level" => value.level.to_s}[name]?
      in LineItem
        value.text if name == "text"
      in CodeItem
        {"text" => value.text, "language" => value.language}[name]?
      in Run::Attached
        value.filename if name == "name"
      end
    end

    # Why `ref`, whose name holds a value of kind `kind`, is no field; nil
    # when it is one.
    def self.problem(ref : Ref, kind : Kind) : String?
      return nil if kind(kind, ref.field)
      if fields = OF[kind]?
        return "#{ref.field} is no field of #{Linter.a(kind)}; its fields are #{fields.keys.join(", ")}."
      end
      if kind.set?
        return "#{ref.name} is #{Linter.a(kind)}, and a list has no fields. " \
               "Take one item first, as Decompose #{ref.name} as first and rest."
      end
      "#{ref.name} is #{Linter.a(kind)}, which has no fields."
    end
  end
end
