module BurlRecipe
  class Run
    # Each note an earlier step of this compile writes, the line of the last
    # step to write it, and which write that was, counted from 1. A read of
    # one of them waits on that line.
    @written = {} of Int64 => {Int32, Int64}
    @writes = 0_i64

    # The writes made under a call on the rest that has ended, first and
    # last, and that call's line, which the clause that made the call waits
    # on for any of them. In order, none over another: marking each note
    # again at each item would grow as the list squared.
    @under_rest = [] of {Int64, Int64, Int32}

    # The notes an earlier step renames, moves, archives or deletes, each
    # as `@written` holds it. Its name, its path and its place among the
    # notes beside it are what that step changes.
    @renamed = {} of Int64 => {Int32, Int64}

    # The verbs that change those, for a step that cannot be previewed yet.
    RENAMES = {"note.retitle", "note.move", "note.archive", "delete.note", "delete.notes"}

    # Marks what `node`, the step at `line`, writes: the notes it changes,
    # and for a note it renames, moves, archives or deletes, the note it
    # is under before and after, whose list of notes changes with it.
    private def mark(node : Plan::Node, line : Int32) : Nil
      renamed = renames(node)
      notes = Plan.writes(node) | renamed.compact_map { |note| @host.parent(note) } | new_parents(node)
      notes.each { |note| wrote(note, line) }
      renamed.each { |note| @renamed[note] = @written[note] }
    end

    private def renames(node : Plan::Node) : Array(Int64)
      case node
      when Plan::Write
        node.changes.select(&.field.in?("title", "parent", "archived")).map(&.note_id)
      when Plan::Deferred, Plan::Refused
        RENAMES.includes?(node.step.signature.name) ? node.writes : [] of Int64
      else
        [] of Int64
      end
    end

    # Where `node` puts the notes it moves. A preview names Deleted by its
    # title, and an archive section by its id.
    private def new_parents(node : Plan::Node) : Array(Int64)
      return [] of Int64 unless node.is_a?(Plan::Write)
      node.changes.compact_map do |change|
        next unless change.field == "parent"
        to = change.after || next
        to.to_i64? || @host.child(nil, to)
      end
    end

    # The line `step` waits on for a name or a path it reads that an
    # earlier step changes: a quoted path to a note, or a held note's name,
    # or a field of it, written into text. Nil when it reads none.
    private def renamed_line(step : Step) : Int32?
      return nil if @renamed.empty? || Find.across?(step.signature)
      step.slots.flat_map do |slot, token|
        next path_read(slot, token) if token.kind.quoted? && slot.note?
        next [] of Int64 if token.kind.word? && !slot.kind.text?
        words_read(slot, token).flat_map { |word| name_read(word) }
      end.compact_map { |note| marked_line(@renamed, note) }.max?
    end

    # The notes a quoted path goes through.
    private def path_read(slot : Slot, token : Token) : Array(Int64)
      up(resolve_path(token.text))
    rescue Refused | PathMissing
      [] of Int64
    end

    # The notes `word` reads the name or place of, when it names a held note
    # or a field of one.
    private def name_read(word : String) : Array(Int64)
      ref = Fields.ref(word)
      note = @bindings[ref.try(&.name) || word]?.as?(Int64) || return [] of Int64
      case ref.try(&.field)
      when nil, "title", "link"       then [note]
      when "path", "parent", "status" then up(note)
      else                                 [] of Int64
      end
    end

    # `note` and every note above it.
    private def up(note : Int64) : Array(Int64)
      found = [note]
      while above = @host.parent(found.last)
        found << above
      end
      found
    end

    private def forget_writes! : Nil
      @renamed.clear
      @written.clear
      @under_rest.clear
      @writes = 0_i64
    end

    private def wrote(note : Int64, line : Int32) : Nil
      @writes += 1
      @written[note] = {line, @writes}
    end

    # Every write after the first `since` was made under the call on the
    # rest at `line`.
    private def wrote_since(since : Int64, line : Int32) : Nil
      return if since == @writes
      while (last = @under_rest.last?) && last[0] > since
        @under_rest.pop
      end
      @under_rest << {since + 1, @writes, line}
    end

    # The line a read of `note` waits on, or nil when no step before it
    # writes the note.
    private def written_line(note : Int64) : Int32?
      marked_line(@written, note)
    end

    private def marked_line(marks : Hash(Int64, {Int32, Int64}), note : Int64) : Int32?
      line, write = marks[note]? || return nil
      under = @under_rest.bsearch { |range| range[1] >= write }
      under && under[0] <= write ? under[2] : line
    end
  end
end
