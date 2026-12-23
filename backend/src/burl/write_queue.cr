require "json"

module Burl
  # The window's write queue (ADR-0074, plan 2623): a file beside the
  # notebook that keeps the window's note writes while another process
  # holds the write lock, until the window can add them to the notebook.
  #
  # The file is JSON lines. The first line is a header, and every other
  # line is one entry: a `write_log` row of log format 1 (ADR-0070
  # section 1), byte for byte in `base` and `change`, plus `group` and
  # `cancel`. So an entry lands through the writers that replay the log
  # (`Notes#land_queued!`), merges three ways in the same place, and sends
  # a clash to the same write-conflict queue.
  #
  # **Landing once** needs a mark the notebook commits with each entry,
  # and the mark is a copy-local `file_settings` key, `queue_applied.<queue
  # id>` (ADR-0074 section 3), so there is no format change. An entry at
  # or below the mark has landed. The file is deleted when every entry
  # has, then the key: a key with no file is harmless, and a file whose
  # entries are all at or below its key is deleted unread.
  #
  # Only burl-ui attaches a queue to its database (`.attach`), and only
  # for its own notebook. Nothing else ever queues.
  class WriteQueue
    # The file's format: the header and the entries' keys and kinds. A new
    # entry kind, such as a record kind under ADR-0069 R1, is a new number.
    FORMAT = 1

    # `burl.burl-queue` beside `burl.burl`, as SQLite's `burl.burl-wal`.
    SUFFIX = "-queue"

    # The mark's key, before the queue id (ADR-0074 section 3).
    KEY_PREFIX = FileSettings::QUEUE_APPLIED_PREFIX

    # The kinds format 1 carries: write log format 1's six, and `cancel`.
    KINDS = WriteLog::KINDS + %w[cancel action aside]

    # The queue file is not one this build may land: a format it does not
    # know, a notebook other than the one at its path, or a line in the
    # middle that is not an entry. It is left in place.
    class Unusable < Exception
      # Which of the three it is, for the footer line that names it
      # (REVIEW 2694 item 2).
      enum Why
        Newer
        OtherNotebook
        Unreadable
      end

      getter why : Why

      def initialize(message : String, @why : Why = Why::Unreadable)
        super(message)
      end
    end

    # The file is held by another window (its `flock`), so this one does
    # not queue.
    class Taken < Exception
    end

    struct Header
      include JSON::Serializable

      getter burl_queue : Int32
      getter queue : String
      getter notebook : String
      getter created : String
      getter writer : String

      def initialize(@burl_queue, @queue, @notebook, @created, @writer)
      end
    end

    # One entry. The first ten keys are `write_log`'s columns.
    struct Line
      include JSON::Serializable

      getter seq : Int64
      getter at : String
      getter note : String
      getter kind : String
      getter base : String?
      getter change : String
      getter from_parent : String?
      getter from_sort_key : String?
      getter by : String?
      getter writer : String
      # Entries of one gesture share a group, and land in one transaction.
      @[JSON::Field(emit_null: false)]
      getter group : String?
      # A `cancel` entry's target: the `seq` of an entry that never lands.
      @[JSON::Field(emit_null: false)]
      getter cancel : Int64?
      # When an action that was set aside or taken up again was clicked: the
      # `seq` it had first (`write_queue_aside.cr`).
      @[JSON::Field(emit_null: false)]
      getter clicked : Int64?

      def initialize(@seq, @at, @note, @kind, @base, @change, @from_parent, @from_sort_key,
                     @by, @writer, @group = nil, @cancel = nil, @clicked = nil)
      end

      # The entry as the write log's replay writers take it.
      def entry : WriteLog::Entry
        WriteLog::Entry.new(seq, at, note, kind, base, change, by, from_parent)
      end
    end

    # What `.read` found in a queue file.
    record Contents, header : Header, lines : Array(Line)

    # What `#land!` did: how many entries landed, whether the file is gone,
    # and the entries it set aside (ADR-0074 section 3, REVIEW 2694 item
    # 1). `stuck` is set only when the window could not keep a set-aside
    # entry anywhere: that entry stays, with every entry after it.
    # `not_moved` is the moves the notebook did not take, which count as
    # landed (`NotMoved`, REVIEW 2768).
    #
    # `action` is an action the landing stopped before (plan 2623 slice 5a):
    # the window runs it, `#start_action!` first, and lands on after it.
    # `skipped_actions` are the actions an open's landing did not run.
    record Landed, landed : Int32, emptied : Bool, set_aside : Array(Line) = [] of Line,
      stuck : Line? = nil, not_moved : Array(NotMoved) = [] of NotMoved,
      action : Line? = nil, skipped_actions : Array(Line) = [] of Line

    # Where the window keeps the entries `#land!` sets aside: burl-ui's
    # recovered folder. Answers false when it could not write them, and
    # then they stay in the queue.
    alias Keeper = Proc(Array(Line), Bool)

    # The kinds that need their note to exist. Set aside with the `create`
    # they depended on, so no change disappears without a word.
    DEPENDENT = %w[rename move delete restore]

    # The queues attached to databases, by the database's `object_id`.
    @@attached = {} of UInt64 => WriteQueue

    # Attaches a queue to `session`, the database opened on `notebook`.
    # A queue file already there (one a crash or a close left) is taken
    # over when it is this notebook's, and its entries wait to land.
    # Raises `Taken` when another window holds the file.
    def self.attach(session : DB::Database, notebook : String) : WriteQueue
      queue = new(session, notebook)
      @@attached[session.object_id] = queue
      queue
    end

    # The queue attached to `session`, or nil.
    def self.for(session : DB::Database | DB::Connection) : WriteQueue?
      session.is_a?(DB::Database) ? @@attached[session.object_id]? : nil
    end

    # Detaches `session`'s queue and lets go of its file, which stays.
    def self.detach(session : DB::Database) : Nil
      @@attached.delete(session.object_id).try(&.release)
    end

    # Must a write on `session` wait behind the queue? Yes while entries
    # wait or the queue is held, except inside the queue's own landing or an
    # action it started.
    def self.ahead?(session : DB::Database | DB::Connection) : Bool
      return false if @@attached.empty?
      queue = self.for(session) || return false
      (queue.held? || queue.waiting?) && !queue.landing? && !queue.acting?
    end

    # Is `refused` the lock, rather than anything else a write can meet?
    # Another process's `BEGIN IMMEDIATE` (`SQLITE_BUSY`, `SQLITE_LOCKED`),
    # a file opened held (`HeldElsewhereRefused` itself, never its damaged
    # or unwritable subclasses), or this queue's own wait.
    def self.lock?(refused : Exception) : Bool
      case refused
      when QueueAhead           then true
      when NoFileHeldError      then false
      when WriteRefused         then {5, 6}.includes?(refused.code & 0xff)
      when HeldElsewhereRefused then refused.class == HeldElsewhereRefused
      else                           false
      end
    end

    # The queue file beside `notebook`.
    def self.path_for(notebook : String) : String
      "#{notebook}#{SUFFIX}"
    end

    # Reads the queue file at `path`. A last line with no newline, or one
    # that is not JSON, is a torn append and is dropped; any other line
    # that is not an entry, or a header this build cannot land, raises
    # `Unusable`.
    def self.read(path : String) : Contents
      text = File.read(path)
      rows = text.split('\n')
      # After the last newline: "" when the last append finished, and
      # otherwise the part of a line a crash cut off. Dropped either way.
      rows.pop
      raise Unusable.new("#{path} has no header") if rows.empty?
      header = parse(Header, rows.shift, path)
      unless header.burl_queue == FORMAT
        raise Unusable.new("#{path} is queue format #{header.burl_queue}; this burl reads #{FORMAT}", Unusable::Why::Newer)
      end
      lines = rows.map { |row| parse(Line, row, path) }
      lines.each do |line|
        raise Unusable.new("#{path} holds a #{line.kind.inspect} entry", Unusable::Why::Newer) unless KINDS.includes?(line.kind)
      end
      Contents.new(header, lines)
    end

    private def self.parse(type : T.class, row : String, path : String) : T forall T
      T.from_json(row)
    rescue ex : JSON::ParseException
      raise Unusable.new("#{path}: a line that is not a queue entry: #{ex.message}")
    end

    getter path : String
    getter notebook : String

    # The queue's id: the file's header names it, and the mark's key
    # carries it. Minted when the file is first written, never at attach:
    # a window attaches a queue to every notebook it opens, and an id
    # minted there, for a file that may never exist, is taken from the
    # stream the render harness seeds (`BURL_STABLE_ID_SEED`) and moves
    # the id of every note made after it.
    @queue_id : String? = nil

    def queue_id : String
      @queue_id ||= Notes.new_stable_id
    end

    @session : DB::Database
    @file : File? = nil
    @next_seq : Int64 = 1_i64
    # Entries appended and not yet known to have landed.
    @waiting : Int32 = 0
    # The changes a person made among them, one key each (`.change_key`):
    # what `#changes_waiting` counts.
    @changes = Set(String).new
    @landing = false
    @holds = 0
    # Notes whose `create` `#land!` set aside, so the renames, moves and
    # deletes of them that follow are set aside too. Rebuilt at each
    # `#land!` from the file, so a reopen after a crash remembers them.
    @set_aside_notes = Set(String).new
    # The notes this queue made, so a waiting save of one lands as its whole
    # text (`Notes#land_queued!`'s `made`, slice 2b).
    @made_notes = Set(String).new
    # Renames of notes that are not there, waiting for a later save to
    # bring the note back under that title (`Notes#land_queued!`). In
    # memory, as above.
    @titles = {} of String => String

    private def initialize(@session : DB::Database, @notebook : String)
      @path = WriteQueue.path_for(@notebook)
      take_over_file! if File.exists?(@path)
    end

    # The entries a close, a crash or a kill left.
    private def take_over_file! : Nil
      take_file!
      contents = WriteQueue.read(@path)
      check_notebook!(contents.header)
      @queue_id = contents.header.queue
      @next_seq = (contents.lines.max_of?(&.seq) || 0_i64) + 1
      recount!(contents.lines)
      track_file!(contents.lines)
      @left_aside = aside?
    rescue ex
      # Not this window's to queue in, so not its lock to keep.
      release
      raise ex
    end

    # Makes every write wait from now until `#release!`, though nothing else
    # stops it: for a recipe's list being worked out off the window (note
    # 2897 unit 4). Each run holds for itself, so they are counted.
    def hold! : Nil
      @holds += 1
    end

    def release! : Nil
      @holds -= 1 if @holds > 0
    end

    def held? : Bool
      @holds > 0
    end

    # Do entries wait to land?
    def waiting? : Bool
      @waiting > 0 || @left_aside
    end

    # How many entries wait, for the drain's span (slice 3).
    def waiting_entries : Int32
      @waiting
    end

    # How many changes a person made wait (plan 2623 slice 3, frame q2-2):
    # a note's typing once however many saves it took, a gesture's entries
    # (one group) once, and every other entry once. A cancel is
    # bookkeeping, not a change.
    def changes_waiting : Int32
      @changes.size
    end

    # The change `line` is part of, or nil for a cancel.
    def self.change_key(line : Line) : String?
      case line.kind
      when "cancel" then nil
      when "save"   then "save #{line.note}"
      when "action" then "#{ACTION_KEY}#{line.seq}"
      else               line.group.try { |group| "group #{group}" } || "entry #{line.seq}"
      end
    end

    # `@waiting` and `@changes` from the file's lines past the mark.
    private def recount!(lines : Array(Line)) : Nil
      at = mark
      cancelled = lines.compact_map(&.cancel).to_set
      track_asides!(lines)
      past = lines.select { |line| line.seq > at && !out_of_the_way?(line, cancelled) }
      @waiting = past.size
      # A cancelled entry is no change a person still has waiting (slice 6).
      @changes = past.reject { |line| cancelled.includes?(line.seq) }.compact_map { |line| WriteQueue.change_key(line) }.to_set
    end

    # Is this queue landing its entries right now?
    def landing? : Bool
      @landing
    end

    # `block`'s writes are refused by a held lock, as they are with no queue
    # attached, and none becomes an entry (plan 2623 slice 5b, R7): for a
    # scheduled run, which keeps its place and finishes once the lock frees.
    # This fiber's alone, as `WriteTransaction.with_busy_timeout` is: the
    # serve host writes from another, and its write is still queued.
    def refusing(&)
      outer, @refusing = @refusing, Fiber.current
      begin
        yield
      ensure
        @refusing = outer
      end
    end

    @refusing : Fiber? = nil

    # Is this fiber inside `#refusing`?
    def refusing? : Bool
      @refusing.same?(Fiber.current)
    end

    # The mark's key in `file_settings`.
    def key : String
      "#{KEY_PREFIX}#{queue_id}"
    end

    # The last entry appended, landed or not; 0 for none.
    def last_seq : Int64
      @next_seq - 1
    end

    # The last entry that landed, read off the notebook. Nothing has
    # landed from a queue with no id yet, which has never had a file.
    def mark : Int64
      return 0_i64 unless @queue_id
      FileSettings.value_on(@session, key).try(&.to_i64?) || 0_i64
    end

    # Appends one entry and answers its `seq`. One `write` of one line,
    # flushed to the kernel, so a crash of burl alone loses nothing. The
    # `fsync` runs off the frame, on a descriptor `#take_sync` hands out.
    def append!(kind : String, note : String, base : String?, change : String,
                from_parent : String? = nil, from_sort_key : String? = nil,
                group : String? = nil, cancel : Int64? = nil, clicked : Int64? = nil) : Int64
      raise ArgumentError.new("#{kind.inspect} is not a queue entry kind") unless KINDS.includes?(kind)
      waiting = kind == "save" ? waiting_note(note) : nil
      base, change = waiting_save(change) if waiting
      superseded = waiting.try(&.save_seq)
      file = open_for_append!
      seq = @next_seq
      line = Line.new(seq, Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ"), note, kind, base, change,
        from_parent, from_sort_key, NoteLog.by, VERSION, group || @group, cancel, clicked)
      file.print(line.to_json, '\n')
      file.flush
      @unsynced = true
      @next_seq += 1
      @waiting += 1
      WriteQueue.change_key(line).try { |key| @changes << key }
      remember_move_titles!(note, change) if kind == "move"
      track!(line)
      # A waiting note's text lands whole, so only its newest save does.
      append!("cancel", note, nil, "{}", cancel: superseded) if superseded
      seq
    end

    # Lands every waiting entry, in order, each group in one write window
    # with the mark (`Notes#land_queued!`), and a waiting note's `create`
    # through its text in one too (`#windows`). The lock stops it, and
    # `WriteRefused` reports that to the caller as it would for any write.
    # When every entry has landed, the file goes, then the key.
    #
    # **A batch a writer refuses is set aside, and the rest go on**
    # (REVIEW 2694 item 1, option B). `keep` writes it where the person can
    # find it, and only then does the mark move past it. So does a later
    # rename, move, delete or restore of a note whose `create` was set
    # aside, which would otherwise be dropped. A rename of a note that is
    # simply not there names the note a later save to it brings back; with
    # no such save it is set aside too. If `keep` cannot write, landing
    # stops at that batch, which waits with everything after it.
    #
    # `deadline`, on `Time.instant`'s clock, is the frame's budget: past
    # it, landing pauses before the next batch, and the next call goes
    # on from the mark (ADR-0074 section 3, about 8 ms a frame). It does
    # not pause between a waiting note's `create` and its last entry, so
    # the note never arrives without the text the window shows in it.
    #
    # Afterward, a waiting note that landed or left is no longer one
    # (`#take_settled!`), whether landing finished or not.
    #
    # **An action stops it** (plan 2623 slice 5a, ADR-0074 section 4): the
    # edits before it land, and it is answered (`Landed#action`) for the
    # window to run; nothing after it lands until `#start_action!` moves
    # the mark past it. One up to `skip_through`, the last entry a close left,
    # is not run: the mark moves past it and it is named
    # (`Landed#skipped_actions`, section 5).
    def land!(notes : Notes, keep : Keeper = ->(_lines : Array(Line)) { false },
              deadline : Time::Instant? = nil, skip_through : Int64 = 0_i64) : Landed
      result = land_batches!(notes, keep, deadline, skip_through)
      @skipped.sort_by! { |line| WriteQueue.clicked(line) }
      @skipped = [] of Line
      forget_left_aside!(skip_through)
      result
    ensure
      settle_waiting!
    end

    # Actions passed over and not yet answered: a landing the lock stopped
    # after one raises, and the next answers it.
    @skipped = [] of Line

    private def land_batches!(notes : Notes, keep : Keeper, deadline : Time::Instant?, skip_through : Int64) : Landed
      return Landed.new(0, true) unless File.exists?(@path)
      contents = WriteQueue.read(@path)
      check_notebook!(contents.header)
      cancelled = contents.lines.compact_map(&.cancel).to_set
      landed = 0
      aside, skipped = [] of Line, @skipped
      skip_left_aside!(skipped, skip_through)
      paused = false
      landed_any = false
      through = 0_i64
      @not_moved.clear
      remember_set_aside!(notes, contents.lines)
      @landing = true
      begin
        pending = windows(contents.lines)
        while window = pending.shift?
          batch = window.flatten
          next if batch.last.seq <= mark
          # Past the frame's budget, with at least one batch landed: the rest
          # wait for the next call. Asked before a batch, never after the
          # last, so a queue that fits empties in this call, and never
          # inside a waiting note's run (`#waiting_through`).
          if deadline && landed_any && batch.first.seq > through && Time.instant >= deadline
            paused = true
            break
          end
          if action = batch.find { |line| line.kind == "action" && !cancelled.includes?(line.seq) }
            return stopped_at!(contents, landed, aside, action, skipped) if action.seq > skip_through
            skipped << action unless skipped.any?(&.seq.==(action.seq))
          end
          landed_any = true
          through = waiting_through(batch, contents.lines, through)
          live = batch.reject { |line| line.kind.in?("cancel", "action", "aside") || cancelled.includes?(line.seq) }
          orphans, live = live.partition { |line| DEPENDENT.includes?(line.kind) && @set_aside_notes.includes?(line.note) }
          unless orphans.empty? || keep.call(orphans)
            return stuck!(contents, landed, aside, orphans.first, skipped)
          end
          aside.concat(orphans)
          unapplied = [] of WriteLog::Entry
          # A batch the notebook refuses rolls back, and its moves with it.
          batch_not_moved = @not_moved.dup
          begin
            landed += notes.land_queued!(live.map(&.entry), key, batch.last.seq, @titles, unapplied, @made_notes,
              batch_not_moved)
            @not_moved = batch_not_moved
          rescue ex : ReadOnly::Refused | JSON::ParseException | TypeCastError
            # A waiting note's window the notebook refuses lands batch by
            # batch instead, so only what is refused is set aside.
            if window.size > 1
              pending = split(window, orphans) + pending
              next
            end
            next if set_aside_window!(notes, keep, live, aside, batch.last.seq)
            return stuck!(contents, landed, aside, live.first, skipped)
          end
          unapplied.each do |entry|
            @titles[entry.note] = String.from_json(entry.change) if entry.kind == "rename"
          end
        end
        return paused_at!(contents, landed, aside, skipped) if paused
        unkept = set_aside_renames!(contents, keep, aside)
        return stuck!(contents, landed, aside, unkept, skipped) if unkept
      ensure
        @landing = false
      end
      landed_all!(contents, landed, aside, skipped, skip_through)
    end

    # A landing the frame's budget paused: the rest wait for the next call.
    private def paused_at!(contents : Contents, landed : Int32, aside : Array(Line), skipped : Array(Line)) : Landed
      recount!(contents.lines)
      Landed.new(landed, false, aside, not_moved: titled(@not_moved.values), skipped_actions: skipped)
    end

    # A landing stopped before `action`, which the window runs (slice 5a).
    private def stopped_at!(contents : Contents, landed : Int32, aside : Array(Line), action : Line, skipped : Array(Line)) : Landed
      recount!(contents.lines)
      Landed.new(landed, false, aside, not_moved: titled(@not_moved.values), action: action, skipped_actions: skipped)
    end

    # Every entry landed or was set aside: the file goes, and what this
    # landing remembered with it. Actions set aside keep the file.
    private def landed_all!(contents : Contents, landed : Int32, aside : Array(Line), skipped : Array(Line), skip_through : Int64) : Landed
      unmoved = titled(@not_moved.values)
      @asides.all? { |line| line.seq <= skip_through } ? empty! : recount!(contents.lines)
      @set_aside_notes.clear
      @made_notes.clear
      @move_titles.clear
      Landed.new(landed, true, aside, not_moved: unmoved, skipped_actions: skipped)
    end

    # A rename no later save took, of a note that is not there, set aside
    # through `keep`. Answers the first such rename when `keep` could not
    # write them, which then wait.
    private def set_aside_renames!(contents : Contents, keep : Keeper, aside : Array(Line)) : Line?
      return nil if @titles.empty?
      renames = contents.lines.select { |line| line.kind == "rename" && @titles[line.note]? == String.from_json(line.change) }
      return renames.first unless renames.empty? || keep.call(renames)
      aside.concat(renames)
      @titles.clear
      nil
    end

    # Sets aside a window the notebook refused, through `keep`, and moves
    # the mark past it. False when `keep` could not write it.
    private def set_aside_window!(notes : Notes, keep : Keeper, live : Array(Line), aside : Array(Line), seq : Int64) : Bool
      return false unless keep.call(live)
      aside.concat(live)
      live.each { |line| @set_aside_notes << line.note if line.kind == "create" }
      notes.land_queued!([] of WriteLog::Entry, key, seq)
      true
    end

    # The window could not keep `line` anywhere: it waits, with every
    # entry after it.
    private def stuck!(contents : Contents, landed : Int32, aside : Array(Line), line : Line, skipped : Array(Line)) : Landed
      recount!(contents.lines)
      Landed.new(landed, false, aside, line, titled(@not_moved.values), skipped_actions: skipped)
    end

    # Lets go of the file, which stays for the next open.
    def release : Nil
      @file.try(&.close)
      @file = nil
    end

    # A `create` already past the mark whose note this notebook never had
    # was set aside, by this window or by one a crash ended: its renames,
    # moves and deletes still in the file are set aside with it.
    private def remember_set_aside!(notes : Notes, entries : Array(Line)) : Nil
      at = mark
      entries.each do |line|
        next unless line.kind == "create" && line.seq <= at
        next if NoteLog.any?(notes.session, line.note)
        @set_aside_notes << line.note
      end
    end

    # Consecutive entries of one group form one batch; every other entry
    # is a batch of its own.
    private def batches(lines : Array(Line)) : Array(Array(Line))
      batches = [] of Array(Line)
      lines.each do |line|
        last = batches.last?
        if last && (group = line.group) && last.last.group == group
          last << line
        else
          batches << [line]
        end
      end
      batches
    end

    # Every entry landed: the file goes first, then the key, in a window
    # of its own, so a crash between the two leaves only a harmless key.
    private def empty! : Nil
      release
      File.delete?(@path)
      @waiting = 0
      @changes.clear
      @asides.clear
      @next_seq = 1_i64
      @queue_id = nil
      @landing = true
      begin
        # Every queue key, not only this queue's: one window queues for a
        # notebook, so any other is a key an earlier deletion was refused
        # for, and goes now.
        WriteTransaction.open(@session) do |conn|
          Merkle.new(conn).update_root! if FileSettings.delete_prefix_on!(conn, KEY_PREFIX) > 0
        end
      rescue SQLite3::Exception
        # The lock again. The keys are harmless without their file, and
        # the next queue that empties removes them.
      ensure
        @landing = false
      end
    end

    private def open_for_append! : File
      if file = @file
        return file
      end
      fresh = !File.exists?(@path)
      take_file!
      file = @file.not_nil!
      if fresh || file.size == 0
        header = Header.new(FORMAT, queue_id, notebook_id, Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ"), "burl #{VERSION}")
        file.print(header.to_json, '\n')
        file.flush
      end
      file
    end

    # Opens the file to append and takes its `flock`, or raises `Taken`.
    private def take_file! : Nil
      return if @file
      file = File.open(@path, "a")
      begin
        file.flock_exclusive(blocking: false)
      rescue ex : IO::Error
        file.close
        raise Taken.new("another burl window holds #{@path}")
      end
      @file = file
    end

    private def check_notebook!(header : Header) : Nil
      return if header.notebook == notebook_id
      raise Unusable.new("#{@path} was made for notebook #{header.notebook}, not #{notebook_id}", Unusable::Why::OtherNotebook)
    end

    private def notebook_id : String
      Identity::Link.notebook_of(@session) || ""
    end
  end
end

require "./write_queue_waiting"
require "./write_queue_not_moved"
require "./write_queue_sync"
require "./write_queue_undo"
require "./write_queue_action"
require "./write_queue_aside"
