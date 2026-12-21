module Burl
  class WriteQueue
    # **A note made while the lock is held shows at once** (plan 2623
    # slice 2b, Q6: "a waiting change shows as made in the tree and the
    # note where it was made").
    #
    # The queue keeps every note whose `create` waits in the file, as it
    # would be once its entries land: its title after a waiting rename, its
    # place after a waiting move, in Deleted after a waiting delete, and its
    # text after a waiting save. `Notes` lists these beside the notebook's
    # own (`Notes#find`, `#all`, `#children` and the rest), under an id of
    # their own, so the window draws, opens and edits one as any other.
    # Every write to one is refused by the queue's wait (`QueueAhead`) and
    # becomes an entry, since a waiting note means a waiting queue.
    #
    # **The ids** are below `PROVISIONAL_BELOW`, so no id the notebook
    # gives (a rowid, from 1 up) and no sentinel is ever one: -1 is
    # `BurlRecipe`'s "no note" (`recipe/vocabulary.cr`), and -1001 to
    # -1003 are the recipe language's own verbs (RL8 4b1). The spec
    # `write_queue_waiting_spec.cr` pins both.
    #
    # **Ids are minted from a counter, never from the stable-id stream**,
    # so a waiting note moves no id the render harness seeds
    # (`BURL_STABLE_ID_SEED`).
    PROVISIONAL_BELOW = -1_000_000_i64

    # The Deleted section's row while a waiting note is deleted in a
    # notebook that has no section yet: the delete's landing makes the
    # section. The first id below the floor, which no waiting note takes,
    # and no entry can name: it has no waiting `stable_id`.
    WAITING_SECTION_ID = PROVISIONAL_BELOW - 1

    # Is `id` a waiting note's?
    def self.provisional?(id : Int64) : Bool
      id < PROVISIONAL_BELOW
    end

    # One note whose `create` waits, as its waiting entries leave it.
    class Waiting
      getter id : Int64
      getter stable_id : String
      # The `create`'s `seq`, so a create the mark passed is known landed
      # or set aside.
      getter create_seq : Int64
      getter made_at : String
      property title : String
      property format : String
      property icon : String?
      property extension : String?
      # The parent's `stable_id`, nil for the top of the tree.
      property parent : String?
      property sort_key : String
      property lines : Array(String)
      property? deleted : Bool = false
      # The newest waiting save of its text, which a newer one cancels.
      property save_seq : Int64? = nil

      def initialize(@id, @stable_id, @create_seq, @made_at, made : WriteLog::Created)
        @title = made.title
        @format = made.format
        @icon = made.icon
        @extension = made.extension
        @parent = made.parent
        @sort_key = made.sort_key || ""
        @lines = made.lines
      end
    end

    # Where a waiting move, delete or restore puts a note of the
    # notebook's: under `parent` (a `stable_id`, nil for the top) at
    # `sort_key`, or in Deleted, where it keeps its own sort key.
    record Placement, seq : Int64, parent : String?, sort_key : String?, deleted : Bool

    # What the window learns after a landing: the waiting notes that are
    # now in the notebook, by their waiting id with their `stable_id`, and
    # those that left without landing (set aside).
    record Settled, arrived : Hash(Int64, String), dropped : Array(Int64)

    @waiting_notes = {} of String => Waiting
    @waiting_ids = {} of Int64 => String
    @next_provisional : Int64 = WAITING_SECTION_ID
    @arrived = {} of Int64 => String
    @dropped = [] of Int64
    # Waiting renames of any note, by `stable_id`: the entry's `seq` and the
    # title, so a note of the notebook's shows its new title at once too
    # (`Notes#rows`), until the rename lands.
    @renamed = {} of String => {Int64, String}
    # Waiting moves, deletes and restores of notes of the notebook's, by
    # `stable_id`: each shows at once too (`Notes#rows`), until it lands
    # (Q6; the coordinator, 2026-12-20). One that does not land leaves
    # here with the mark, and the note shows where the notebook has it.
    @placed = {} of String => Placement
    # Every waiting id minted, by `stable_id`, kept when its note stops
    # waiting so an undone `create` redone shows under the same id.
    @minted = {} of String => Int64

    # The waiting note `stable_id` names, or nil.
    def waiting_note(stable_id : String) : Waiting?
      @waiting_notes[stable_id]?
    end

    # The waiting id of the note `stable_id` names, or nil.
    def provisional_id(stable_id : String) : Int64?
      @waiting_notes[stable_id]?.try(&.id)
    end

    # The `stable_id` of the waiting note `id`, or nil.
    def provisional_stable(id : Int64) : String?
      @waiting_ids[id]?
    end

    # The waiting title of note `stable_id`, or nil.
    def renamed_title(stable_id : String) : String?
      @renamed[stable_id]?.try(&.[1])
    end

    # Where a waiting move, delete or restore puts note `stable_id`, or nil.
    def placement(stable_id : String) : Placement?
      @placed[stable_id]?
    end

    # The notes of the notebook's that a waiting move, delete or restore
    # puts somewhere else, by `stable_id`.
    def placed_stable_ids : Array(String)
      @placed.keys
    end

    # Does a waiting rename, move, delete or restore change how a note of
    # the notebook's shows?
    def changing? : Bool
      !@renamed.empty? || !@placed.empty?
    end

    # Every waiting note, oldest first.
    def waiting_notes : Array(Waiting)
      @waiting_notes.values
    end

    # What landed or left since the window last asked, once.
    def take_settled! : Settled
      settled = Settled.new(@arrived, @dropped)
      @arrived = {} of Int64 => String
      @dropped = [] of Int64
      settled
    end

    # What the window shows, read again from the file, and the count with
    # it: after a cancel (slice 6), which takes back what `#track!` added.
    private def retrack! : Nil
      lines = WriteQueue.read(@path).lines
      @waiting_notes.clear
      @waiting_ids.clear
      @renamed.clear
      @placed.clear
      track_file!(lines)
      recount!(lines)
    end

    # Builds the waiting notes from the file's entries past the mark, at
    # attach: a reopen after a crash shows them again.
    private def track_file!(lines : Array(Line)) : Nil
      at = mark
      cancelled = lines.compact_map(&.cancel).to_set
      lines.each do |line|
        next if line.seq <= at || cancelled.includes?(line.seq)
        track!(line)
      end
    end

    # One entry, on the waiting note it is about. A `create` of a note the
    # notebook already has is one a crash cut off after it landed.
    private def track!(line : Line) : Nil
      if line.kind == "create"
        return if @waiting_notes.has_key?(line.note) || in_notebook?(line.note)
        made = WriteLog::Created.from_json(line.change)
        # The id it had, if a cancel took it out and a redo brings it back
        # (slice 6): the tree, the selection and an open editor name it so.
        id = @minted[line.note] ||= (@next_provisional -= 1)
        waiting = Waiting.new(id, line.note, line.seq, line.at, made)
        @waiting_notes[line.note] = waiting
        @waiting_ids[waiting.id] = line.note
        @made_notes << line.note
        return
      end
      @renamed[line.note] = {line.seq, String.from_json(line.change)} if line.kind == "rename"
      track_placement!(line) unless @waiting_notes.has_key?(line.note)
      waiting = @waiting_notes[line.note]? || return
      case line.kind
      when "rename" then waiting.title = String.from_json(line.change)
      when "save"
        waiting.lines = Array({String?, String}).from_json(line.change).map(&.[1])
        waiting.save_seq = line.seq
      when "move", "restore"
        placed = WriteLog::Placed.from_json(line.change)
        waiting.parent = placed.parent
        waiting.sort_key = placed.sort_key
        waiting.deleted = false
      when "delete" then waiting.deleted = true
      end
    rescue JSON::ParseException | TypeCastError
      # An entry whose change does not read changes nothing shown; landing
      # sets it aside.
    end

    # A move, delete or restore of a note of the notebook's, as it will
    # place the note once it lands.
    private def track_placement!(line : Line) : Nil
      case line.kind
      when "move", "restore"
        placed = WriteLog::Placed.from_json(line.change)
        @placed[line.note] = Placement.new(line.seq, placed.parent, placed.sort_key, false)
      when "delete"
        @placed[line.note] = Placement.new(line.seq, nil, nil, true)
      end
    end

    # A save of a waiting note's text: its writer had no lines of the
    # notebook's to read, so it carries no base and no line ids, and lands
    # as the note's whole text (`Notes#land_queued!`'s `made`). Answers the
    # base and the change to append.
    private def waiting_save(change : String) : {String, String}
      lines = Array({String?, String}).from_json(change).map { |(_, text)| {nil.as(String?), text} }
      {WriteLog::UNKNOWN_BASE, lines.to_json}
    rescue JSON::ParseException | TypeCastError
      {WriteLog::UNKNOWN_BASE, change}
    end

    # After a landing: a waiting note the notebook now has has arrived, and
    # one the queue no longer holds (set aside, or the file gone) left.
    private def settle_waiting! : Nil
      gone = !File.exists?(@path)
      at = mark
      @renamed.reject! { |_, entry| gone || entry[0] <= at }
      @placed.reject! { |_, placed| gone || placed.seq <= at }
      return if @waiting_notes.empty?
      @waiting_notes.values.each do |waiting|
        if in_notebook?(waiting.stable_id)
          @arrived[waiting.id] = waiting.stable_id
        elsif gone || waiting.create_seq <= at
          @dropped << waiting.id
        else
          next
        end
        @waiting_notes.delete(waiting.stable_id)
        @waiting_ids.delete(waiting.id)
      end
    end

    # The seq landing must reach before the frame's budget may pause it:
    # `through`, or the last entry in `lines` of a waiting note whose
    # `create` is in `batch`. Paused between the two, the note would
    # arrive empty, and the window, which settles it then, would show it
    # empty until its text landed a probe later.
    private def waiting_through(batch : Array(Line), lines : Array(Line), through : Int64) : Int64
      made = batch.compact_map { |line| line.note if line.kind == "create" && @waiting_notes.has_key?(line.note) }
      return through if made.empty?
      lines.reduce(through) { |at, line| made.includes?(line.note) ? Math.max(at, line.seq) : at }
    end

    # The batches `#land!` lands, each in one write window (plan 2623
    # slice 4's named item): a waiting note's `create` through its last
    # entry in `lines`, with the entries of other notes between them kept in
    # order, or else one batch. A refusal or a kill between the two then
    # cannot leave the note in the notebook without its text.
    #
    # **An action ends a window** (plan 2623 slice 5a): it runs once the
    # entries before it landed, so a waiting note's run stops before it,
    # and what was typed after the click lands after the action.
    private def windows(lines : Array(Line)) : Array(Array(Array(Line)))
      all = batches(lines)
      windows = [] of Array(Array(Line))
      first = 0
      while first < all.size
        last = at = first
        stop = (first + 1...all.size).find { |i| all[i].any? { |line| line.kind == "action" } }
        while at <= last
          all[at].each do |line|
            next unless line.kind == "create" && @waiting_notes.has_key?(line.note)
            last = Math.max(last, all.rindex { |batch| batch.any? { |entry| entry.note == line.note } } || last)
            last = Math.min(last, stop - 1) if stop
          end
          at += 1
        end
        windows << all[first..last]
        first = last + 1
      end
      windows
    end

    # A refused window's batches, each a window of its own, less the
    # entries already set aside with a `create` they needed.
    private def split(window : Array(Array(Line)), orphans : Array(Line)) : Array(Array(Array(Line)))
      window.compact_map { |batch| (rest = batch - orphans).empty? ? nil : [rest] }
    end

    private def in_notebook?(stable_id : String) : Bool
      !@session.query_one?("SELECT 1 FROM notes WHERE stable_id = ?", stable_id, as: Int64).nil?
    end
  end
end
