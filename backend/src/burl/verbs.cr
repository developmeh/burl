require "json"
require "burl-recipe"
require "./notes"
require "./archive"
require "./deleted"

module Burl
  # burl's primitives, one declaration each (plan 430, slice 0).
  #
  # A verb is a small class that includes `VerbForward`: `#verb_spec` says
  # what it is called, what it takes and what it writes, `#call` does it,
  # and `#preview` says what doing it would change without changing
  # anything. The MCP tool, the in-app `verb:` script step and the search
  # over verbs are all read off `REGISTRY` at the foot of this file, so a
  # fork that adds a primitive writes one file under `verbs/` and adds one
  # line to that list.
  #
  # `#call` is written by hand in each verb rather than generated, so the
  # compiler checks it against the method it calls: a changed signature
  # stops the build, and ameba lints the adapter like any other code.
  # Plan 430's "Slice 0's shape" records why discovery by annotation and
  # macro was tried and not adopted.
  module Verbs
    # What kind of value a parameter takes. A kind decides how a value is
    # read (`Args`) and what JSON type the MCP schema gives it. The kinds
    # belong to the recipe language, so they live in burl-recipe, which
    # reads the patterns that name them (ADR-0064, section 9).
    alias Kind = BurlRecipe::Kind

    # One parameter. `description` is what the MCP schema shows beside
    # it, and is the parameter's doc.
    record Param, name : String, kind : Kind, description : String, required : Bool = true

    # A verb's documentation, which every verb must carry (Paul,
    # 2026-11-18: "It should be searchable with docs"). Each field is
    # one or two sentences: what the verb does, what it writes, and what
    # its preview lists. The parameters' meanings are their
    # `Param#description`s.
    record Doc, summary : String, writes : String, preview : String

    # Where a verb comes from. Every verb today is built in; a verb note
    # (slice 4) will be `Notebook`. The order is the search's: this
    # notebook's verbs come before built-ins (Paul, 2026-11-18, review
    # 1483 item 4: "This notebook's verbs first, then built-ins").
    enum Source
      Notebook
      BuiltIn
    end

    # Everything about a verb except how it runs.
    #
    # `result` is the kind of value a recipe's `as x` binds after this verb,
    # or nil when it yields nothing to bind (a lint error to bind).
    #
    # `name` is the registry key (`note.retitle`). `pattern` is the phrase
    # a recipe step writes, built-in verbs being phrases as user verbs are
    # (Paul, 2026-11-18): words, and a typed slot `{param: kind}` for each
    # parameter, as in `Rename {id: note} to {title: text}`. Its slots are
    # exactly `params`, which `verbs_spec` checks through `.slots`.
    #
    # `tool`, `title` and `description` are the MCP tool's, kept as they
    # were when the tool was written by hand, so the tool an agent sees is
    # unchanged. `guards` names the note parameter an archived note
    # refuses (`MCP::Tools#refuse_if_archived`), or is nil for a verb with
    # its own answer to that, which `guards_reason` must then give.
    #
    # `result_slot` names the param whose value, after the run, is what `as x`
    # binds; nil means the note `run` returns, and only where `result` is
    # non-nil (task.move has neither, and nothing binds there). A slot of
    # another kind may carry the result: attachment.rename's `name` is Text
    # and its result is the Attachment of that name, which holds because
    # `check_filename!` refuses a bad name rather than normalising it, so the
    # stored name is exactly the slot's value. If names are ever normalised,
    # the result has to come from `Done` instead. `verbs_spec` checks it
    # names one of the verb's params and that `result` is set.
    record Spec,
      name : String,
      pattern : String,
      tool : String,
      title : String,
      description : String,
      params : Array(Param),
      writes : Bool,
      doc : Doc,
      result : Kind?,
      # Whether a recipe an agent sends (`burl_recipe_run`, note 2955) has
      # the verb. No default: a new verb says so, and one with no tool that
      # does the same is a `false` until argued (security-coordinator,
      # 2026-12-23).
      sent : Bool,
      result_slot : String? = nil,
      guards : String? = nil,
      guards_reason : String? = nil,
      source : Source = Source::BuiltIn,
      # Whether the verb is an MCP tool. Every verb is, but one that acts on
      # the person's own reading of the notebook: `seen.clear_all` would let
      # an agent clear the person's bell (Paul, 2026-11-18, REVIEW 1522 S4:
      # "seen.clear_all is NOT an MCP tool"). It is still a verb: the app,
      # a `verb:` step and the verb search find it.
      mcp : Bool = true,
      # Whether a recipe step can name the verb by `pattern`. A verb that
      # goes through a list is not: a recipe reaches it through burl's own
      # verb text (`BurlRecipe::Stdlib`), whose clause for a list calls the
      # verb's step for one item (plan 430, RL8 unit 4b1). Its MCP tool and
      # the search still read `pattern`.
      recipe : Bool = true,
      # The slots a recipe step writes with more than one value: a place in
      # a note, several values joined by `and`, or a text as typed (epic
      # RECIPES 2; `BurlRecipe::Shape`), by the slot's name. Such a verb is
      # not an MCP tool, whose arguments are one value each.
      shapes : Hash(String, BurlRecipe::Shape) = {} of String => BurlRecipe::Shape

    # A refusal a verb raises, one change a preview predicts, and what
    # running a verb would change: burl-recipe's since RL3c1 (plan 430),
    # where a recipe run carries them. The comments live there.
    alias Refused = BurlRecipe::Refused
    alias NotThere = BurlRecipe::NotThere
    alias Change = BurlRecipe::Change
    alias Preview = BurlRecipe::Preview

    # A verb's arguments, read by kind.
    #
    # The messages are the MCP's own (`MCP::Tools#arg_i64`, `#arg_s`,
    # `#fetch`), so a tool moved onto the registry refuses exactly as it
    # did before.
    struct Args
      getter raw : JSON::Any

      def initialize(@raw : JSON::Any)
      end

      # A note parameter: its id, after checking the note exists.
      def note(notes : Notes, key : String) : Int64
        id = int(key)
        notes.head(id) || raise Refused.new("No note with id #{id}")
        id
      end

      # An attachment parameter: the one attachment of note `note_id` named
      # by `key`'s filename. The messages are `burl_attachment_delete`'s.
      def attachment(notes : Notes, note_id : Int64, key : String) : Attachment
        filename = text(key)
        all = notes.attachments.list(note_id)
        found = all.select { |a| a.filename == filename }
        if found.empty?
          raise Refused.new("Note #{note_id} has no attachments") if all.empty?
          raise Refused.new("Note #{note_id} has no attachment named #{filename.inspect}; " \
                            "it has: #{all.map(&.filename).join(", ")}")
        end
        if found.count { |a| !a.kind.shortcut? } > 1
          raise Refused.new("This note has two files named #{filename}. Attach the one you want to rename " \
                            "again under its new name, then remove that one.")
        end
        if found.size > 1
          raise Refused.new("Note #{note_id} has #{found.size} attachments named #{filename.inspect} " \
                            "(#{found.map(&.kind.to_s.downcase).join(", ")}); rename one in burl first")
        end
        found.first
      end

      # The one thing in a note a place names, found by the run (`Shape::Place`).
      def place(key : String) : BurlRecipe::Run::Spot
        value = @raw[key]? || raise Refused.new("Missing required argument: #{key}")
        BurlRecipe::Run::Spot.from_json_any(value) || raise Refused.new("#{key} must be a place in a note")
      end

      # The values of a slot that takes several (`Shape::Each`), in order.
      def texts(key : String) : Array(String)
        list = @raw[key]?.try(&.as_a?) || raise Refused.new("Missing required argument: #{key}")
        list.map { |value| value.as_s? || raise Refused.new("#{key} must be strings") }
      end

      # The code fence that gave text `key`, its two fence lines included, or
      # nil when a quote or a text block did. `#text` is what is inside it.
      def fence(key : String) : String?
        @raw["#{key}.fence"]?.try(&.as_s?)
      end

      def text(key : String) : String
        value = @raw[key]?
        raise Refused.new("Missing required argument: #{key}") if value.nil? || value.raw.nil?
        value.as_s? || raise Refused.new("#{key} must be a string")
      end

      private def int(key : String) : Int64
        value = @raw[key]?
        raise Refused.new("Missing required argument: #{key}") if value.nil? || value.raw.nil?
        value.as_i64? || raise Refused.new("#{key} must be an integer")
      end
    end

    # What a verb's `#run` did, and how to take it back: burl-recipe's
    # (plan 430, RL3c1), so a recipe run in the library can keep it.
    alias Done = BurlRecipe::Done

    # A `Done` for a run that acted on `note` and wrote each of `wrote`,
    # with `data` for its undo. **Called inside the run's own write
    # window** (`Notes#atomically`), after its writes, so each hash is the
    # one the run left: read after the window closed, a peer's write
    # landing in between would be recorded as the run's, and a later undo
    # would erase it unrefused (burl-support's F1 on the undo).
    #
    # A note's hash covers the notes under it, so a write changes the hash
    # of every note above it too. Those go in `touched`, found here for
    # each of `wrote` so that no verb can leave them out. `touched` names
    # the others whose hash the run changed: the note one was moved out
    # of, or one a new title bound a link in. The notes above those are
    # found as well.
    def self.done(notes : Notes, note : Int64, wrote : Enumerable(Int64), data,
                  touched : Enumerable(Int64) = [] of Int64) : Done
      own = wrote.to_a.uniq
      hashes = own.to_h { |id| {id.to_s, notes.merkle.hash_of(id) || ""} }
      others = Notes.hashes_up(notes.session, own + touched.to_a).reject { |id, _| hashes.has_key?(id.to_s) }
      Done.new(note, JSON.parse({"wrote" => hashes, "touched" => others.transform_keys(&.to_s), "data" => data}.to_json))
    end

    # The links a run bound in other notes, as its `data` keeps them, and
    # read back for `Notes#unbind!`.
    def self.bindings_data(bound : Array(Notes::Binding))
      bound.map do |b|
        {"note_id" => b.note_id, "spans_before" => b.spans_before, "spans_after" => b.spans_after,
         "lines" => b.lines.map(&.to_a)}
      end
    end

    def self.bindings_of(data : JSON::Any?) : Array(Notes::Binding)
      return [] of Notes::Binding unless data && data.as_a?
      data.as_a.map do |b|
        Notes::Binding.new(b["note_id"].as_i64, b["spans_before"].as_s?, b["spans_after"].as_s?,
          b["lines"].as_a.map { |l| line = l.as_a; {line[0].as_s, line[1].as_s, line[2].as_s} })
      end
    end

    # Refuses an undo when a note the run wrote no longer holds what the
    # run left (burl-coordinator, 2026-11-18: a step whose note changed
    # since the run wrote it is refused). Asked before an undo writes
    # anything, so a refused undo changes nothing.
    def self.check!(notes : Notes, undo : JSON::Any) : Nil
      undo["wrote"].as_h.each do |id, hash|
        next if (notes.merkle.hash_of(id.to_i64) || "") == hash.as_s
        raise Refused.new("#{title_for_undo(notes, id.to_i64)} changed since the run wrote it, so undoing it " \
                          "would overwrite that change; nothing was undone")
      end
    end

    # Undoes a run that made a note: the note is deleted, subtree and all,
    # then the links it bound wait for its title again, in that order, as
    # note.retitle's do.
    def self.unmake(notes : Notes, undo : JSON::Any) : Nil
      check!(notes, undo)
      # nil when the run found the note already made and wrote nothing.
      made = undo["data"]["made"].as_i64? || return
      notes.atomically do
        notes.delete(made) if notes.find(made)
        notes.unbind!(bindings_of(undo["data"]["bindings"]?))
      end
    end

    # A note as an undo's refusal names it to a person: its title, or that
    # it is gone, and never its number.
    def self.title_for_undo(notes : Notes, id : Int64) : String
      notes.find(id).try(&.title.inspect) || "a note that is gone"
    end

    # The interface every verb implements.
    #
    # `#run` does the work and says how to take it back (`Done`); `#undo`
    # takes it back, refusing when a note it would restore changed since
    # (`Verbs.check!`). `#call` is the run's note, which is what each
    # caller reports: the MCP answers with that note, and the app selects
    # it. A recipe run keeps each step's `Done` and undoes the steps in
    # reverse (slice 3).
    module VerbForward
      abstract def verb_spec : Spec
      abstract def run(notes : Notes, args : Args) : Done
      abstract def undo(notes : Notes, undo : JSON::Any) : Nil
      abstract def preview(notes : Notes, args : Args) : Preview

      # Whether a scheduled run counts this step in a write after its own,
      # rather than in the same one (`Recipe::Run::VerbsHost#run`).
      def own_window? : Bool
        false
      end

      # Whether this step only reads and changes lines, all through
      # `LineRuns`, so that a list call can keep them in memory (`Pages`).
      # Without it the call writes what waits first: slower, never wrong.
      def lines_only? : Bool
        false
      end

      def call(notes : Notes, args : Args) : Int64
        run(notes, args).note
      end
    end

    # One search result: the verb, and why it matched.
    record Match, verb : VerbForward, rank : Int32

    # How a search reads its query.
    #
    # `Prefix` is what a completer asks while a step is being typed: the
    # name or the pattern starts with the query. `Loose` forgives: the
    # query's letters appear in the name or the pattern in order (so "rtit"
    # finds `note.retitle`), or every word of it is in the verb's doc.
    enum SearchMode
      Prefix
      Loose
    end

    # The verb named `name`, or nil.
    def self.find(name : String) : VerbForward?
      REGISTRY.find { |verb| verb.verb_spec.name == name }
    end

    # The verb whose MCP tool is `tool`, or nil. A verb that is not an MCP
    # tool is not found by its tool's name either, so no call reaches it.
    def self.by_tool(tool : String) : VerbForward?
      REGISTRY.find { |verb| verb.verb_spec.mcp && verb.verb_spec.tool == tool }
    end

    # The one search over verbs. The MCP's `burl_verb_search` calls it,
    # and so will the editor's completer (slice 2).
    #
    # Matching ignores case, and a verb is matched by its name and by its
    # pattern, whichever matches better. Results are in a stable order: by
    # rank (a name or pattern that starts with the query, then one that
    # contains it, then one that holds its letters in order, then a match
    # in the doc), then by name. Before either, by `Source`: this
    # notebook's verbs, then built-ins. An empty query matches every verb at the first rank, so it
    # lists them all by name.
    def self.matching(query : String, mode : SearchMode = SearchMode::Loose) : Array(Match)
      q = query.strip.downcase
      REGISTRY.compact_map { |verb| rank(verb, q, mode).try { |r| Match.new(verb, r) } }
        .sort_by! { |match| {match.verb.verb_spec.source.value, match.rank, match.verb.verb_spec.name} }
    end

    private def self.rank(verb : VerbForward, q : String, mode : SearchMode) : Int32?
      keys = {verb.verb_spec.name.downcase, verb.verb_spec.pattern.downcase}
      return 0 if keys.any?(&.starts_with?(q))
      return nil if mode.prefix?
      return 1 if keys.any?(&.includes?(q))
      return 2 if keys.any? { |key| in_order?(q, key) }
      words = q.split
      text = doc_text(verb.verb_spec).downcase
      return 3 if !words.empty? && words.all? { |word| text.includes?(word) }
      nil
    end

    # Whether `q`'s characters appear in `name` in order, gaps allowed.
    def self.in_order?(q : String, name : String) : Bool
      at = 0
      q.each_char do |char|
        found = name.index(char, at) || return false
        at = found + 1
      end
      true
    end

    # A pattern's slots, its refusal and its reader are burl-recipe's
    # (`BurlRecipe::Pattern`); the names stay here for the verbs that use
    # them. A verb whose pattern does not read cannot pass `verbs_spec`.
    alias Slot = BurlRecipe::Slot
    alias BadPattern = BurlRecipe::BadPattern
    SLOT = BurlRecipe::Pattern::SLOT

    def self.slots(pattern : String) : Array(Slot)
      BurlRecipe::Pattern.slots(pattern)
    end

    # Every word a verb's doc search looks in.
    def self.doc_text(spec : Spec) : String
      [spec.name, spec.pattern, spec.title, spec.doc.summary, spec.doc.writes, spec.doc.preview,
       spec.params.map { |param| "#{param.name} #{param.kind.to_s.downcase} #{param.description}" }].flatten.join(' ')
    end
  end
end

require "./verbs/line_runs"
require "./verbs/pages"
require "./verbs/note_retitle"
require "./verbs/note_archive"
require "./verbs/task_move"
require "./verbs/attachment_rename"
require "./verbs/attachment_move"
require "./verbs/note_from_template"
require "./verbs/note_make"
require "./verbs/seen_clear_all"
require "./verbs/tasks_move"
require "./verbs/rows_add"
require "./verbs/rows_from"
require "./verbs/text_add"
require "./verbs/delete"
require "./verbs/delete_list"
require "./verbs/note_move"
require "./verbs/remark_add"
require "./verbs/text_replace"
require "./verbs/rows_replace"
require "./verbs/table_add"
require "./verbs/task_set"
require "./verbs/tasks_place"

module Burl
  module Verbs
    # Every verb, in one plain list. A verb class not named here is not a
    # verb: nothing offers it. `verbs_spec` fails on an MCP tool or a
    # `verb:` step that names something missing from this list.
    # The `Make <format> note` verbs follow, one per word of FORMAT_WORDS,
    # then the wordings of `Add text` and `Add a row` from a row or a note.
    REGISTRY = ([
      NoteRetitle.new,
      NoteArchive.new,
      TaskMove.new,
      AttachmentRename.new,
      AttachmentMove.new,
      NoteFromTemplate.new,
      NoteFromTemplateOne.new,
      SeenClearAll.new,
      TasksMove.new,
      RowsAdd.new,
      TasksMoveOne.new,
      RowsAddOne.new,
      RowsAddOneIn.new,
      TableAdd.new,
    ] of VerbForward) + FORMAT_WORDS.keys.map { |word| NoteMake.new(word).as(VerbForward) } + TextAdd.all + RowsAddFrom.all +
               TaskSet.all + DeleteText.all + [NoteDelete.new.as(VerbForward)] +
               TextReplace.all + [RowsReplace.new.as(VerbForward)] + RowSet.all + [NoteMove.new.as(VerbForward), RemarkAdd.new.as(VerbForward)] + TasksPlace.all + DeleteList.all
  end
end
