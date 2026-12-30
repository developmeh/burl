require "burl-backend/burl"
require "burl-backend/burl/notes_file_save"
require "./given"
require "./held"
require "./save_base"

module Burl
  module Mount
    # One save of one note, from the bytes a file was left with (ADR-0078).
    # Saves run one at a time.
    class Saver
      # The most a saved file may hold.
      LIMIT = 4 * 1024 * 1024
      # And the most lines, since each becomes a row of the notebook.
      MAX_LINES = 100_000
      # How often a note that changes under a save is compared again.
      TRIES = 3

      enum Reason
        NotText
        TooLarge
        NoteGone
        ReadOnlyNote
        Busy
        NotWritable
        MovedOut
      end

      # Nothing was written to the notebook or its log.
      class Refusal < Exception
        getter reason : Reason

        def initialize(@reason : Reason)
          super(@reason.to_s)
        end
      end

      enum Outcome
        Saved
        Unchanged
        # In the write log, for the newer burl that upgraded the notebook.
        Kept
      end

      record Result, outcome : Outcome, waiting : Int32 = 0, restored : Int32 = 0,
        ticks_dropped : Int32 = 0, options_added : Int32 = 0, emptied : Bool = false

      # A save as the filesystem saw it. `at_open` is the version the file
      # held when it was opened for writing, nil when the open emptied it. A
      # nil writer is one whose process is not known.
      record Save, note : String, bytes : Bytes, at_open : String?,
        opener : Given::Owner?, writers : Array(Given::Owner?), program : String

      # The note as one try reads it.
      private record Found, id : Int64, markdown : Bool, hash : String?,
        lines : Array(SaveBase::Line)

      # What the log was given for a note, which its next save starts from.
      private record Logged, text : String, lines : Array(SaveBase::Line)

      @notes : Notes
      @logged = {} of String => Logged

      def initialize(@database : Database, @given : Given)
        @notes = Notes.new(@database.db, writer: nil)
        NoteLog.by = "mount:"
      end

      # One span a save, so how often a held lock turns one away can be read
      # against how many saves there were. It names no note and holds no text.
      def save(save : Save) : Result
        Trace.tracer.span("burl.mount.save", parent: Trace.parent) do |span|
          result = write(save, span)
          span.attributes["burl.mount.outcome"] = result.outcome.to_s.downcase
          result
        rescue ex : Refusal
          span.attributes["burl.mount.outcome"] = ex.reason.to_s.underscore
          raise ex
        end
      end

      private def write(save : Save, span : Burl::OTel::Span) : Result
        text = text_of(save.bytes)
        # A save that would leave the note empty changes nothing.
        return Result.new(Outcome::Unchanged, emptied: true) if text.blank?
        began = Time.instant
        by = NoteLog.by
        begin
          NoteLog.by = "mount:#{Saver.plain(save.program)}"
          TRIES.times do
            return attempt(save, text)
          rescue Notes::FileSaveStale
          end
          raise Refusal.new(Reason::Busy)
        rescue ex : WriteRefused | HeldElsewhereRefused
          note_wait(span, ex, Time.instant - began)
          raise ex
        ensure
          NoteLog.by = by
        end
      rescue WriteRefused | HeldElsewhereRefused
        raise Refusal.new(Reason::Busy)
      rescue ReadOnly::Refused
        raise Refusal.new(Reason::ReadOnlyNote)
      rescue DB::Error | SQLite3::Exception | NewerFileRefused | UnknownSchemaRefused | ReplacedRefused
        raise Refusal.new(Reason::NotWritable)
      end

      # How long a save waited on another writer's lock before it was turned
      # away. A busy save without it ran out of tries instead.
      private def note_wait(span : Burl::OTel::Span, ex : SQLite3::Exception, waited : Time::Span) : Nil
        return unless ex.is_a?(HeldElsewhereRefused) || (ex.code & 0xff) == Database::SQLITE_BUSY
        span.attributes["burl.mount.waited_ms"] = waited.total_milliseconds.to_i64.to_s
      end

      # A program's name as History may hold it: what it calls itself, made
      # plain and short. Nothing is decided by it.
      def self.plain(name : String) : String
        plain = String.build do |io|
          name.scrub.each_char do |char|
            io << char unless char.control? || UNPRINTED.matches?(char.to_s)
          end
        end
        while plain.bytesize > 15
          plain = plain[0...-1]
        end
        plain
      end

      UNPRINTED = /[\p{Cf}\p{Zl}\p{Zp}]/

      private def text_of(bytes : Bytes) : String
        raise Refusal.new(Reason::TooLarge) if bytes.size > LIMIT || bytes.count(10_u8) > MAX_LINES
        text = String.new(bytes)
        raise Refusal.new(Reason::NotText) if !text.valid_encoding? || bytes.includes?(0_u8)
        text
      end

      private def look(note : String) : Found
        row = @database.db.query_one?("SELECT id, format FROM notes WHERE stable_id = ?", note,
          as: {Int64, String})
        raise Refusal.new(Reason::NoteGone) unless row
        id, format = row
        # The hash first: a change between the two reads fails the check the
        # write makes against it.
        hash = @notes.merkle.hash_of(id)
        lines = @notes.blocks.of(id).map { |block| {block.stable_id, block.text} }
        Found.new(id, format == "markdown", hash, lines)
      end

      private def owners(save : Save) : Array(Given::Owner?)
        ([save.opener] + save.writers).uniq
      end

      private def readings(save : Save, found : Found) : Array(SaveBase::Reading)
        owners(save).map do |owner|
          next Given::Unknown.new.as(SaveBase::Reading) unless owner
          SaveBase.reading(@given.of(owner, save.note), ->(hash : String) { version(found.id, hash) })
        end
      end

      private def version(id : Int64, hash : String) : Array(SaveBase::Line)?
        @notes.blocks_at(id, hash).try(&.map { |block| {block.stable_id, block.text} })
      rescue Notes::BaseMismatch | Notes::BaseUnreadable
        nil
      end

      private def attempt(save : Save, text : String) : Result
        found = look(save.note)
        # Windows line ends would rewrite every line of a note that has none.
        text = text.gsub("\r\n", "\n") if found.lines.none? { |(_, line)| line.ends_with?('\r') }
        at_open = save.at_open.try { |hash| version(found.id, hash) }
        given = readings(save, found)
        # A version that is gone says nothing of what the writer started from.
        given << Given::Unknown.new if save.at_open && !at_open
        decision = SaveBase.choose(text, found.lines, at_open, given)
        read = decision.is_a?(SaveBase::Merge) ? decision.read : nil
        # Every new line is named before the write, so what the writer holds
        # and what the note gets name the same lines.
        saved = decision.lines.map { |(id, line)| {(id || Notes.new_stable_id).as(String?), line} }

        unchanged = saved.map(&.[1]) == found.lines.map(&.[1])
        if unchanged && !@logged.has_key?(save.note)
          recording(save) { record(save, found.hash, saved, text, found) }
          return Result.new(Outcome::Unchanged)
        end

        saved, kept, dropped = kept_entry(save.note, saved, read, found)
        if (logged = @logged[save.note]?) && logged.text == text
          return Result.new(Outcome::Kept, ticks_dropped: dropped)
        end

        base = case decision
               in SaveBase::Merge   then decision.base
               in SaveBase::Replace then found.lines
               in SaveBase::Card    then [] of SaveBase::Line
               end
        lines = read ? Held.keep_moves(saved, read, found.lines) : saved
        held = if found.markdown
                 Held.questions(lines, found.lines, read, -> { Notes.new_stable_id })
               else
                 Held::Result.new(lines, [] of Held::Waiting, 0)
               end
        cards = held.waiting.map { |w| Notes::FileCard.new(w.id, w.base, w.text) }

        begin
          merged = @notes.file_save(found.id, found.hash, held.lines, base,
            decision.is_a?(SaveBase::Card), cards, kept)
        rescue KeptInLog
          named = saved.compact_map { |(id, line)| id.try { |known| {known, line} } }
          @logged[save.note] = Logged.new(text, named)
          return Result.new(Outcome::Kept, ticks_dropped: dropped, options_added: held.options)
        end
        recording(save) do
          publish
          hash = @notes.merkle.hash_of(found.id)
          record(save, hash, saved, text, found, merged.body)
        end
        Result.new(Outcome::Saved, merged.conflicts + cards.size, held.restored,
          options_added: held.options)
      end

      # The note has the text by now, so a failure here is not a failed save.
      private def recording(save : Save, &) : Nil
        yield
      rescue IO::Error | File::Error | DB::Error | SQLite3::Exception
        owners(save).each { |owner| @given.forget(owner, save.note) if owner }
      end

      # The log's entry for this save, and the saved lines as it names them.
      # A save after one already in the log starts from that one, so no line
      # is added twice.
      private def kept_entry(note : String, saved : Array(Given::Line),
                             read : Array(SaveBase::Line)?, found : Found)
        base = read
        if logged = @logged[note]?
          texts = saved.map(&.[1])
          paired = SaveBase.pair(logged.lines.map(&.[1]), texts)
          saved = texts.map_with_index do |line, i|
            id = paired[i].try { |at| logged.lines[at][0] } || Notes.new_stable_id
            {id.as(String?), line}
          end
          base = logged.lines if read
        end
        change, dropped = saved, 0
        if found.markdown
          kept = Held.kept(saved, base, found.lines)
          change, dropped = kept.lines, kept.dropped
        end
        entry = base ? base.to_json : WriteLog::UNKNOWN_BASE
        {saved, Notes::FileKept.new(entry, change), dropped}
      end

      # What the program now holds is the whole of what it saved, the lines
      # the merge was not given too. If that is the note's text it is kept as
      # a version, and otherwise as lines with the ids they are known by.
      private def record(save : Save, hash : String?, saved : Array(Given::Line), text : String,
                         found : Found, body : String? = nil) : Nil
        full = SaveBase.split(text, found.lines.map(&.[1]))
        held = full.join('\n')
        if hash && (body || found.lines.join('\n', &.[1])) == held
          digest = Given.digest(held)
          owners(save).each do |owner|
            @given.saved(owner, save.note, hash, digest) if owner
          end
          return
        end
        paired = SaveBase.pair(saved.map(&.[1]), full)
        lines = full.map_with_index do |line, i|
          {paired[i].try { |at| saved[at][0] if saved[at][1] == line }, line}
        end
        owners(save).each do |owner|
          @given.saved_apart(owner, save.note, lines) if owner
        end
      end

      # The lean tail, as burl-mcp refreshes it after a write. The write is
      # committed, so a busy checkpoint is left for the next one.
      private def publish : Nil
        @database.save
      rescue Database::CheckpointBusy
      end
    end
  end
end
