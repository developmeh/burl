require "burl-recipe"
require "../notes"
require "../table_rows"
require "../tasks"
require "./line_runs"
require "./held"

module Burl
  module Verbs
    # Where a row goes in a table, and what its first column holds: what
    # `Add a row` asks of a note, without reading the table again for each.
    class TableEnd
      alias Line = LineRuns::Line

      getter header : Array(String)

      # The table's last line in the note.
      getter last : Int32

      # Table `which` of `lines`, or nil when they hold fewer.
      def self.of(lines : Array(Line), which : Int32) : TableEnd?
        table = TableRows.table(lines, which) || return nil
        foot = table.last_line
        few = {table.line, table.line + 1, foot}.to_a.uniq!.map { |n| lines[n][1] }
        new(table.header, foot, few, table.rows.map { |row| first(row) }.to_set)
      end

      # What `#holds?` looks for in a row: its first cell, read as a task.
      def self.first(row : BurlMd::Row) : String
        BurlRecipe::TaskSets.text(row.cell(0) || "")
      end

      # `few` is the table with its last row alone, which is all a new row's
      # text is made from.
      def initialize(@header : Array(String), @last : Int32, @few : Array(String), @firsts : Set(String))
      end

      # Whether a row's first cell is the task `text`, as a cell spells it: a
      # pipe in it is `\|` there.
      def holds?(text : String) : Bool
        @firsts.includes?(BurlMd::TableSource.escape(text))
      end

      # The line of a new last row. Raises `BurlMd::Error` for cells the
      # table has no columns for.
      def row(cells : Array(String)) : String
        body = @few.join('\n')
        BurlMd.add_row(body, BurlMd.tables(body)[0], cells).text
      end

      # Takes `text`, the line now under the last one, as the last row.
      # False when it is no row of this table.
      def grow(text : String) : Bool
        few = [@few[0], @few[1], text]
        added = BurlMd.tables(few.join('\n'))[0]?.try(&.rows[0]?) || return false
        @few = few
        @last += 1
        @firsts << TableEnd.first(added)
        true
      end
    end

    # The notes a list call works on, as lines in memory (plan 430; note 2897
    # unit 3). Its steps read and change these, and each note is written once,
    # when the list ends. Reading, hashing and writing the whole note for each
    # item is what made twice the items take four times as long.
    #
    # `LineRuns` asks here for a note's lines and writes them here, so a step
    # that goes through it needs to know nothing of this. **A step that does
    # anything else has the pages written first** (`#land`,
    # `VerbForward#lines_only?`), and so finds the file as it would be.
    class Pages
      alias Line = LineRuns::Line

      # How often a list has read a whole note: for its tasks, to find a table
      # by name, or to look for a question or a named table. What a spec
      # counts, since each takes as long as the note.
      class_property whole_reads = 0

      # One note: its lines as the file has them, and as the list left them.
      private class Page
        getter read : Array(Line)
        getter lines : Array(Line)
        # How many lines are each task, by its text: built when first asked,
        # and kept as lines come and go.
        @tasks : Hash(String, Int32)? = nil
        @ends = {} of Int32 => TableEnd
        # The note's tasks, and the index of each table a step has
        # named. **A kept one that is wrong writes to the wrong task or
        # table**, so each is dropped at any change but the one it follows:
        # tasks, one line for one line at the same indent; tables, one row
        # under a table's last.
        @parsed : Array(Tasks::Task)? = nil
        @named = {} of String => Int32
        @priorities : Tasks::Priorities? = nil
        # Whether a line could mark a question, once asked.
        @marked : Bool? = nil
        # The first line that reads each text, built when first asked.
        @places : Hash(String, Int32)? = nil

        def initialize(@id : Int64, @read : Array(Line))
          @lines = @read
        end

        def task?(text : String) : Bool
          tasks = @tasks ||= {} of String => Int32
          if tasks.empty?
            @lines.each { |(_, line)| count(tasks, line, 1) }
          end
          (tasks[text]? || 0) > 0
        end

        def place(text : String) : Int32?
          places = @places ||= {} of String => Int32
          if places.empty?
            @lines.each_with_index { |(_, line), i| places[line] ||= i }
          end
          places[text]?
        end

        # Takes `count` lines from `at` out and puts `texts` there under new
        # ids, in place: what a list does for each item, so it may not copy
        # the note. The lines that went, and the ones that came.
        def splice(at : Int32, count : Int32, texts : Array(String)) : {Array(Line), Array(Line)}
          @lines = @read.dup if @lines.same?(@read)
          went = @lines[at, count]
          came = texts.map { |text| {Blocks.new_stable_id.as(String?), text} }
          @lines[at, count] = came
          changed(at, went, came)
          {went, came}
        end

        def marked? : Bool
          marked = @marked
          return marked unless marked.nil?
          Pages.whole_reads += 1
          @marked = @lines.any? { |(_, line)| QuestionsKept.marked?(line) }
        end

        def table_end(which : Int32) : TableEnd?
          @ends[which]? || TableEnd.of(@lines, which).try { |found| @ends[which] = found }
        end

        # The tasks of this note, which is `note`, a todo.txt or markdown one.
        # A markdown note with a line that reaches past itself
        # (`MarkdownTasks.reaches?`) is read each time.
        def tasks(note : Note) : Array(Tasks::Task)
          @parsed || begin
            Pages.whole_reads += 1
            found = Tasks.of_body(note.id, note.title, Blocks.join(@lines.map(&.[1])), note.format)
            @parsed = found unless note.format == Tasks::MARKDOWN_FORMAT && @lines.any? { |(_, line)| MarkdownTasks.reaches?(line) }
            found
          end
        end

        # The priorities of `all`, the tasks just read: kept while the tasks
        # are.
        def priorities(all : Array(Tasks::Task)) : Tasks::Priorities
          return Tasks::Priorities.new(all) unless @parsed
          @priorities ||= Tasks::Priorities.new(all)
        end

        # The index of the table `ref` names, asking the block once for as
        # long as it holds. The block raises for a name that finds none.
        def table_named(ref : String, & : -> Int32) : Int32
          @named[ref]? || begin
            Pages.whole_reads += 1
            @named[ref] = yield
          end
        end

        def lines=(after : Array(Line)) : Array(Line)
          before, @lines = @lines, after
          most = Math.min(before.size, after.size)
          top = (0...most).find { |i| before[i] != after[i] } || most
          foot = (0...most - top).find { |i| before[-1 - i] != after[-1 - i] } || most - top
          changed(top, before[top...before.size - foot], after[top...after.size - foot])
          after
        end

        # Keeps what was built from the lines true: at `top`, `went` gave way
        # to `came`.
        private def changed(top : Int32, went : Array(Line), came : Array(Line)) : Nil
          @places = nil
          if came.any? { |(_, line)| QuestionsKept.marked?(line) }
            @marked = true
          elsif went.any? { |(_, line)| QuestionsKept.marked?(line) }
            @marked = nil
          end
          if tasks = @tasks
            went.each { |(_, line)| count(tasks, line, -1) }
            came.each { |(_, line)| count(tasks, line, 1) }
          end
          # A row under a table's last one leaves that table known, and no
          # other: the ones under it have moved.
          if went.empty? && came.size == 1
            @ends.select! { |_, table| top == table.last + 1 && table.grow(came[0][1]) }
            @named.clear if @ends.empty?
          elsif !went.empty? || !came.empty?
            @ends.clear
            @named.clear
          end
          if (parsed = @parsed) && !(went.empty? && came.empty?)
            if went.size == 1 && came.size == 1 &&
               (task = Tasks.replace!(parsed, top, came[0][1], @lines[top + 1]?.try(&.[1])))
              @priorities.try(&.set(task.parent_line, task.line, task.sentinel_todo.priority))
            else
              @parsed = @priorities = nil
            end
          end
        end

        private def count(tasks : Hash(String, Int32), line : String, by : Int32) : Nil
          text = BurlRecipe::TaskSets.task(@id, line).try(&.text) || return
          tasks[text] = (tasks[text]? || 0) + by
        end
      end

      @open = {} of Int64 => Page
      # What each step since the last landing gave as its undo, still empty.
      @waiting = [] of Hash(String, JSON::Any)
      # The lines the steps took from one note to another.
      # By the id each moved line has now.
      @moves = {} of String => Held::Move
      # Each note's row, kept while nothing is written (`@still`).
      @heads = {} of Int64 => Note

      # `still`: nothing is written while these pages are open, as in a plan or
      # a list worked out off the window.
      def initialize(@notes : Notes, @still : Bool = false)
      end

      # Note `id`'s row, for its title, format and whether it may be written:
      # its body is the file's, not the list's. A row carries the whole body,
      # so where nothing is written it is loaded once and not once an item.
      def head(id : Int64) : Note?
        return @notes.find(id) unless @still
        @heads[id]? || @notes.find(id).try { |note| @heads[id] = note }
      end

      def size(id : Int64) : Int32
        page(id).lines.size
      end

      def text(id : Int64, at : Int32) : String
        page(id).lines[at][1]
      end

      # Whether no line of note `id` holds anything.
      def blank?(id : Int64) : Bool
        page(id).lines.all? { |(_, line)| line.empty? }
      end

      # The first line of note `id` that reads `text`.
      def place(id : Int64, text : String) : Int32?
        page(id).place(text)
      end

      # Note `id`'s lines as the list has them now, the caller's to change.
      def lines(id : Int64) : Array(Line)
        page(id).lines.dup
      end

      # The same, or nil for a note no step has asked for: a read of many
      # notes takes the others from the file.
      def lines?(id : Int64) : Array(Line)?
        @open[id]?.try(&.lines)
      end

      def task?(id : Int64, text : String) : Bool
        page(id).task?(text)
      end

      def tasks(note : Note) : Array(Tasks::Task)
        page(note.id).tasks(note)
      end

      def priorities(note : Note, all : Array(Tasks::Task)) : Tasks::Priorities
        page(note.id).priorities(all)
      end

      def marked?(id : Int64) : Bool
        page(id).marked?
      end

      def table_named(id : Int64, ref : String, & : -> Int32) : Int32
        page(id).table_named(ref) { yield }
      end

      def table_end(id : Int64, which : Int32) : TableEnd?
        page(id).table_end(which)
      end

      # The first line of note `id` that reads `text`, looked for each time:
      # for a run, which changes the lines between two asks.
      def index(id : Int64, text : String) : Int32?
        page(id).lines.index { |(_, line)| line == text }
      end

      # `#write` for a step that says which lines of which note give way:
      # each edit is a note, where, how many go and what comes.
      def splice(note : Int64, edits : Array({Int64, Int32, Int32, Array(String)})) : Done
        gone = [] of {Int64, String, String}
        came = [] of {Int64, String, String}
        edits.each do |id, at, count, texts|
          went, added = page(id).splice(at, count, texts)
          went.each { |(own, text)| gone << {id, own, text} if own }
          added.each { |(own, text)| came << {id, own.not_nil!, text} }
        end
        taken(note, gone, came)
      end

      # Takes each note's lines as a step leaves them. A new line gets its id
      # here, and is written under it.
      #
      # The undo is empty until the pages are written: then the last step
      # since the landing before holds it for all of them, since nothing but
      # lines changed between, and an undo goes from the last step back.
      def write(note : Int64, books : Array({Int64, Array(Line), Array(Line)})) : Done
        gone = [] of {Int64, String, String}
        came = [] of {Int64, String, String}
        books.each do |id, _, after|
          page = page(id)
          kept = after.compact_map(&.[0]).to_set
          had = page.lines
          had.each { |(own, text)| gone << {id, own, text} if own && !kept.includes?(own) }
          page.lines = after.map do |(own, text)|
            line = own || Blocks.new_stable_id
            came << {id, line, text} unless own
            {line.as(String?), text}
          end
        end
        taken(note, gone, came)
      end

      # What a step leaves once its lines are taken: the moves are kept, and
      # its empty undo waits for the landing.
      private def taken(note : Int64, gone : Array({Int64, String, String}), came : Array({Int64, String, String})) : Done
        moved(gone, came)
        none = {} of String => JSON::Any
        undo = {"wrote" => JSON::Any.new(none), "data" => JSON::Any.new({"lines" => JSON::Any.new([] of JSON::Any)})}
        @waiting << undo
        Done.new(note, JSON::Any.new(undo))
      end

      # Writes each changed note once, and forgets the pages: what is asked
      # after this is read from the file.
      def land : Nil
        books = @open.compact_map { |id, page| {id, page.read, page.lines} unless page.read == page.lines }
        @open = {} of Int64 => Page
        waiting, @waiting = @waiting, [] of Hash(String, JSON::Any)
        return if books.empty?
        waiting.last.merge!(LineRuns.write_now(@notes, books[0][0], books).undo.as_h)
      end

      # What the list made, with nothing written: each changed note's blocks
      # as it was read, and its lines as the list left them.
      def held : Held
        books = @open.compact_map { |id, page| {id, @notes.blocks.of(id), page.lines} unless page.read == page.lines }
        titles = books.compact_map { |id, _, _| @notes.find(id).try { |note| {id, note.title} } }.to_h
        Held.new(books, @waiting, @moves.values, titles)
      end

      # Forgets everything: a list that failed made nothing.
      def drop : Nil
        @open = {} of Int64 => Page
        @waiting = [] of Hash(String, JSON::Any)
        @moves = {} of String => Held::Move
      end

      # A line that left one note and came to another, with the same text,
      # was moved: the landing has to know, to move what it reads by then.
      private def moved(gone : Array({Int64, String, String}), came : Array({Int64, String, String})) : Nil
        came.each do |(to, line, text)|
          at = gone.index { |(from, _, was)| from != to && was == text } || next
          from, old, _ = gone.delete_at(at)
          if first = @moves.delete(old)
            from, old = first.from, first.old
          end
          @moves[line] = Held::Move.new(from, old, to, line)
        end
      end

      private def page(id : Int64) : Page
        @open[id] ||= Page.new(id, LineRuns.read(@notes, id))
      end
    end
  end

  module Verbs
    # The pages of a preview (note 3209): each step's lines are put in them,
    # so the step after it is previewed on what a run would have left.
    # Nothing here can reach the file.
    class PreviewPages < Pages
      def initialize(notes : Notes)
        super(notes, still: true)
      end

      # Whether an earlier step left note `id`'s lines other than the file's.
      def changed?(id : Int64) : Bool
        @open[id]?.try { |page| page.read != page.lines } || false
      end

      def land : Nil
        raise "a preview's pages cannot land"
      end

      def held : Held
        raise "a preview's pages cannot land"
      end
    end
  end

  class Notes
    # The pages of the list call that is running, or nil.
    getter pages : Verbs::Pages? = nil

    # `#find` for a verb's step, which wants no body: `Verbs::Pages#head`.
    def head(id : Int64) : Note?
      pages = @pages
      pages ? pages.head(id) : find(id)
    end

    # Runs the block with every note's lines kept in memory, and writes the
    # changed notes once at its end. When it raises nothing is written. **It
    # is called inside a write window**, which keeps every other writer out
    # while the pages are ahead of the file.
    # A list call worked out and not written (note 2897 unit 4): the block
    # reads in one snapshot, on one connection of a read-only handle, and
    # what it changes stays in the pages that come back.
    def working_out(&) : Verbs::Held
      @db.as(DB::Database).using_connection do |conn|
        conn.exec "BEGIN"
        begin
          on_connection(conn) do
            @blocks.on_connection(conn) do
              @merkle.on_connection(conn) do
                pages = @pages = Verbs::Pages.new(self, still: true)
                yield
                pages.held
              end
            end
          end
        ensure
          @pages = nil
          conn.exec "COMMIT"
        end
      end
    end

    # Runs a preview over `Verbs::PreviewPages`, in one snapshot of the file
    # that is rolled back whatever happened, so a step's run cannot leave
    # anything behind. Inside a caller's window the window stays theirs.
    def previewing(&) : Nil
      session = @db
      return preview_pages { yield } unless session.is_a?(DB::Database)
      session.using_connection do |conn|
        conn.exec "BEGIN"
        begin
          on_connection(conn) do
            @blocks.on_connection(conn) do
              @merkle.on_connection(conn) { preview_pages { yield } }
            end
          end
        ensure
          conn.exec "ROLLBACK"
        end
      end
    end

    private def preview_pages(&) : Nil
      @pages = Verbs::PreviewPages.new(self)
      yield
    ensure
      @pages = nil
    end

    def paging(still : Bool = false, &) : Nil
      pages = @pages = Verbs::Pages.new(self, still)
      yield
      pages.land
    ensure
      @pages = nil
    end
  end
end
