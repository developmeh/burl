require "json"
require "../terminal_text"

module Burl
  module Serve
    # Home's Stop list (plan 411, SLICE ID1-PAIR, design section 4 on note
    # 1556; Paul on REVIEW 1557: "a Stop list on home, kept beside
    # identity.json"). The root fingerprints of linked machines home no
    # longer admits by signature. A stopped machine's link and its writes
    # stay; only `Host`'s signed arm refuses it.
    #
    # **Per notebook** (plan 1629, ROUTER-3). A link belongs to one
    # notebook (ADR-0059), so a Stop does too: the list is keyed by the
    # notebook's id and the key, and stopping a phone in one notebook
    # refuses it there and in no other. What a version 1 file held, one
    # list for the whole machine, still reads as stopped in every
    # notebook, so nothing that was stopped starts again. Starting such a
    # key in one notebook records an exception for that notebook and
    # leaves the others stopped.
    #
    # `stopped.json` sits in `Paths.config_dir`, never in a `.burl` file,
    # because it is this machine's decision and travels nowhere. Written as
    # identity.json is: under `AtomicReplace.locked`, through
    # `AtomicReplace.replace`, mode 0600 when new.
    #
    # **It fails closed.** A list that exists and cannot be read stops
    # every machine, and is said once on stderr, because a Stop that
    # lapsed silently when the file broke would admit the machine it was
    # meant to keep out. For the same reason `#stop!` and `#start!` refuse
    # to write over a file they cannot read, rather than set it aside and
    # begin an empty list, which would start everything it stopped.
    class Stopped
      FILE = "stopped.json"

      NEW_FILE_MODE = File::Permissions.new(0o600)

      LOCK_WAIT = 500.milliseconds
      TRY_LOCK  = ->(lock : File) { lock.flock_exclusive(blocking: false); nil }

      class Unreadable < Exception; end

      # One notebook's entry: the keys stopped in it, and the keys of an
      # everywhere-stop that were started in it.
      struct ForNotebook
        include JSON::Serializable

        getter stopped : Array(String) = [] of String
        getter started : Array(String) = [] of String

        def initialize(@stopped : Array(String) = [] of String, @started : Array(String) = [] of String)
        end

        def empty? : Bool
          @stopped.empty? && @started.empty?
        end
      end

      # The file's shape: a version, so a later burl can tell its own
      # format; `stopped`, the keys stopped in every notebook (all a
      # version 1 file held); and each notebook's own entry by its id.
      # A burl from before this change reads only `stopped`, so it admits
      # a key stopped in one notebook: upgrade every burl that serves a
      # notebook together.
      struct Data
        include JSON::Serializable

        getter version : Int32 = 2
        getter stopped : Array(String) = [] of String
        getter notebooks : Hash(String, ForNotebook) = {} of String => ForNotebook

        def initialize(@stopped : Array(String) = [] of String,
                       @notebooks : Hash(String, ForNotebook) = {} of String => ForNotebook)
        end
      end

      # What a read holds, as sets, and the one rule that reads it.
      private class State
        getter everywhere : Set(String)
        getter stopped : Hash(String, Set(String))
        getter started : Hash(String, Set(String))

        def initialize(@everywhere = Set(String).new, @stopped = {} of String => Set(String),
                       @started = {} of String => Set(String))
        end

        def stopped?(fingerprint : String, notebook : String?) : Bool
          return true if notebook && @stopped[notebook]?.try(&.includes?(fingerprint))
          return false unless @everywhere.includes?(fingerprint)
          !(notebook && @started[notebook]?.try(&.includes?(fingerprint)))
        end

        def list(notebook : String?) : Array(String)
          set = @everywhere.select { |fingerprint| stopped?(fingerprint, notebook) }
          notebook.try { |id| @stopped[id]?.try { |held| set.concat(held) } }
          set.to_a.sort
        end

        def to_data : Data
          notebooks = {} of String => ForNotebook
          (@stopped.keys + @started.keys).uniq.each do |id|
            entry = ForNotebook.new((@stopped[id]? || Set(String).new).to_a.sort,
              (@started[id]? || Set(String).new).to_a.sort)
            notebooks[id] = entry unless entry.empty?
          end
          Data.new(@everywhere.to_a.sort, notebooks)
        end
      end

      getter dir : String

      # The list read last, and the file's {mtime, size} it was read at;
      # nil after a read that failed.
      @read : State? = nil
      @stamp : {Time, Int64}? = nil
      @said_unreadable = false

      def initialize(@dir : String = Paths.config_dir, *,
                     @lock_wait : Time::Span = LOCK_WAIT, @try_lock : Proc(File, Nil) = TRY_LOCK)
      end

      def path : String
        File.join(@dir, FILE)
      end

      # Whether `fingerprint` is stopped in `notebook` (its id). A key an
      # older list stopped is stopped in every notebook until it is
      # started in one, and a `notebook` of nil (a file with no id yet, or
      # a caller that names none) reads only those everywhere-stops. Every
      # fingerprint is stopped, in every notebook, while the file exists
      # and cannot be read.
      def stopped?(fingerprint : String, notebook : String? = nil) : Bool
        state = current
        state.nil? || state.stopped?(fingerprint, notebook)
      end

      # The fingerprints stopped in `notebook`, sorted; nil while the file
      # cannot be read.
      def list(notebook : String? = nil) : Array(String)?
        current.try(&.list(notebook))
      end

      # Stops `fingerprint` in `notebook`, or in every notebook with none
      # named.
      def stop!(fingerprint : String, notebook : String? = nil) : Nil
        change! do |state|
          if id = notebook
            state.started[id]?.try(&.delete(fingerprint))
            (state.stopped[id] ||= Set(String).new) << fingerprint
          else
            state.everywhere << fingerprint
          end
        end
      end

      # Starts `fingerprint` in `notebook`, and only there: a key stopped
      # everywhere stays stopped in the others. With none named it is
      # started everywhere.
      def start!(fingerprint : String, notebook : String? = nil) : Nil
        change! do |state|
          if id = notebook
            state.stopped[id]?.try(&.delete(fingerprint))
            (state.started[id] ||= Set(String).new) << fingerprint if state.everywhere.includes?(fingerprint)
          else
            state.everywhere.delete(fingerprint)
            state.stopped.each_value(&.delete(fingerprint))
            state.started.each_value(&.delete(fingerprint))
          end
        end
      end

      private def change!(& : State ->) : Nil
        Dir.mkdir_p(@dir)
        AtomicReplace.locked(path, "the Stop list", @lock_wait, @try_lock) do
          state = load(path) || raise Unreadable.new("#{path} could not be read, so it was not changed. Fix or remove it, then try again.")
          yield state
          text = state.to_data.to_pretty_json
          AtomicReplace.replace(path, text, NEW_FILE_MODE, ->(io : IO, t : String) { io << t; nil })
        end
        @stamp = nil
      end

      private def current : State?
        info = File.info?(path)
        return State.new unless info
        stamp = {info.modification_time, info.size}
        if stamp != @stamp
          @read = load(path)
          @stamp = stamp
          if @read.nil? && !@said_unreadable
            TerminalText::ERROR.puts "burl: #{path} could not be read; every machine is stopped until it is fixed or removed"
            @said_unreadable = true
          end
          @said_unreadable = false if @read
        end
        @read
      end

      # What the file at `file` holds: nothing when there is no file, nil
      # when there is one and it cannot be read.
      private def load(file : String) : State?
        return State.new unless File.exists?(file)
        return nil unless File.file?(file)
        data = Data.from_json(File.read(file))
        stopped = {} of String => Set(String)
        started = {} of String => Set(String)
        data.notebooks.each do |id, entry|
          stopped[id] = entry.stopped.to_set
          started[id] = entry.started.to_set
        end
        State.new(data.stopped.to_set, stopped, started)
      rescue JSON::ParseException | JSON::SerializableError | File::Error | IO::Error
        nil
      end
    end
  end
end
