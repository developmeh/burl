module Burl
  class WriteQueue
    # **Undo and redo never wait** (plan 2623 slice 6). Undo of a gesture
    # still waiting here appends a `cancel` for each of its entries
    # (`#cancel!`), which landing skips, and the window shows it undone at
    # once: the waiting notes, renames and places are read again from the
    # file, which honours every cancel in it. Redo appends the same
    # entries again under new seqs (`#append_again!`). Undo of a change
    # that landed runs its steps against the notebook, and a step the
    # lock refuses comes here inside `#group`, so the undo lands whole.

    # The group `#group` stamps on every entry appended inside it.
    @group : String? = nil
    @groups = 0

    # Appends `block`'s entries as one group: they count as one change,
    # and land in one write window, or not at all.
    def group(&)
      outer = @group
      @groups += 1
      @group = outer || "g#{@next_seq}-#{@groups}"
      begin
        yield
      ensure
        @group = outer
      end
    end

    # The entries waiting for note `stable_id`, past the mark and not
    # cancelled, oldest first.
    def entries_of(stable_id : String) : Array(Line)
      waiting_lines.select { |line| line.note == stable_id && line.kind != "cancel" }
    end

    # The waiting entries among `seqs`, oldest first. An entry that landed
    # or was cancelled is not among them.
    def entries_at(seqs : Array(Int64)) : Array(Line)
      wanted = seqs.to_set
      waiting_lines.select { |line| wanted.includes?(line.seq) && line.kind != "cancel" }
    end

    # Cancels the entries `seqs`: none of them lands, and what the window
    # shows no longer has them.
    def cancel!(seqs : Array(Int64)) : Nil
      return if seqs.empty?
      lines = WriteQueue.read(@path).lines
      notes = lines.to_h { |line| {line.seq, line.note} }
      seqs.each do |seq|
        note = notes[seq]? || next
        append!("cancel", note, nil, "{}", cancel: seq)
      end
      retrack!
    end

    # Appends `lines` again, as they were, under new seqs, in one group if
    # they came in one, and answers the new seqs.
    def append_again!(lines : Array(Line)) : Array(Int64)
      again = ->(line : Line) do
        append!(line.kind, line.note, line.base, line.change, line.from_parent, line.from_sort_key)
      end
      return lines.map { |line| again.call(line) } unless lines.any?(&.group)
      seqs = [] of Int64
      group { lines.each { |line| seqs << again.call(line) } }
      seqs
    end

    # The file's entries past the mark, less the cancelled ones.
    private def waiting_lines : Array(Line)
      return [] of Line unless File.exists?(@path)
      at = mark
      lines = WriteQueue.read(@path).lines
      cancelled = lines.compact_map(&.cancel).to_set
      lines.select { |line| line.seq > at && !cancelled.includes?(line.seq) }
    end
  end
end
