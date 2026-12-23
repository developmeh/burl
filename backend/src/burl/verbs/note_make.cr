module Burl
  module Verbs
    # The words the New note menu names a note's format by, and the format
    # each stands for (plan 430, RL8 unit 6; Paul, REVIEW 2764 Q1: "the
    # format before the word note (markdown, todo.txt, plain, rich text,
    # code)").
    FORMAT_WORDS = {"markdown" => "markdown", "todo.txt" => "todotxt", "plain" => "plain",
                    "rich text" => "richtext", "code" => "code"}

    # A format as a person reads it: "todo.txt" for todotxt, "rich text"
    # for richtext, and any other format as it is stored.
    def self.format_word(format : String) : String
      FORMAT_WORDS.key_for?(format) || format
    end

    # `note.make_<format>`: an empty note of one format, made under a note
    # (plan 2763 item 2; Paul, 2026-12-20: "I need to extend make note
    # from template to make empty note with type"). One verb per format,
    # each with its own words, `Make todo.txt note {title: text} under
    # {parent: note}`, because a step's words are fixed: the format is
    # part of what the step says, not a value it is given.
    #
    # In a run, a note of that title already under the parent is the one
    # the step made earlier that day, as Make note from a template keeps
    # it: the step is already done. One in another format fails the step
    # (REVIEW 2764 Q3). It is no MCP tool: `burl_note_create` already makes
    # a note of any format.
    class NoteMake
      include VerbForward

      # The step list offers the five as one row (`Complete.steps`), shown
      # as Make todo.txt note, the one Paul asked for, with a Doc line that
      # names all five. Each keeps its own pattern and doc, which the verb
      # search and a step's own lookup read.
      FAMILY         = "note.make"
      SHOWN          = "note.make_todotxt"
      FAMILY_SUMMARY = "Makes a new, empty note under a note, of the format its words name: " +
                       FORMAT_WORDS.keys.map { |word| "Make #{word} note" }.join(", ") + "."

      def self.family?(name : String) : Bool
        name.starts_with?("#{FAMILY}_")
      end

      @word : String
      @format : String
      getter verb_spec : Spec

      def initialize(@word : String)
        @format = FORMAT_WORDS[@word]
        @verb_spec = Spec.new(
          name: "note.make_#{@format}",
          pattern: "Make #{@word} note {title: text} under {parent: note}",
          tool: "burl_note_make_#{@format}",
          title: "Make an empty #{@word} note",
          description: "Make a new, empty #{@word} note titled title as the last child of parent. " \
                       "{today} and {yesterday} in the title are filled in.",
          params: [
            Param.new("title", Kind::Text, "The new note's title; it may hold {today} or {yesterday}"),
            Param.new("parent", Kind::Note, "The note to make it under"),
          ],
          writes: true,
          sent: true,
          result: Kind::Note,
          guards: "parent",
          mcp: false,
          doc: Doc.new(
            summary: "Makes a new, empty #{@word} note under a note.",
            writes: "One new note under parent, with no text.",
            preview: "The note it would make, by its path under parent."),
        )
      end

      def run(notes : Notes, args : Args) : Done
        parent, title = plan(notes, args)
        if made = made_today(notes, args, parent, title)
          return Verbs.done(notes, made, [] of Int64, {"parent" => parent, "made" => nil})
        end
        done = nil.as(Done?)
        begin
          # One window, so the hashes `Verbs.done` reads are the ones this
          # make left. The links its title bound in other notes are not the
          # note it made: an edit there does not stop its undo.
          notes.atomically do
            note, bound = notes.recording_bindings { notes.create(parent, title, body: "", format: @format) }
            done = Verbs.done(notes, note.id, [note.id],
              {"parent" => parent, "made" => note.id, "bindings" => Verbs.bindings_data(bound)}, touched: bound.map(&.note_id))
          end
        rescue ex : NewerFileRefused | UnknownSchemaRefused
          raise ex if ex.is_a?(KeptInLog)
          # A newer burl owns the file: the window above is not opened, so
          # the make is asked alone, and `Notes#create` keeps it in the
          # write log, as note.retitle's rename is.
          notes.create(parent, title, body: "", format: @format)
          raise ex
        end
        done.not_nil!
      end

      # The note deleted, which is what it added, then the links it bound
      # waiting for its title again: in that order, as note.retitle's are.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        made = undo["data"]["made"].as_i64? || return
        notes.atomically do
          notes.delete(made) if notes.find(made)
          notes.unbind!(Verbs.bindings_of(undo["data"]["bindings"]?))
        end
      end

      def preview(notes : Notes, args : Args) : Preview
        parent, title = plan(notes, args)
        if made = made_today(notes, args, parent, title)
          return Preview.new([] of Change, [] of String, existing: made)
        end
        Preview.new([Change.new(parent, "created", title, "")], ["the new note's id"])
      end

      # The parent and the title, its date words filled in.
      private def plan(notes : Notes, args : Args) : {Int64, String}
        parent = args.note(notes, "parent")
        under = notes.find(parent).not_nil!
        if under.read_only?
          raise Refused.new("note #{parent} (#{under.title.inspect}) is #{under.read_only_word}, so it is read-only; nothing was made")
        end
        title = WikiLinks.as_read(Placeholders.fill(args.text("title"), Placeholders.values("", NoteFromTemplate.run_day(args)), false))
        raise Refused.new("a new note needs a title; nothing was made") if title.strip.empty?
        {parent, title}
      end

      # In a run, the note under parent already titled `title` in this
      # format, or nil; one in another format fails the step.
      private def made_today(notes : Notes, args : Args, parent : Int64, title : String) : Int64?
        return nil unless args.raw["_run_today"]?
        found = notes.children(parent).find { |n| n.title == title } || return nil
        return found.id if found.format == @format
        under = notes.find(parent).try(&.title) || "note #{parent}"
        raise Refused.new("#{title} is already under #{under} as a #{Verbs.format_word(found.format)} note, " \
                          "not #{@word}; nothing was made")
      end
    end
  end
end
