require "json"
require "../atomic_replace"
require "../paths"
require "../terminal_text"

module Burl
  module Serve
    # The paired computers each notebook here syncs with (plan 411, SLICE
    # SYNCBUTTON): where each answers, and how the last sync ended. The
    # footer's Sync reads it to know whether there is a computer to sync
    # with, and which. Pair, Pull and Send write it too.
    #
    # `synced.json` sits in `Paths.config_dir`, never in a `.burl` file: an
    # address means nothing on another computer. Mode 0600 when new. It
    # holds no text from a notebook.
    #
    # The address is whole, with its path, because a notebook on a router
    # lives at `/n/<name>/`. `RecentHosts` keeps a host and a port, which
    # name no notebook there.
    #
    # A record that cannot be read or written costs the button, never the
    # sync, so nothing here raises for a file.
    class SyncRecord
      FILE = "synced.json"

      NEW_FILE_MODE = File::Permissions.new(0o600)

      LOCK_WAIT = 500.milliseconds
      TRY_LOCK  = ->(lock : File) { lock.flock_exclusive(blocking: false); nil }

      # How the last sync with a computer ended.
      enum Ended
        # None was made yet.
        Never
        # Both halves were done.
        Whole
        # Their changes came in. This side's were not sent.
        Half
        # As `Half`, because some of theirs wait in Proposals.
        Waits
        # Neither half was done.
        Failed
      end

      # The last pull, send or sync with a computer that was signed and
      # finished: the new key that computer answered under, the whole
      # address, and when.
      struct Transfer
        include JSON::Serializable

        getter key : String
        getter url : String
        getter at : Time

        def initialize(@key, @url, @at)
        end
      end

      # One computer, for one notebook. `computer` is its key's
      # fingerprint. `used_at` is when it was last paired, pulled from,
      # sent to or synced with. `cause` is what the Serve panel says of a
      # sync that did not finish. `theirs` is the last tree of that
      # computer's that this notebook has taken in whole.
      # `paired_at` is when it was last paired.
      struct Entry
        include JSON::Serializable

        getter notebook : String
        getter computer : String
        getter name : String
        getter url : String
        getter used_at : Time
        getter ended : Ended = Ended::Never
        getter cause : String?
        getter theirs : String?
        # The id that computer gives this notebook. Copies made before
        # notebooks had ids carry different ones.
        getter their_notebook : String?
        # Nil for a computer that was only paired, and in a record an older
        # burl wrote.
        getter signed : Transfer?
        # Nil in a record an older burl wrote, until the next pairing.
        getter paired_at : Time?

        def initialize(@notebook, @computer, @name, @url, @used_at,
                       @ended = Ended::Never, @cause = nil, @theirs = nil,
                       @their_notebook = nil, @signed = nil, @paired_at = nil)
        end
      end

      private struct Data
        include JSON::Serializable

        getter version : Int32 = 1
        getter computers : Array(Entry) = [] of Entry

        def initialize(@computers : Array(Entry) = [] of Entry)
        end
      end

      getter dir : String

      def initialize(@dir : String = Paths.config_dir, *,
                     @lock_wait : Time::Span = LOCK_WAIT, @try_lock : Proc(File, Nil) = TRY_LOCK)
      end

      def path : String
        File.join(@dir, FILE)
      end

      # The computers of the notebook at `notebook`, the last used first.
      def computers(notebook : String) : Array(Entry)
        key = notebook_key(notebook)
        load.select { |entry| entry.notebook == key }.sort! { |a, b| b.used_at <=> a.used_at }
      end

      # `computer` was paired, and answers at `url`. How the last sync ended
      # stays as it was.
      def used!(notebook : String, computer : String, name : String, url : String, at : Time = Time.utc) : Nil
        change!(notebook, computer) do |key, was|
          Entry.new(key, computer, name, url, at, was.try(&.ended) || Ended::Never, was.try(&.cause), was.try(&.theirs),
            was.try(&.their_notebook), was.try(&.signed), at)
        end
      end

      # A pull, a send or a sync that was signed has finished, with the
      # computer that answered under `key`.
      def signed!(notebook : String, computer : String, name : String, url : String, key : String,
                  at : Time = Time.utc) : Nil
        change!(notebook, computer) do |held, was|
          Entry.new(held, computer, name, url, at, was.try(&.ended) || Ended::Never, was.try(&.cause), was.try(&.theirs),
            was.try(&.their_notebook), Transfer.new(key, url, at), was.try(&.paired_at))
        end
      end

      # A sync with `was`'s computer ended. `theirs` nil keeps the tree
      # recorded before, and `their_notebook` nil the id.
      def ended!(was : Entry, ended : Ended, cause : String? = nil, theirs : String? = nil, at : Time = Time.utc,
                 their_notebook : String? = nil) : Nil
        change!(was.notebook, was.computer) do |key, held|
          Entry.new(key, was.computer, was.name, was.url, at, ended, cause, theirs || (held || was).theirs,
            their_notebook || (held || was).their_notebook, (held || was).signed, (held || was).paired_at)
        end
      end

      private def change!(notebook : String, computer : String, & : String, Entry? -> Entry) : Nil
        Dir.mkdir_p(@dir)
        key = notebook_key(notebook)
        AtomicReplace.locked(path, "the sync record", @lock_wait, @try_lock) do
          entries = load
          at = entries.index { |entry| entry.notebook == key && entry.computer == computer }
          changed = yield key, at.try { |i| entries[i] }
          at ? (entries[at] = changed) : (entries << changed)
          AtomicReplace.replace(path, Data.new(entries).to_pretty_json, NEW_FILE_MODE,
            ->(io : IO, text : String) { io << text; nil })
        end
      rescue ex : File::Error | IO::Error
        TerminalText::ERROR.puts "burl: #{path} could not be written: #{ex.message}"
      end

      # One spelling for a notebook, however it was opened.
      private def notebook_key(notebook : String) : String
        File.realpath(notebook)
      rescue File::Error
        File.expand_path(notebook)
      end

      private def load : Array(Entry)
        return [] of Entry unless File.file?(path)
        Data.from_json(File.read(path)).computers
      rescue JSON::ParseException | JSON::SerializableError | File::Error | IO::Error
        [] of Entry
      end
    end
  end
end
