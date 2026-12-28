require "./import_attachments"

module Burl
  # Contents a merge takes off a note are kept until all of its writes are
  # through.
  module Import
    # For a spec: called once a merge's writes are through and before the
    # trigger they ran without is put back.
    class_property before_trigger_return : Proc(DB::Connection, Nil)? = nil

    # For a spec: called before a merge reads an embedded file.
    class_property before_contents_read : Proc(DB::Connection, Nil)? = nil

    private class Pass
      # Digests an attachment question waits for, from this merge or an
      # earlier one.
      @waiting = Set(String).new

      # Runs the writes that can take a file off a note with everything
      # they take kept until all of them are through: a file moved to
      # another note, renamed, or set aside for a question is still here
      # to be put there, whatever the order. What no note holds and no
      # question waits for goes at the end, and contents held before that
      # a note or a question still names are here, or nothing is merged.
      #
      # A trigger is dropped for the length of the writes and put back from
      # the file's own text of it, so the file's definitions are as before.
      # This runs only inside a write that is rolled back on every error.
      private def keeping_contents(&) : Nil
        return yield if @attachment_notes.empty? && @delete_set.empty?
        held = Attachments.held_digests(@conn)
        # A file of no bytes has nothing to lose, and no chunks to be seen by.
        held.delete(SyncExchange::EMPTY_DIGEST)
        wait_for_open_questions
        linked = @conn.query_all("SELECT DISTINCT file_id FROM note_files", as: Int64)
        copies = copy_embedded(held)
        trigger = @conn.query_one?("SELECT sql FROM main.sqlite_schema WHERE type = 'trigger' " \
                                   "AND name = 'note_files_gc_delete'", as: String)
        @conn.exec "DROP TRIGGER main.note_files_gc_delete" if trigger
        yield
        Import.before_trigger_return.try(&.call(@conn))
        @conn.exec trigger if trigger
        # A notebook without the trigger keeps its unlinked files.
        sweep_files(trigger ? linked + copies : copies)
        keep_contents!(held)
      end

      private def wait_for_open_questions : Nil
        open = @conn.query_all(<<-SQL, as: {Bytes, String})
          SELECT theirs_hash, attachment FROM merge_conflicts
           WHERE kind = 'attachment' AND resolved_at IS NULL
          SQL
        open.each do |hash, filename|
          obj = @store.note_object?(Merkle.hex(hash)) || next
          @waiting.concat(Import.object_digests(@conn, obj, filename))
        end
      end

      # The embedded contents somebody may ask for once their row is gone:
      # what theirs names on a note this merge changes, what a question
      # waits for, and what an empty record here names.
      private def asked_for : Set(String)
        asked = @waiting.dup
        (@attachment_notes.keys + @kept_skipped.map(&.[0])).each do |sid|
          @source.attachments[sid]?.try(&.each { |r| r.digest.try { |d| asked << d } })
        end
        Attachments.empty_files(@conn).each { |(_, digest)| asked << digest }
        asked
      end

      # A `files` copy of each such embedded file the merge may take off its
      # note, so its contents outlast its row. The ids of the copies made here.
      #
      # Contents this notebook cannot read, or that are not what their digest
      # says, were lost before this merge: they leave `held`, unless an intact
      # copy of them is here too.
      private def copy_embedded(held : Set(String)) : Array(Int64)
        made = [] of Int64
        bad, good = Set(String).new, Set(String).new
        asked = asked_for
        reader = Attachments.new(@conn)
        (@attachment_notes.keys + @delete_set.to_a).uniq!.each do |sid|
          note_id = @ids[sid]? || next
          rows = @conn.query_all("SELECT name, filename, mime_type, content_hash FROM sqlar WHERE note_id = ?",
            note_id, as: {String, String, String?, String?})
          rows.each do |(name, filename, mime, digest)|
            next if !digest || !asked.includes?(digest) || stays?(sid, filename, digest)
            bytes = readable(reader, name)
            next bad << digest unless bytes && Attachments.content_digest(bytes) == digest
            good << digest
            fresh = Attachments.file_id_for(@conn, digest).nil?
            id = Attachments.store_file(@conn, filename, bytes, mime)[0]
            made << id if fresh
          end
        end
        (bad - good).each { |d| held.delete(d) unless chunked?(d) }
        made
      end

      # Theirs has these contents on this note under this name, so the merge
      # leaves the file where it is.
      private def stays?(sid : String, filename : String, digest : String) : Bool
        return false if @delete_set.includes?(sid)
        !!@source.attachments[sid]?.try(&.any? do |r|
          !r.kind.shortcut? && r.filename == filename && r.digest == digest
        end)
      end

      private def readable(reader : Attachments, name : String) : Bytes?
        Import.before_contents_read.try(&.call(@conn))
        reader.sqlar_bytes?(name)
      rescue ex : SQLite3::Exception
        # The database could not be read, which says nothing of the contents.
        raise ex
      rescue
        nil
      end

      private def chunked?(digest : String) : Bool
        id = Attachments.file_id_for(@conn, digest)
        !!id && Attachments.chunks?(@conn, id)
      end

      # What the dropped trigger would have deleted, less what a question
      # waits for.
      private def sweep_files(ids : Array(Int64)) : Nil
        ids.uniq.each do |id|
          row = @conn.query_one?(<<-SQL, id, as: {Int64, String?})
            SELECT f.id, content_hash FROM files f
             WHERE f.id = ? AND NOT EXISTS (SELECT 1 FROM note_files n WHERE n.file_id = f.id)
            SQL
          next unless row
          digest = row[1]
          next if digest && @waiting.includes?(digest)
          @conn.exec "DELETE FROM files WHERE id = ?", id
        end
      end

      # Not reached unless this merge has a fault, so it also leaves a
      # span, with counts alone.
      private def keep_contents!(held : Set(String)) : Nil
        names = Attachments.unheld_names(@conn, held)
        here = Attachments.held_digests(@conn)
        waiting = @waiting.count { |d| held.includes?(d) && !here.includes?(d) }
        return if names.empty? && waiting == 0
        attributes = Burl::OTel::Attributes{
          "burl.import.lost_named"   => names.size,
          "burl.import.lost_waiting" => waiting,
        }
        Trace.tracer.span("burl.import.contents_lost", attributes, parent: Trace.parent) { }
        lost = names.first? || "a file a question waits for"
        raise Refused.new("Nothing was merged. The contents of #{lost} would have been lost.")
      end
    end
  end
end
