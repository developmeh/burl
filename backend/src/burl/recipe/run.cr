require "json"
require "../smart_view"
require "../table_names"
require "./landing_guard"

module Burl
  module Recipe
    # Running a recipe (plan 430, slice 3). The interpreter is
    # burl-recipe's `BurlRecipe::Run` since RL3c2: it walks the steps the
    # linter chose and asks a `Host` for every verb call, note and undo.
    # This is the backend's side of it: planning a note's steps, and
    # `VerbsHost`, which answers the host's questions from this notebook's
    # verbs and notes. Its names (`Run::Step`, `Record`, `Foresight`, ...)
    # are the library's.
    class Run < BurlRecipe::Run
      alias Value = BurlRecipe::Run::Value
      alias Attached = BurlRecipe::Run::Attached
      alias Status = BurlRecipe::Run::Status
      alias Outcome = BurlRecipe::Run::Outcome
      alias Step = BurlRecipe::Run::Step
      alias Record = BurlRecipe::Run::Record
      alias Frame = BurlRecipe::Run::Frame
      alias Foresight = BurlRecipe::Run::Foresight
      alias PathMissing = BurlRecipe::Run::PathMissing

      # The steps of `body` (read as `format`), or a reason the recipe
      # cannot run at all. A recipe with any lint mark runs nothing:
      # preview, step-through and run are all off (item 8). A verb note on
      # its own does not run: it runs when a recipe calls it.
      #
      # The steps come from burl-recipe's linter, which chose each step's
      # verb or clause, so the runner runs exactly what the marks read
      # (plan 430, RL2).
      def self.plan(body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Step) | String
        issues = Recipe.lint(body, format, vocabulary, note_id)
        return problems(issues.size) unless issues.empty?
        reads = Recipe.step_reads(body, format, vocabulary, note_id)
        library = vocabulary.library
        return planned(reads, reads, library, note_id) unless format == FORMAT
        export = BurlRecipe::Parser.note(body).export
        return "A verb note runs when a recipe calls it." if export.try(&.kind.verb?)
        top = export.try(&.line) || 0
        made = Planning.new
        steps = planned(reads.select(&.block.== top), reads, library, note_id, body: body, made: made)
        made.over? ? TOO_MANY_STEPS : steps
      end

      # Verb note `id`'s steps: those of the clause written at `block`, or
      # of its first block.
      def self.verb_steps(vocabulary : Vocabulary, id : Int64, block : Int32? = nil) : Array(Step)
        BurlRecipe::Run.verb_steps(vocabulary.library, id, block)
      end

      def self.problems(count : Int32) : String
        count == 1 ? "1 problem" : "#{count} problems"
      end

      # `pressed` says that a person started this run and reads what it does.
      # A run that does not say so is held to what a scheduled one may do.
      # `title` is the recipe's, for a step that signs what it writes.
      def initialize(notes : Notes, steps : Array(Step), vocabulary : Vocabulary, today : Time,
                     pressed : Bool = false, title : String? = nil, host : VerbsHost? = nil)
        super(host || VerbsHost.new(notes, vocabulary, pressed: pressed, title: title), steps, today)
        # Every preview and run of a recipe comes through here.
        self.room = MemoryRoom.asked
      end

      # Whether the next step is a list that can be worked out off the window:
      # every verb it runs, at any depth, only reads or changes lines. `recipe`
      # and `body` are where the recipe's own verbs are read from.
      def off_window?(recipe : Int64, body : String) : Bool
        record = frames.last.next_record || return false
        step = record.step
        return false if step.list.nil?
        note = step.verb_note || return lines_only?(step.signature)
        library = host.as(VerbsHost).vocabulary.library
        seen = Set(Int64).new
        notes = [note]
        while id = notes.shift?
          next unless seen.add?(id)
          text = (id == recipe ? body : library.body(id)) || return false
          BurlRecipe::Calls.step_reads(text, library, id).each do |read|
            sig = read.signature
            case sig.origin
            in .built_in? then return false unless lines_only?(sig)
            in .notebook? then sig.note_id.try { |called| notes << called }
            in .local?
            end
          end
        end
        true
      end

      private def lines_only?(sig : BurlRecipe::Signature) : Bool
        BurlRecipe::TaskSets.reader?(sig.name) || Verbs.find(sig.name).try(&.lines_only?) == true
      end

      # How many tasks the next step, a list call, is given; 0 for a list of
      # anything else.
      def list_size : Int32
        record = frames.last.next_record || return 0
        listed_lines(record.step, frames.last.bindings).size
      end

      # Runs the next step, a list call, on `reader`, a read-only handle, and
      # writes nothing. What it made lands with `Verbs::Held#land` (note 2897
      # unit 4).
      #
      # `body` must be the text the run was planned from, as the caller holds
      # it, never the note read again here: an edit in between would be taken
      # for what runs.
      def hold_step!(reader : Notes, recipe : Int64, body : String) : Verbs::Held
        verbs = host.as(VerbsHost)
        guard = LandingGuard.new(verbs.notes, recipe, body, verbs.vocabulary)
        record = frames.last.next_record
        picked = record ? listed_lines(record.step, frames.last.bindings) : Set(String).new
        held = verbs.working_out(reader) { step! }
        held.guard = ->(notes : Notes) { guard.check!(notes) }
        held.picked = picked
        held.repick = -> { record ? listed_lines(record.step, reread(record)) : Set(String).new }
        held
      end

      # The lines of the tasks `step` is given.
      private def listed_lines(step : Step, names : Hash(String, Value)) : Set(String)
        lines = Set(String).new
        step.slots.each do |_, token|
          names[token.text]?.as?(BurlRecipe::Tasks).try(&.items.each { |task| task.id.try { |id| lines << id } })
        end
        lines
      end

      # Called with the window's connection as each writing step lands, in
      # that step's own write, or right after it for a verb that opens its own
      # (`VerbForward#own_window?`): a scheduled run keeps its count so (plan 2623
      # slice 5b, R7). A step that is taken back takes back what this wrote.
      def landing=(landing : Proc(DB::Connection, Nil)?) : Nil
        host.as(VerbsHost).landing = landing
      end

      # How many of the recipe's own steps wrote: a step that calls a verb
      # note counts once any step in it has, finished or not. `landing`
      # counts the step now being written too. A list call is counted when it
      # is done, by what its steps wrote.
      def steps_written(landing : Bool = false) : Int32
        current = landing && !host.as(VerbsHost).listed? ? next_index : nil
        records.each_with_index.count { |record, i| i == current || record.leaves.any?(&.outcome.written?) }
      end

      # A verb note previewed on its own, its slots given `values` (REVIEW
      # 1528 item 5, Paul: "(b) Preview it with values you give"). There is
      # no run: a verb note runs when a recipe calls it, under that
      # recipe's acceptance. A string, as `.plan`'s, when it cannot be
      # previewed at all.
      #
      # `clause` is which of the verb's clauses, counted from 0 in the
      # note's order: its slots are the ones given values, and only its
      # own steps are previewed (Paul, 2026-12-11, REVIEW 2468 item 9: the
      # VERB bar's clause picker).
      def self.preview_verb(notes : Notes, vocabulary : Vocabulary, verb_id : Int64,
                            values : Hash(String, Value), today : Time, clause : Int32 = 0) : Array(Foresight) | String
        made = verb_preview(notes, vocabulary, verb_id, today, clause)
        return made if made.is_a?(String)
        made[0].preview_given(made[1], values)
      end

      # What `.preview_verb` previews, not previewed yet: a run of the
      # clause's steps and the clause's slots, or the refusal. A caller that
      # previews off the frame looks at the steps first.
      def self.verb_preview(notes : Notes, vocabulary : Vocabulary, verb_id : Int64, today : Time, clause : Int32 = 0)
        verb = vocabulary.verb_notes[verb_id]? || return "This note is not a verb note."
        count = vocabulary.verb_problems(verb_id)
        return problems(count) if count > 0
        picked = verb.clauses[clause]? || return "This verb has no clause #{clause + 1}."
        {new(notes, verb_steps(vocabulary, verb_id, picked.line), vocabulary, today, pressed: true), picked.slots}
      end

      # The host a run asks: this notebook's built-in verbs, its notes and
      # its write window. A verb's own refusal (`Verbs::Refused`) is the
      # library's `Refused`, so the run catches it as it is raised.
      class VerbsHost < BurlRecipe::Run::Host
        # The notes this host reads and writes.
        getter notes : Notes

        # The verbs a step here can call: this notebook's.
        getter vocabulary : Vocabulary

        # The throwaway notebook's file, for a host `#scratch` made; nil
        # for the notebook a person has open.
        getter path : String?

        # `examples_dir` is where `#scratch` puts each example's notebook.
        def initialize(@notes : Notes, @vocabulary : Vocabulary,
                       @examples_dir : String = VerbsHost.examples_dir,
                       @database : Database? = nil, @path : String? = nil, @pressed : Bool = false, @title : String? = nil)
        end

        def verb?(verb : String) : Bool
          !Verbs.find(verb).nil?
        end

        def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
          refusing do
            found = listed? ? settled(verb) : forward(verb)
            given = given(args)
            found.preview(@notes, given).tap { carry(found, given) }
          end
        end

        # In a preview, a step that only changes lines is run into the pages,
        # for the steps after it to be previewed on (note 3209).
        private def carry(verb : Verbs::VerbForward, args : Verbs::Args) : Nil
          verb.run(@notes, args) if @notes.pages.is_a?(Verbs::PreviewPages) && verb.lines_only?
        end

        # A list call's pages are open already, and a preview's too.
        def previewing(& : ->) : Nil
          @notes.pages ? yield : @notes.previewing { yield }
        end

        # Each note's lines are read once for the whole plan (`Verbs::Pages`):
        # a list asks for them at every item. Nothing is written, so there is
        # nothing to land. In a list call the pages are open already.
        def planning(& : ->) : Nil
          @notes.pages ? yield : @notes.paging(still: true) { yield }
        end

        # Whether a list call is running, and whether a step in it wrote.
        getter? listed : Bool = false
        @list_wrote = false

        # A list call: its steps work on the notes' lines in memory, and each
        # note is written once, at its end (`Verbs::Pages`). So is the count
        # a scheduled run keeps (`landing`). A list inside a list is part of
        # the one around it.
        def listed(& : ->) : Nil
          return yield if listed?
          begin
            @listed = true
            @list_wrote = false
            next_working { yield } if @working
            return if @working
            @notes.atomically do |conn|
              @notes.paging { yield }
              @landing.try(&.call(conn)) if @list_wrote
            end
          ensure
            @listed = false
          end
        end

        # Whether a list is being worked out, on a handle that writes nothing.
        @working = false

        # Runs the block with `reader` as this host's notes, and gives back
        # what its list made.
        def working_out(reader : Notes, & : ->) : Verbs::Held
          window, @notes = @notes, reader
          @working = true
          reader.working_out { yield }
        ensure
          @notes = window.not_nil!
          @working = false
        end

        # A list that fails made nothing.
        private def next_working(& : ->) : Nil
          yield
        rescue ex
          @notes.pages.try(&.drop)
          raise ex
        end

        # The verb, with a list call's pages written first when it does more
        # than change lines.
        private def settled(verb : String) : Verbs::VerbForward
          found = forward(verb)
          return found if found.lines_only?
          # Before the preview too: it would have the waiting pages written.
          on_window!(verb) if @working
          @notes.pages.try(&.land)
          found
        end

        private def on_window!(verb : String) : NoReturn
          raise Verbs::Refused.new("#{verb} changes more than lines, so it runs on the window")
        end

        # What each writing step does in its own write before it commits
        # (`Run#landing=`); nil for a run by hand, whose steps write as their
        # verbs do.
        property landing : Proc(DB::Connection, Nil)? = nil

        def run(verb : String, args : JSON::Any) : BurlRecipe::Done
          refusing { write(verb, args) }
        end

        # What a verb will not do to this notebook's notes is its step's
        # refusal, in the words it was said in. A note that is put away is
        # refused below the verbs, as an SQLite error. A lock, or a file
        # held or damaged, is no step's and goes on up.
        private def refusing(&)
          yield
        rescue ex
          case ex
          when ReadOnly::Refused, Notes::CycleError, Notes::TooManyNotesError, Notes::TitleFoldsEmptyError,
               Archive::Error, Deleted::Error, Attachments::Refused, BurlMd::Error
            raise Verbs::Refused.new(ex.message || "refused")
          else
            raise ex
          end
        end

        private def write(verb : String, args : JSON::Any) : BurlRecipe::Done
          # Off the window only a list call has pages to write to.
          on_window!(verb) if @working && !listed?
          return settled(verb).run(@notes, given(args)).tap { @list_wrote = true } if listed?
          landing = @landing || return forward(verb).run(@notes, given(args))
          return counted_after(verb, args, landing) if forward(verb).own_window?
          @notes.atomically do |conn|
            forward(verb).run(@notes, given(args)).tap { landing.call(conn) }
          end
        end

        # A verb that writes in a window of its own is counted in one right
        # after it. **A crash between the two leaves the count one short**,
        # as does a lock taken there: the step has written, so the refusal
        # stops here rather than leave it to be run again, and the next
        # count or the finished record puts the number right.
        private def counted_after(verb : String, args : JSON::Any, landing : Proc(DB::Connection, Nil)) : BurlRecipe::Done
          done = forward(verb).run(@notes, given(args))
          begin
            @notes.atomically { |conn| landing.call(conn) }
          rescue ex : SQLite3::Exception
            raise ex unless WriteQueue.lock?(ex)
          end
          done
        end

        def undo(verb : String, undo : JSON::Any) : Nil
          forward(verb).undo(@notes, undo)
        end

        def check!(wrote : JSON::Any) : Nil
          Verbs.check!(@notes, wrote)
        end

        def atomically(& : ->) : Nil
          @notes.atomically { yield }
        end

        def result_slot(verb : String) : String?
          Verbs.find(verb).try(&.verb_spec.result_slot)
        end

        def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
          @vocabulary.resolve.call(ref)
        end

        def title(note : Int64) : String?
          @notes.find(note).try(&.title)
        end

        def parent(note : Int64) : Int64?
          @notes.find(note).try(&.parent_id)
        end

        def child(parent : Int64?, title : String) : Int64?
          @notes.children(parent).find { |n| n.title.compare(title, case_insensitive: true) == 0 }.try(&.id)
        end

        # The attachment verbs: the note the file is on before, and after.
        # Rename leaves it where it was; a move puts it on `to`.
        ATTACHMENT_SLOTS = {"attachment.rename" => {"note", "note"}, "attachment.move" => {"note", "to"}}

        def attachment_slots(verb : String) : {String, String}?
          ATTACHMENT_SLOTS[verb]?
        end

        # The tasks `query` matches, read as search reads a saved view's
        # tokens (`SmartView.term_of`): `+project`, `@context`, `(A)`,
        # `key:value`, `due_before:` and `due_after:` with a day, a leading
        # `-` to leave one out; the other words are text, matched as one
        # phrase as search's text mode does (RL8 unit 6; REVIEW 2774 Q1). A
        # due key whose value is no day fails the step, naming `today`, the
        # run's day, as one to write.
        def matching(tasks : BurlRecipe::Tasks, query : String, today : String) : BurlRecipe::Tasks
          terms = [] of Search::Term
          words = [] of String
          query.split.each do |token|
            BurlRecipe::TaskSets.no_day(token, today).try { |said| raise Verbs::Refused.new(said) }
            if term = SmartView.term_of(token)
              terms << term
              next
            end
            words << token
          end
          search = Search::Query.new(text: words.join(' '), tags: terms)
          BurlRecipe::Tasks.new(tasks.items.select { |task| Search.task_line_matches?(search, task.said) })
        end

        # A todo.txt note's tasks, every line of it that is one, a markdown
        # note's checkboxes (SPEC 2), or its first table as rows, for the steps that read them
        # (plan 430, RL5). An archived note can be read. Both are read from
        # the note's lines (`blocks`), the ones tasks.move and rows.add
        # write, so a task is found where it was read. A note's attachments
        # are its files as its attachment list gives them, by name, each
        # carrying the note (RL8 unit 5). Its notes are its children, in
        # tree order, archived ones included (RL8 unit 5c; REVIEW 2772 Q3).
        def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
          found = @notes.find(note) || raise Verbs::Refused.new("No note with id #{note}")
          return rows(found) if kind.rows?
          if kind.notes?
            return BurlRecipe::Notes.new(@notes.children(note).map { |n| BurlRecipe::NoteItem.new(n.id, n.title, n.archived?, n.format, n.deleted?) })
          end
          if kind.attachments?
            return BurlRecipe::Attachments.new(@notes.attachments.list(note).map { |a| BurlRecipe::Run::Attached.new(note, a.filename) })
          end
          unless kind.tasks? && Tasks.reads?(found.format)
            raise Verbs::Refused.new("#{found.title} is not a todo.txt or markdown note, so it has no tasks to read")
          end
          BurlRecipe::Tasks.new(look(note).tasks.values)
        end

        # The table under note `note`'s heading that `table`
        # names (RL9a, `TableNames`): its rows, or the reason there are none.
        def table_rows(note : Int64, table : String) : BurlRecipe::Run::Value
          found = @notes.find(note) || raise Verbs::Refused.new("No note with id #{note}")
          raise Verbs::Refused.new("#{found.title} has no table") unless found.format == "markdown"
          lines = TableNames.lines_of(@notes, note)
          finding = TableNames.find(lines, table)
          TableNames.reason(finding, found.title).try { |reason| raise Verbs::Refused.new(reason) }
          looked = look(note)
          table_as_rows(looked.tables.values[finding.index], looked)
        end

        # The first table of a markdown note: its header as the columns,
        # each row's cells by column. Table grammar is markdown's, so a
        # note of another format has none.
        private def rows(found : Note) : BurlRecipe::Rows
          looked = look(found.id)
          table = (looked.markdown? ? looked.tables.first_value? : nil) ||
                  raise Verbs::Refused.new("#{found.title} has no table")
          table_as_rows(table, looked)
        end

        private def table_as_rows(table : BurlMd::Table, looked : Looked) : BurlRecipe::Rows
          items = table.rows.map do |row|
            BurlRecipe::Row.new(table.header.each_with_index.to_h { |name, i| {name, row.cell(i) || ""} }, looked.id, looked.ids[row.line]?)
          end
          BurlRecipe::Rows.new(table.header, items)
        end

        # What a recipe's conditions read (slice RL6): a note's text, its
        # tasks counted as the task lists count them, and its children. They
        # are asked before a run and after it, never inside a list call.
        def note_text(note : Int64) : {String, String}?
          @notes.find(note).try { |n| {n.format, n.body} }
        end

        def task_counts(note : Int64) : {Int32, Int32}?
          found = @notes.find(note) || return nil
          return nil unless Tasks.reads?(found.format)
          tasks = Tasks.of_body(found.id, found.title, found.body, found.format)
          done = tasks.count(&.done)
          {tasks.size - done, done}
        end

        def child_count(note : Int64) : Int32?
          @notes.children(note).size
        end

        # Each example's throwaway notebook goes here, beside the save
        # locks: regenerable, so the cache directory (ADR-0064, section 8).
        def self.examples_dir : String
          File.join(Paths.cache_dir, "examples")
        end

        # A new `.burl` named for `name` under the examples directory,
        # holding one top-level note per sample, and a host over it. A
        # notebook left by this example's last run is deleted first, and
        # another example's is kept. The host owns the file's connection:
        # `#close` it when the run is done.
        def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
          Dir.mkdir_p(@examples_dir)
          path = File.join(@examples_dir, "#{name.scrub.gsub(/[^A-Za-z0-9_-]/, "_")}.burl")
          {"", "-wal", "-shm", "-journal"}.each { |tail| File.delete(path + tail) if File.exists?(path + tail) }
          database = Database.create(path)
          begin
            notes = Notes.new(database.db)
            samples.each { |sample| notes.create(nil, sample.title, sample.body, format: sample.format) }
            database.save
            VerbsHost.new(notes, Vocabulary.of(notes), @examples_dir, database, path, @pressed)
          rescue exception
            database.close
            raise exception
          end
        end

        # Closes a throwaway notebook's connection; nothing for the open one.
        def close : Nil
          @database.try(&.close)
        end

        # The step's arguments, with whether a person started the run and the
        # recipe's title: hidden ones, as the run's own `_run_today` is.
        private def given(args : JSON::Any) : Verbs::Args
          hidden = {"_run_pressed" => JSON::Any.new(@pressed)}
          @title.try { |title| hidden["_run_recipe"] = JSON::Any.new(title) }
          Verbs::Args.new(JSON::Any.new(args.as_h.merge(hidden)))
        end

        private def forward(verb : String) : Verbs::VerbForward
          Verbs.find(verb) || raise Verbs::Refused.new("no verb runs this step")
        end
      end
    end
  end
end
