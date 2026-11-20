require "json"

module Burl
  module Serve
    # Home's Stop list (plan 411, SLICE ID1-PAIR, design section 4 on note
    # 1556; Paul on REVIEW 1557: "a Stop list on home, kept beside
    # identity.json"). The root fingerprints of linked machines home no
    # longer admits by signature. A stopped machine's link and its writes
    # stay; only `Host`'s signed arm refuses it.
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

      # The file's shape: a version, so a later burl can tell its own
      # format, and the fingerprints.
      struct Data
        include JSON::Serializable

        getter version : Int32 = 1
        getter stopped : Array(String) = [] of String

        def initialize(@stopped : Array(String) = [] of String)
        end
      end

      getter dir : String

      # The list read last, and the file's {mtime, size} it was read at;
      # nil after a read that failed.
      @read : Set(String)? = nil
      @stamp : {Time, Int64}? = nil
      @said_unreadable = false

      def initialize(@dir : String = Paths.config_dir, *,
                     @lock_wait : Time::Span = LOCK_WAIT, @try_lock : Proc(File, Nil) = TRY_LOCK)
      end

      def path : String
        File.join(@dir, FILE)
      end

      # Whether `fingerprint` is stopped. Every fingerprint is, while the
      # file exists and cannot be read.
      def stopped?(fingerprint : String) : Bool
        list = current
        list.nil? || list.includes?(fingerprint)
      end

      # The stopped fingerprints, sorted; nil while the file cannot be read.
      def list : Array(String)?
        current.try(&.to_a.sort)
      end

      def stop!(fingerprint : String) : Nil
        change! { |set| set << fingerprint }
      end

      def start!(fingerprint : String) : Nil
        change! { |set| set.delete(fingerprint) }
      end

      private def change!(& : Set(String) ->) : Nil
        Dir.mkdir_p(@dir)
        AtomicReplace.locked(path, "the Stop list", @lock_wait, @try_lock) do
          set = load(path) || raise Unreadable.new("#{path} could not be read, so it was not changed. Fix or remove it, then try again.")
          yield set
          text = Data.new(set.to_a.sort).to_pretty_json
          AtomicReplace.replace(path, text, NEW_FILE_MODE, ->(io : IO, t : String) { io << t; nil })
        end
        @stamp = nil
      end

      private def current : Set(String)?
        info = File.info?(path)
        return Set(String).new unless info
        stamp = {info.modification_time, info.size}
        if stamp != @stamp
          @read = load(path)
          @stamp = stamp
          if @read.nil? && !@said_unreadable
            STDERR.puts "burl: #{path} could not be read; every machine is stopped until it is fixed or removed"
            @said_unreadable = true
          end
          @said_unreadable = false if @read
        end
        @read
      end

      # The set in the file at `file`: empty when there is no file, nil
      # when there is one and it cannot be read.
      private def load(file : String) : Set(String)?
        return Set(String).new unless File.exists?(file)
        return nil unless File.file?(file)
        Data.from_json(File.read(file)).stopped.to_set
      rescue JSON::ParseException | JSON::SerializableError | File::Error | IO::Error
        nil
      end
    end
  end
end
