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
      end

      # Starts a read unless the identity rows are as the last read saw
      # them or a read is out; that one's landing asks again. A notebook
      # in memory has no file to open a second handle on and is read here.
      private def trust_since_ask! : Nil
        return unless TrustSinceReads.on?
        stamp = Burl::Identity::TrustSeen.stamp(@db.db)
        return if stamp == @trust_since_stamp
        return if @jobs.busy?(TRUST_SINCE_JOB)
        db = @db
        path = db.path
        home = Burl::Import.home_key(path)
        # No key for this notebook: nothing to read the levels as.
        return trust_since_landed!(db, stamp, [] of Burl::Identity::TrustChanges::Change) unless home
        store = Burl::Identity::TrustSeen.new(db.notebook_id, path)
        if db.in_memory?
          read = App.trust_since_guarded { db.db.using_connection { |conn| store.changes(conn, home) } }
          return trust_since_landed!(db, stamp, read)
        end
        @jobs.submit(TRUST_SINCE_JOB) do
          read = App.trust_since_job(path, store, home)
          -> { trust_since_landed!(db, stamp, read) }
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
      private def trust_since_landed!(db : Burl::Database, stamp : String,
                                      read : Array(Burl::Identity::TrustChanges::Change)?) : Nil
        return unless db.same?(@db)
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
    end
  end
end
