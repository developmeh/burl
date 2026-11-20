require "burl-backend/burl"
require "./task_list"
require "./search_drawer"

module Burl
  module UI
    # A note that is not a row (tickets #495 and #442; ADR-0041).
    #
    # ## What it is
    #
    # A **rendering of a result**: a title, the lines something found,
    # and for every line the address it was read from. The top-level
    # task list is one (every todo.txt line in the `.burl`, or one tag's
    # share of them); a search's hits will be another (#491, #497). The
    # main pane draws it through the same producers a todotxt note has
    # -- list, matrix, calendar -- because `#source` is a todo.txt
    # document, and the lenses take a document.
    #
    # ## What it is not, and why that is the whole design
    #
    # #180 argued at length that an aggregate must never be a `notes`
    # row: sync, identity and every tree verb's guard clause assume a
    # row is *a place in a tree*, and a view materialised into the table
    # becomes a thing to migrate, to hash, to drain, and to disagree
    # with what it is a view of. #442 then asked for the aggregate to
    # display as a note and have a note's lenses, and could not resolve
    # the contradiction while "display as a note" meant "be a row".
    #
    # The resolution (note 81 section 4) is that the aggregate is
    # **addressed by a handle somebody is holding** -- a `Reference` --
    # and not by a tree position. Nothing here has an id in `notes`,
    # nothing here syncs, and no tree verb can reach it because it is
    # not in the tree. That is what lets the main pane draw it as a note
    # without any of #180's guards: the pane has three states (a
    # selected note, nothing, a held reference) rather than a fake row.
    #
    # Raylib-free, on `task_list.cr`'s precedent and for its reason:
    # `checks.burl-ui-spec` runs with no display, so the grouping, the
    # address table and the source document are covered by ordinary
    # specs rather than by a photograph of a window.
    #
    # ## Session-only, and the persisted thing is something else
    #
    # A `Reference` lives in the `App` and dies with it. No schema, no
    # migration, no merkle question, no conflict semantics (note 81
    # section 3). That decision holds for *references*. It does not hold
    # for **smart views** (#26, #500): Paul put those back in scope on
    # 2026-09-10 as a saved filter set that is committed and travels
    # with the `.burl`. So the persisted thing is a **`Source`** -- the
    # value that names what to run -- and never a `Reference` or a
    # `VirtualNote` that grew a `saved` flag. A reference takes a
    # result, not a query; the source is the query; #500 stores the
    # source. Keeping those three apart is what keeps #180's argument
    # intact for the aggregate while leaving #500 free to answer its own
    # question about where a stored query lives.
    class VirtualNote
      # One note's run of tasks, by index into `#tasks`. The list lens
      # draws a header per section, the way `TaskList.build` puts a
      # note's title above its tasks; the matrix and the calendar draw
      # no headers, because a quadrant is not a note.
      record Section, title : String, note_id : Int64, first : Int32, count : Int32 do
        def range : Range(Int32, Int32)
          first...(first + count)
        end
      end

      getter title : String
      # Every task, in the order the source document has them -- which
      # is `Burl::Tasks#all`'s order, note id then line, so a note's
      # tasks arrive together and `#sections` is one pass.
      getter tasks : Array(Burl::Tasks::Task)
      getter sections : Array(Section)
      # The search result this note was projected from, when it was
      # (#496): the sectioned document with its context lines and spans,
      # which #498 renders. A task-list note has none.
      #
      # **Two renderings of one result, not two results.** The document
      # view needs spans and context lines; the lens views need
      # addressable tasks, and are only meaningful where the hits are
      # task lines (section 14 Q3 greys the context control exactly
      # there). Carrying both is what keeps neither second-class, and
      # what keeps this type's own methods total: `#source` and
      # `#address` are over `#tasks` as they always were, and a body hit
      # with two context lines never has to pretend to be one.
      getter document : Burl::Search::Document?

      # **Two sets, and they are not the same thing.** `#tasks` is the
      # widest set: every todotxt task line the document draws, hit or
      # context row, whatever kind put it on screen -- because the
      # gesture on a search view (Paul, 2026-09-10: a click on a token
      # filters, and a context row is clickable too) addresses lines a
      # reader cannot tell apart, and an address that is not in the array
      # cannot be reached by any care in the caller. `#lens?` is the
      # narrower set: the lines a task kind matched, which is what the
      # matrix and the calendar lay out -- a calendar of tasks that merely
      # sit *next to* a hit is not what note 81 §3 buys. `#source` keeps
      # one line per task in `#tasks`, so a lens index and an address
      # index stay one number (§3's invariant); the lenses skip by asking
      # this, never by the document shrinking under them. A note with no
      # mask -- the task list -- lays out everything it addresses.
      def initialize(@title : String, @tasks : Array(Burl::Tasks::Task),
                     @document : Burl::Search::Document? = nil,
                     @lens_mask : Array(Bool)? = nil)
        @sections = VirtualNote.sections_of(@tasks)
      end

      # Does the `index`-th task belong in a lens's layout? See the
      # initializer. A search note answers false for a body-kind hit on a
      # task line and for a context row; nil past the end is false.
      def lens?(index : Int32) : Bool
        (mask = @lens_mask) ? (mask[index]? || false) : true
      end

      def count : Int32
        @tasks.size
      end

      # How many hits the result has, which is not `#count` (#497): a
      # search's hits are the document's, and `#tasks` also holds the
      # context rows a click can reach. The task list has no document and
      # every task is a hit. The reference row shows this number.
      def hit_count : Int32
        (doc = @document) ? doc.hit_count : @tasks.size
      end

      def empty? : Bool
        @tasks.empty?
      end

      # The todo.txt document the lenses draw: one line per task, no
      # blank lines, in `#tasks` order.
      #
      # **No blank lines is a property the address table depends on.**
      # `Todotxt.parse` drops blanks, and the matrix and calendar
      # producers address a task by its index in that parse (see
      # `App#matrix_task_at`); with none to drop, that index *is* the
      # index into `#tasks`, so `#address(index)` is a lookup rather
      # than the blank-counting walk `App#todo_row_at` has to do over a
      # real buffer. `virtual_note_spec.cr` pins the equality.
      #
      # Only todotxt tasks have a line here. A markdown task
      # (`Task#todo` nil) has no todo.txt reading this document could
      # carry -- `App#refresh_tasks!` already scans todotxt only for
      # exactly that reason -- so a markdown task handed in is an error
      # rather than a blank line, which would break the invariant above.
      def source : String
        Burl::Blocks.join(@tasks.map { |task| task.todo!.to_line })
      end

      # Where the `index`-th line of `#source` was read from: what a
      # tick or a quadrant drag on it has to write through
      # (`Burl::TaskWrite`). Nil past the end, which is a stale index
      # from a view built before a rescan.
      def address(index : Int32) : Burl::LineAddress?
        task = @tasks[index]?
        task ? Burl::LineAddress.of(task) : nil
      end

      def task(index : Int32) : Burl::Tasks::Task?
        @tasks[index]?
      end

      # `#tasks` grouped by note, in one pass, for `TaskList.build`'s
      # reason: the reader returns a note's tasks together.
      def self.sections_of(tasks : Array(Burl::Tasks::Task)) : Array(Section)
        sections = [] of Section
        tasks.each_with_index do |task, index|
          last = sections.last?
          if last && last.note_id == task.note_id
            sections[-1] = last.copy_with(count: last.count + 1)
          else
            sections << Section.new(task.note_title, task.note_id, index, 1)
          end
        end
        sections
      end

      # What produces a virtual note: the query, as a value.
      #
      # This is the seam #500 persists through. A smart view stores a
      # `Source` (the filter set), opens it into a `Reference` on
      # demand, and never stores the note the reference holds -- "like
      # real sql views, rendered on demand, never materialised" (Paul,
      # 2026-09-08). It is abstract rather than a union so that #491's
      # search query can join it without this file knowing its shape.
      abstract class Source
        # Run it. A fresh read every time, never a cached note: the
        # reference re-runs its source whenever the database changes
        # under it (`App#refresh_from_database!`), for the reason the
        # tag vocabulary is derived and never stored -- a view that gets
        # written down acquires the ability to disagree with what it is
        # a view of.
        abstract def build(db : DB::Database) : VirtualNote

        # What the reference row will call it (#497).
        abstract def label : String

        # #497's reference row, beside `#label` (burl-ca, 2026-09-10):
        # the scope the row shows truncated, and the kind glyph that rides
        # in it. Concrete `nil`s rather than `abstract`, so a source with
        # nothing to say says nothing and `TaskSource` needs no edit.
        #
        # `scope_label` takes the notebook because a scope is stable ids
        # and a source is a value that must not carry titles: the label
        # is a lookup at draw time, which is what keeps a rename honest
        # in the row. It returns the whole string, untruncated -- how
        # much fits is a `MeasureText` question only the row can answer
        # -- and `nil` means the whole notebook. There is no third state:
        # an empty scope is "everything" whether it was never set or was
        # cleared.
        def scope_label(notes : Burl::Notes) : String?
          scope_label_with(->(stable : String) { notes.resolve_stable_id(stable).try { |id| notes.find(id).try(&.title) } })
        end

        # The same, with each scope place's title found by `title_of` (a
        # stable id to a title, or nil for a note the notebook no longer
        # has). The app passes the tree's notes, so drawing the label (and
        # the render manifest, which lays FILTERS out after the database
        # has closed) reads nothing (plan 430's audit; searches-scoped).
        def scope_label_with(title_of : Proc(String, String?)) : String?
          nil
        end

        # `.re` for a regex query, nil for a plain one.
        def kind_glyph : String?
          nil
        end

        # The kinds this source matches, for #497's FILTERS section --
        # `titles`, `body`, `tasks`, `tags`, whichever are lit.
        #
        # Empty here rather than abstract, so a source that matches no
        # *kinds* answers honestly without an override: `TaskSource` is
        # not a search and has none. FILTERS draws no kinds row for an
        # empty array, which is the same "absent rather than `(none)`"
        # rule the section itself keeps.
        #
        # An array and not a joined string, unlike `#scope_label` beside
        # it, and the asymmetry is deliberate: a scope has a grammar --
        # title order, `-` for an excluded note, `(gone)` for a dead id
        # -- which is a fact about the scope and belongs here. Kinds have
        # none, so the separator is the column's business.
        def kind_labels : Array(String)
          [] of String
        end
      end

      # The top-level task list's source: every todo.txt task, or one
      # tag's.
      #
      # Todotxt only, restating `App#refresh_tasks!`'s paragraph rather
      # than inheriting it: every row this note draws goes through
      # `#todo_spans`' colouring and the `+tag` chips, none of which a
      # markdown task participates in, and `#source` above cannot carry
      # one at all.
      class TaskSource < Source
        getter filter : TaskList::Tag?

        def initialize(@filter : TaskList::Tag? = nil)
        end

        def build(db : DB::Database) : VirtualNote
          reader = Burl::Tasks.new(db)
          tasks = case tag = @filter
                  in Nil then reader.all(source: Burl::Tasks::FORMAT)
                  in TaskList::Tag
                    if tag.kind.project?
                      reader.all(project: tag.name, source: Burl::Tasks::FORMAT)
                    else
                      reader.all(context: tag.name, source: Burl::Tasks::FORMAT)
                    end
                  end
          VirtualNote.new(label, tasks)
        end

        # `TASKS`, or `TASKS +burl`: the panel's word, then the tag.
        def label : String
          tag = @filter
          tag ? "TASKS #{tag.label}" : "TASKS"
        end

        def with_filter(filter : TaskList::Tag?) : TaskSource
          TaskSource.new(filter)
        end
      end

      # A search's source (#496): the `Search::Query`, as the value #500
      # persists. `#build` runs the engine and projects the document's
      # task-line hits into the note's tasks -- every line the engine
      # reported for `Kind::Tasks` or `Kind::Tags` in a todotxt note,
      # addressed by its own `{note_id, line}` -- so the three lens arms
      # work over a task search with nothing in `VirtualNote` changed,
      # and the document rides beside them for #498's renderer.
      #
      # Todotxt only, for `TaskSource`'s reason: `VirtualNote#source`
      # cannot carry a markdown task, and the engine addresses a
      # markdown checkbox hit by the same `{note_id, line}` pair. One
      # format read per section with task hits, which is a handful of
      # rows per search.
      class SearchSource < Source
        getter query : Burl::Search::Query

        def initialize(@query : Burl::Search::Query)
        end

        def build(db : DB::Database) : VirtualNote
          notes = Burl::Notes.new(db)
          document = Burl::Search.run(notes, @query)
          tasks, mask = SearchSource.task_hits(notes, document)
          VirtualNote.new(label, tasks, document, mask)
        end

        # `SEARCH "invoice" +burl`: the panel's word, then the subject the
        # document's own header names.
        #
        # The composition itself moved to `SmartView.default_title` when
        # a second door opened onto it (#540): a view kept over the MCP
        # must be named the way one kept from this drawer is, and one
        # function is what makes that true rather than two that agree
        # today. Still read from here, because the panel's label and a
        # kept view's title are the same string by design -- that is
        # what `#keep_search!` means by "titled by its label".
        def label : String
          Burl::SmartView.default_title(@query)
        end

        def with_query(query : Burl::Search::Query) : SearchSource
          SearchSource.new(query)
        end

        # The scope in title order, `-` in front of an excluded note,
        # `(gone)` for an id the notebook no longer has, comma-separated
        # -- the same words and order the drawer's chips use, composed
        # here because the join is a fact about the scope's grammar.
        def scope_label_with(title_of : Proc(String, String?)) : String?
          return nil if @query.scope.empty?
          @query.scope.map do |place|
            {place, title_of.call(place.stable_id)}
          end.sort_by! { |(_, title)| {title.nil? ? 1 : 0, title || ""} }
            .map { |(place, title)| SearchDrawer.chip_label(title, place.exclude) }
            .join(", ")
        end

        def kind_glyph : String?
          @query.match.regexp? ? ".re" : nil
        end

        # The lit kinds, in the drawer's own words.
        #
        # `SearchDrawer.kind_label` rather than a `case` here, on
        # `#scope_label`'s precedent one method up: the drawer's toggles
        # say `titles`, `body`, `tasks`, `tags` and so does the manifest,
        # so FILTERS saying anything else would be a second vocabulary
        # for one set of things. `body` and not `bodies`, because that is
        # what the toggle says.
        #
        # Order is `Query`'s, which normalises `kinds` by enum value --
        # so the row reads the same however the toggles were clicked,
        # and toggling the same set on in a different sequence does not
        # reorder it.
        def kind_labels : Array(String)
          @query.kinds.map { |kind| SearchDrawer.kind_label(kind) }
        end

        # The document's task-line hits as addressable tasks, in document
        # order -- which is `Search.run`'s note order, so a note's hits
        # arrive together and `VirtualNote#sections` is one pass.
        #
        # Through `Tasks.of_body` over the whole note and not by parsing
        # the hit line's text (burl-a1, 2026-09-10): `TaskNesting.places`
        # needs every task in the note, so a task built from one line
        # would report `depth: 0` and `blocked?: false` here and its real
        # structure in the task list -- invisible until #291's roll-up is
        # drawn, and then two answers for one line. One scan per note
        # with task hits, and the task is the same object the task list
        # would hand out.
        #
        # Two answers from one walk (see `VirtualNote#initialize`): every
        # todotxt task on a line the document *draws* -- a hit of any
        # kind, or a context row -- goes into the tasks, and the mask says
        # which of them a task kind actually matched. Scoping the tasks by
        # reason was the defect burl-a1 found on 2026-09-10: a `Body` hit
        # on a task line, and a context row, were not in the array a
        # results row's `task_index` points into.
        def self.task_hits(notes : Burl::Notes, document : Burl::Search::Document) : {Array(Burl::Tasks::Task), Array(Bool)}
          tasks = [] of Burl::Tasks::Task
          mask = [] of Bool
          document.sections.each do |section|
            drawn = section.lines.map(&.number)
            next if drawn.empty?
            by_task_kind = section.lines.select { |line| line.reasons.any?(&.task_line?) }.map(&.number)
            next unless (note = notes.find(section.note_id)) && note.format == Burl::Tasks::FORMAT
            Burl::Tasks.of_body(note.id, note.title, note.body, note.format).each do |task|
              next unless drawn.includes?(task.line)
              tasks << task
              mask << by_task_kind.includes?(task.line)
            end
          end
          {tasks, mask}
        end
      end

      # The handle: a source, the note it last produced, and the lens
      # it is being looked at through.
      #
      # `lens` is the same vocabulary `notes.view` uses -- nil for the
      # list, `App::MATRIX_VIEW`, `App::CALENDAR_VIEW` -- and is stored
      # here rather than on any row because there is no row. It is
      # opaque to this file on purpose: the list of lenses is
      # `App::CONTEXT_MENU_VIEWS`'s, and a second copy here would be the
      # third place it has to be kept.
      class Reference
        getter source : Source
        getter note : VirtualNote
        property lens : String?
        # The smart view this reference was opened from, or was kept as
        # (#500): the `notes` row of `Note::VIEW_FORMAT` whose clauses are
        # the source's query. Nil for a session-only reference. The row is
        # what travels; the reference is still the session's handle.
        property view_id : Int64?

        def initialize(@source : Source, @note : VirtualNote, @lens : String? = nil,
                       @view_id : Int64? = nil)
        end

        def kept? : Bool
          !@view_id.nil?
        end

        def self.open(source : Source, db : DB::Database, lens : String? = nil) : Reference
          new(source, source.build(db), lens)
        end

        # Re-run the source. Called on every external change and after
        # every write the reference itself makes, because the note it
        # holds is a *reading* and a reading that is not re-taken after
        # the file moved is the aggregate showing a task as open that
        # was just ticked.
        def refresh!(db : DB::Database) : Nil
          @note = @source.build(db)
        end

        # Point the handle at a different source and re-run it -- the
        # task list changing its filter is the same handle asking a
        # narrower question, not a new handle; #497's row keeps its
        # identity across a chip click.
        def retarget!(source : Source, db : DB::Database) : Nil
          @source = source
          refresh!(db)
        end

        def label : String
          @source.label
        end

        # The search document behind this handle, or nil for a reference
        # that is not a search (#496). What #498 renders.
        def document : Burl::Search::Document?
          @note.document
        end

        # The row's count (#497): hits, not addressable lines.
        def hit_count : Int32
          @note.hit_count
        end
      end
    end
  end
end
