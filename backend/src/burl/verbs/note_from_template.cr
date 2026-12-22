require "burl-md"
require "../placeholders"

module Burl
  module Verbs
    # note.from_template: a new note made as a copy of another and every
    # note under it, with `{today}`, `{yesterday}` and `{title}` filled in
    # (plan 430, slice 1c; Paul, 2026-11-18, S1-3: *"Any note, with
    # placeholders"*: any note can be a template, and its body, format and
    # child notes are copied).
    #
    # The template's subtree is read whole before anything is written, so
    # a template copied under itself is copied as it stood, once. A
    # note's guidance and annotations are not copied: guidance is accepted
    # per machine, and an annotation remarks on the original's lines.
    # `{title}` is the new note's title, in its children too.
    class NoteFromTemplate
      include VerbForward

      # A placeholder inside code is copied as written (Paul, 2026-11-18,
      # T-1: *"Copied as written, so a template can show `{today}` as an
      # example"*). Markdown only: other formats have no code spans.
      LITERAL_CODE = true

      # The day `{today}` names. A proc, so a spec can pin it.
      class_property clock : Proc(Time) = -> { Time.local }

      SPEC = Spec.new(
        name: "note.from_template",
        pattern: "Make note {title: text} under {parent: note} from template {template: note}",
        tool: "burl_note_from_template",
        title: "Make a note from a template",
        description: "Make a new note titled title as the last child of parent, as a copy of " \
                     "template and every note under it: titles, bodies, formats and icons. " \
                     "{today} and {yesterday} (dates written 2026-11-18) and {title} (the new " \
                     "note's title) are filled in, in titles and bodies alike; any other {word} " \
                     "is left as written. Any note can be a template. A template copied under " \
                     "itself is copied as it stood, once. Guidance, annotations and smart views " \
                     "under it are not copied.",
        params: [
          Param.new("title", Kind::Text, "The new note's title; it may hold {today} or {yesterday}"),
          Param.new("parent", Kind::Note, "The note to make it under"),
          Param.new("template", Kind::Note, "The note to copy, with every note under it"),
        ],
        writes: true,
        result: Kind::Note,
        guards: "parent",
        doc: Doc.new(
          summary: "Makes a new note from any note used as a template, copying it and every " \
                   "note under it, with {today}, {yesterday} and {title} filled in.",
          writes: "One new note under parent and one under it for each note under the " \
                  "template, in the same order and shape; nothing in the template changes.",
          preview: "Each note it would make, by its path under parent, with its body as it " \
                   "would be written."),
      )

      def verb_spec : Spec
        SPEC
      end

      # One note of the copy, as it will be written: its path of titles from
      # the new top note, its depth, and its filled-in fields.
      record Planned, source : Int64, path : Array(String), depth : Int32, title : String, body : String,
        format : String, extension : String?, icon : String?

      def run(notes : Notes, args : Args) : Done
        parent, title, planned = plan(notes, args)
        if made = made_today(notes, args, parent, title, planned.first.format)
          return Verbs.done(notes, made, [] of Int64, {"parent" => parent, "made" => nil})
        end
        done = nil.as(Done?)
        notes.atomically do
          made = [] of Int64
          stack = [parent]
          _, bound = notes.recording_bindings do
            planned.each do |p|
              stack = stack[0, p.depth + 1]
              note = notes.create(stack.last, p.title, body: p.body, icon: p.icon,
                format: p.format, extension: p.extension)
              made << note.id
              stack << note.id
            end
          end
          # In other notes: the copy's own links go with it.
          bound = bound.reject { |b| made.includes?(b.note_id) }
          pairs = planned.map(&.source).zip(made)
          relink(notes, pairs)
          pairs.each do |(source, copy)|
            # A large file listed once per role is copied once, every role
            # with it (burl-support's T1).
            notes.attachments.list(source).uniq { |a| a.kind.chunked? ? "f#{a.file_id}" : "#{a.kind}:#{a.filename}" }
              .each { |a| notes.attachments.attach_copy(a, copy) }
          end
          # The notes it made, not the parent: a later child under the same
          # parent does not stop this copy's undo (burl-support's T5).
          done = Verbs.done(notes, made.first, made, {"parent" => parent, "made" => made.first, "bindings" => Verbs.bindings_data(bound)},
            touched: bound.map(&.note_id))
        end
        done.not_nil!
      rescue ex : Attachments::Refused
        raise Refused.new(ex.message || "cannot copy an attachment; nothing was made")
      end

      # The copy's links pointed at the copy (Paul, T-2: *"At the copy's own
      # children, so a copied set links within itself"*). A bound link or
      # embed whose id names a note or line of the template is given the
      # copy's id. burl binds a link the moment its title names a note, so
      # an unbound link (one naming no note when written) stays as written
      # and resolves by title as before. Lines pair by position:
      # filling a placeholder never adds a line. Each body changes in
      # place, under its own line ids.
      private def relink(notes : Notes, pairs : Array({Int64, Int64})) : Nil
        note_map = {} of String => String
        line_map = {} of String => String
        pairs.each do |(source, copy)|
          from, to = notes.find(source).not_nil!, notes.find(copy).not_nil!
          note_map[from.stable_id] = to.stable_id
          a, b = notes.blocks.of(source), notes.blocks.of(copy)
          a.zip(b) { |x, y| line_map[x.stable_id] = y.stable_id } if a.size == b.size
        end
        pairs.each do |(_, copy)|
          body = notes.find(copy).not_nil!.body
          chars = body.chars
          WikiLinks.extract(body).each do |ref|
            id = ref.id || next
            mapped = (ref.transclude ? line_map[id]? : note_map[id]?) || next
            # `id_at` is where the `::` before the id starts.
            at = ref.id_at + WikiLinks::ID_SEPARATOR.size
            mapped.each_char_with_index { |c, k| chars[at + k] = c }
          end
          relinked = chars.join
          next if relinked == body
          rows = notes.blocks.of(copy).map { |b| b.stable_id.as(String?) }
          notes.set_body_lines(copy, rows.zip(relinked.split('\n')))
        end
      end

      # The copy deleted, subtree and all, which is what it added.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        # nil when the run found the note already made and wrote nothing.
        made = undo["data"]["made"].as_i64? || return
        notes.atomically do
          notes.delete(made) if notes.find(made)
          notes.unbind!(Verbs.bindings_of(undo["data"]["bindings"]?))
        end
      end

      def preview(notes : Notes, args : Args) : Preview
        parent, title, planned = plan(notes, args)
        if made = made_today(notes, args, parent, title, planned.first.format)
          return Preview.new([] of Change, [] of String, existing: made)
        end
        changes = [] of Change
        planned.each do |p|
          changes << Change.new(parent, "created", p.path.join(" > "), p.body, source: p.source)
          notes.attachments.list(p.source).each do |a|
            changes << Change.new(parent, "created attachment", p.path.join(" > "), a.filename, source: p.source)
          end
        end
        Preview.new(changes, ["each new note's id, and the copy's own ids written into links that pointed " \
                              "within the template"])
      end

      # In a recipe run, the note under parent already titled `title`, or
      # nil (plan 430, backlog (t); slice 3's AC: "Running it twice on one
      # day leaves one note"). A run carries `_run_today`, so a journal
      # recipe run again that day finds the note it made and makes no
      # second one. A call from outside a run makes a note each time, as
      # it always has: someone asking for a copy by hand gets one. A note
      # of that title in another format than the template's fails the step
      # (Paul, REVIEW 2764 Q3), in its words.
      private def made_today(notes : Notes, args : Args, parent : Int64, title : String, format : String) : Int64?
        return nil unless args.raw["_run_today"]?
        found = notes.children(parent).find { |n| n.title == title } || return nil
        return found.id if found.format == format
        under = notes.find(parent).try(&.title) || "note #{parent}"
        raise Refused.new("#{title} is already under #{under} as a #{Verbs.format_word(found.format)} note; " \
                          "the template is #{Verbs.format_word(format)}; nothing was made")
      end

      # The parent, the new title and every note to write, read whole from
      # the template before anything is written.
      private def plan(notes : Notes, args : Args) : {Int64, String, Array(Planned)}
        parent = args.note(notes, "parent")
        template = notes.find(args.note(notes, "template")).not_nil!
        under = notes.find(parent).not_nil!
        if under.read_only?
          raise Refused.new("note #{parent} (#{under.title.inspect}) is #{under.read_only_word}, so it is read-only; nothing was made")
        end
        day = NoteFromTemplate.run_day(args)
        fields = row_fields(args)
        check_title_fields!(args.text("title"), fields)
        # A row's fields fill `{field}` in the title too, as in the
        # template: `Make note "{name}" ... with {row: row}` (plan 430, RL4;
        # RL8 unit 4b1). The run's day words win over a field so named.
        title = WikiLinks.as_read(Placeholders.fill(args.text("title"), fields.merge(Placeholders.values("", day)), false))
        raise Refused.new("a new note needs a title; nothing was made") if title.strip.empty?
        values = fields.merge(Placeholders.values(title, day))
        planned = [] of Planned
        walk(notes, template, 0, [title], values, planned, title)
        check_questions!(planned) if args.raw["_run_today"]?
        {parent, title, planned}
      end

      # Raises for a copy a recipe would make with a question answered. A tick
      # is read as the word of the person who was asked (note 2898).
      private def check_questions!(planned : Array(Planned)) : Nil
        planned.each do |note|
          next unless note.format == "markdown" && (note.body.includes?("{single") || note.body.includes?("{multi"))
          answered = BurlMd.questions(note.body).find { |question| question.items.any?(&.checked?) } || next
          raise Refused.new("#{note.title} would have the question \"#{answered.title}\" answered, and a recipe does not answer a question")
        end
      end

      private def walk(notes : Notes, note : Note, depth : Int32, path : Array(String),
                       values : Hash(String, String), planned : Array(Planned), top : String? = nil) : Nil
        title = top || WikiLinks.as_read(Placeholders.fill(note.title, values, false))
        literal = LITERAL_CODE && note.format == "markdown"
        planned << Planned.new(note.id, path, depth, title, Placeholders.fill(note.body, values, literal),
          note.format, note.extension, note.icon)
        children_of(notes, note.id).each do |child|
          shown = WikiLinks.as_read(Placeholders.fill(child.title, values, false))
          walk(notes, child, depth + 1, path + [shown], values, planned)
        end
      end

      # The day `{today}` names: the run's own date when a recipe run
      # passes it, else the clock (plan 430, slice 6's dependency; agreed by
      # burl-tables and burl-recipekind, approved by burl-coordinator). A
      # run fixes its date once, so every step of one run fills one day,
      # even across midnight, and a backfilled occurrence fills its
      # scheduled day. `_run_today` is a hidden context argument: no slot
      # can be named with a leading `_` (`Verbs.slots`), so it cannot
      # collide with a value an author wrote. A malformed one is refused,
      # never replaced by today.
      def self.run_day(args : Args) : Time
        raw = args.raw["_run_today"]?
        return NoteFromTemplate.clock.call unless raw
        given = raw.as_s? || raw.to_json
        day = begin
          Time.parse(given, "%Y-%m-%d", Time::Location.local) if given.matches?(/\A\d{4}-\d{2}-\d{2}\z/)
        rescue Time::Format::Error | ArgumentError
          # A date that does not exist (2026-02-30) raises the second.
          nil
        end
        unless day
          raise Refused.new("_run_today must be a date written YYYY-MM-DD, not #{given.inspect}; nothing was made")
        end
        day
      end

      # The fields a row gives the copy, which fill `{field}` in its title
      # and in the template: none here; `NoteFromTemplateOne` reads its
      # `row` slot. `{today}`, `{yesterday}` and `{title}` stay the run's
      # and the note's, whatever a row names.
      protected def row_fields(args : Args) : Hash(String, String)
        {} of String => String
      end

      # A title's `{field}` that the row has not got: nothing here, where
      # no row is given; `NoteFromTemplateOne` checks its row.
      protected def check_title_fields!(title : String, fields : Hash(String, String)) : Nil
      end

      # Every child a person can select. A smart view under the template is
      # not copied: it is written through its own path, not `Notes#create`.
      private def children_of(notes : Notes, id : Int64) : Array(Note)
        notes.children(id)
      end
    end

    # burl's step for one row: one note from the template, with that row's
    # fields filling `{field}` in its title and in the template (plan 430,
    # RL8 unit 4b1; REVIEW 2468 item 5, *"As written above"*). A recipe's
    # `Make note ... with` a table, or with rows a name holds, runs burl's
    # own clause for a list (`BurlRecipe::Stdlib`), which calls this once
    # per row. A recipe's only, like the one-task steps: no MCP tool.
    class NoteFromTemplateOne < NoteFromTemplate
      SPEC = Spec.new(
        name: "note.from_template_one",
        pattern: "Make note {title: text} under {parent: note} from template {template: note} with {row: row}",
        tool: "burl_note_from_template_one",
        title: "Make a note from a template for one row",
        description: "Make a new note under parent as a copy of template, as note.from_template " \
                     "does, with the row's fields filling {field} in its title and in the template.",
        params: [
          Param.new("title", Kind::Text, "The new note's title; it may name a field as {field}"),
          Param.new("parent", Kind::Note, "The note to make it under"),
          Param.new("template", Kind::Note, "The note to copy, with every note under it"),
          Param.new("row", Kind::Row, "The row whose fields fill {field}"),
        ],
        writes: true,
        result: nil,
        guards: "parent",
        mcp: false,
        doc: Doc.new(
          summary: "Makes one note from a template for one row, the row's fields filling " \
                   "{field} in its title and in the template.",
          writes: "One new note under parent, and one under it for each note under the template.",
          preview: "Each note it would make, by its path under parent, with its body as it " \
                   "would be written."),
      )

      def verb_spec : Spec
        SPEC
      end

      # The row's cells, each a field. A cell that is not text is refused.
      protected def row_fields(args : Args) : Hash(String, String)
        raw = args.raw["row"]? || raise Refused.new("Make note takes its row from a recipe step; nothing was made")
        fields = raw.as_h? || raise Refused.new("a row must be an object of fields; nothing was made")
        fields.to_h do |field, cell|
          {field, cell.as_s? || raise Refused.new("the row's #{field} must be text; nothing was made")}
        end
      end

      # A title naming a column the row has not got fails, naming it, rather
      # than making a note titled `{nom}`. Lint checks this when the step
      # writes its table; a row a name holds is checked here, once it is read
      # (RL8 unit 5).
      protected def check_title_fields!(title : String, fields : Hash(String, String)) : Nil
        title.scan(/\{([^{}]*)\}/) do |m|
          name = m[1]
          next if fields.has_key?(name) || Placeholders::NAMES.includes?(name)
          raise Refused.new("the row has no column #{name}; its columns are #{fields.keys.join(", ")}; nothing was made")
        end
      end
    end
  end
end
