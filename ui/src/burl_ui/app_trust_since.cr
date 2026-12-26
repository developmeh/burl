require "./app"
require "./footer_sync"
require "./trust_since_reads"
require "burl-backend/burl/identity_trust_seen"

module Burl
  module UI
    # A trust level that changed since Identity was last opened (REVIEW
    # 3080): what the window knows of it, and when it reads.
    #
    # - Nothing is asked when identity rows land. The bell's refresh asks
    #   the notebook for a stamp of its identity rows, and the levels are
    #   read again only when that stamp is not the one last read at: once
    #   when the notebook is opened, and once after rows landed.
    # - The read is off the frame, one at a time, on a handle of its own.
    #   It compares what stands with the levels kept in burl's state
    #   folder (`Burl::Identity::TrustSeen`), and the first time keeps what
    #   stands.
    # - With no key for the notebook on this computer nothing is read and
    #   nothing is kept.
    # - The footer says what a read found once, and again when a later
    #   read finds something else or the notebook is opened again.
    class App
      TRUST_SINCE_JOB = "trust-since"

      # What the last read found. Nil before the first.
      @trust_since : Array(Burl::Identity::TrustChanges::Change)? = nil
      # The identity rows' stamp the last read was asked at.
      @trust_since_stamp : String? = nil
      # Counts each time what is kept as seen was written here, so a read
      # that was out meanwhile is asked for again.
      @trust_since_turn = 0_i64
      # What Identity marks as changed, in this opening of it.
      @trust_look = [] of Burl::Identity::TrustChanges::Change
      # What the footer last said in this opening of the notebook.
      @trust_since_said : Array(Burl::Identity::TrustChanges::Change)? = nil

      def trust_since : Array(Burl::Identity::TrustChanges::Change)
        @trust_since || [] of Burl::Identity::TrustChanges::Change
      end

      # Another notebook is open: what was read is not this one's.
      private def drop_trust_since! : Nil
        @trust_since = nil
        @trust_since_stamp = nil
        @trust_since_said = nil
        @trust_since_turn += 1
        @trust_look = [] of Burl::Identity::TrustChanges::Change
      end

      # Starts a read unless the identity rows are as the last read saw
      # them or a read is out; that one's landing asks again. A notebook
      # in memory has no file to open a second handle on and is read here.
      private def trust_since_ask! : Nil
        return unless TrustSinceReads.on?
        stamp = Burl::Identity::TrustSeen.stamp(@db.db)
        return if stamp == @trust_since_stamp
        return if @jobs.busy?(TRUST_SINCE_JOB)
        db, turn = @db, @trust_since_turn
        path = db.path
        home = Burl::Import.home_key(path)
        # No key for this notebook: nothing to read the levels as.
        return trust_since_landed!(db, stamp, turn, [] of Burl::Identity::TrustChanges::Change) unless home
        store = Burl::Identity::TrustSeen.new(db.notebook_id, path)
        if db.in_memory?
          read = App.trust_since_guarded { db.db.using_connection { |conn| store.changes(conn, home) } }
          return trust_since_landed!(db, stamp, turn, read)
        end
        @jobs.submit(TRUST_SINCE_JOB) do
          read = App.trust_since_job(path, store, home)
          -> { trust_since_landed!(db, stamp, turn, read) }
        end
      rescue ex
        STDERR.puts "burl: whose trust changed could not be asked for: #{ex.class}"
      end

      # The work, off the frame, on a read-only handle of its own. A class
      # method, so it cannot reach an `App` ivar by accident. Nil when the
      # read failed, which is said once in the log.
      def self.trust_since_job(path : String, store : Burl::Identity::TrustSeen,
                               home : String?) : Array(Burl::Identity::TrustChanges::Change)?
        trust_since_guarded do
          reader = Burl::Database.open_reader(path)
          begin
            reader.db.using_connection { |conn| store.changes(conn, home) }
          ensure
            reader.close
          end
        end
      end

      def self.trust_since_guarded(&) : Array(Burl::Identity::TrustChanges::Change)?
        yield
      rescue ex
        STDERR.puts "burl: whose trust changed could not be read: #{ex.class}"
        nil
      end

      # On the frame. An answer for a notebook that is no longer the open
      # one is dropped. A read that failed keeps what the last one found.
      # The rows may have moved while the read was out, so it asks again.
      private def trust_since_landed!(db : Burl::Database, stamp : String, turn : Int64,
                                      read : Array(Burl::Identity::TrustChanges::Change)?) : Nil
        return unless db.same?(@db)
        # What is kept was written while the read was out: read again.
        return trust_since_ask! unless turn == @trust_since_turn
        @trust_since_stamp = stamp
        if read
          @trust_since = read
          if !read.empty? && read != @trust_since_said
            @trust_since_said = read
            full = Footer.trust_since(read)
            short = Footer.trust_since(read, named: false)
            say_status!(full, short == full ? nil : short)
          end
        end
        trust_since_ask!
      end

      private def trust_seen_store : Burl::Identity::TrustSeen
        Burl::Identity::TrustSeen.new(@db.notebook_id, @db.path)
      end

      # Identity is opened, which is the look: what differs from the levels
      # last seen is marked in this opening of it, and what stands is kept
      # as seen, so the footer and the bell have nothing left to say.
      # Nothing is marked or kept with no key for the notebook, or when
      # the rows moved under the read.
      private def trust_look! : Nil
        @trust_look = [] of Burl::Identity::TrustChanges::Change
        return unless TrustSinceReads.on?
        home = link_home.try(&.fingerprint) || return
        changes, standing = trust_look_read(home) { } || return
        @trust_look = changes
        trust_look_keep!(home, standing)
      rescue ex
        STDERR.puts "burl: whose trust changed could not be read for Identity: #{ex.class}"
      end

      # What differs from the levels last seen, and what stands, from one
      # state of the identity rows: nil when they moved between the two
      # stamps. The block runs between the read and the second stamp.
      private def trust_look_read(home : String, &) : {Array(Burl::Identity::TrustChanges::Change), Array(Burl::Identity::TrustChanges::Kept)}?
        before = Burl::Identity::TrustSeen.stamp(@db.db)
        kept = trust_seen_store.read(home)
        read = @db.db.using_connection do |conn|
          changes = kept ? Burl::Identity::TrustChanges.since(conn, home, kept) : [] of Burl::Identity::TrustChanges::Change
          {changes, Burl::Identity::TrustChanges.standing(conn, home)}
        end
        yield
        Burl::Identity::TrustSeen.stamp(@db.db) == before ? read : nil
      end

      # Keeps `standing` as seen. When it cannot be written the old file
      # stays, and the footer and the bell go on saying what they said.
      private def trust_look_keep!(home : String, standing : Array(Burl::Identity::TrustChanges::Kept)) : Nil
        return unless trust_seen_store.saw!(home, standing)
        @trust_since = [] of Burl::Identity::TrustChanges::Change
        @trust_since_said = nil
        @trust_since_stamp = nil
        @trust_since_turn += 1
      end

      # A level this window just signed for `subject` is seen: that one
      # key's entry is kept as it stands now, every other as it was.
      private def trust_saw_one!(subject : String) : Nil
        return unless TrustSinceReads.on?
        home = link_home.try(&.fingerprint) || return
        now = @db.db.using_connection { |conn| Burl::Identity::TrustChanges.standing_of(conn, home, subject) }
        trust_seen_store.saw_one!(home, subject, now)
        @trust_since_turn += 1
      rescue ex
        STDERR.puts "burl: a level changed in Identity could not be kept as seen: #{ex.class}"
      end

      # `changed: new. ` or `changed: was trusted. ` for a row of Other
      # people whose level is not as it was last seen; nil for any other.
      def people_row_mark(person : Burl::Identity::Trust::Person) : String?
        change = @trust_look.find { |each| each.subject == person.fingerprint } || return nil
        (was = change.before) ? "changed: was #{was}. " : "changed: new. "
      end

      # What changed and has no row in Identity: a person removed, and an
      # agent that is not this computer's. In the import window's words.
      def trust_look_unlisted : Array(String)
        return [] of String if @trust_look.empty?
        rows = trust_people.map(&.fingerprint).to_set.concat(link_aliases.map(&.fingerprint))
        @trust_look.reject { |change| rows.includes?(change.subject) }.map(&.row_text)
      end
    end
  end
end
