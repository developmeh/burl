require "../recipe"
require "../outside_ids"
require "../paths"

module Burl
  module Recipe
    # Counts of the kinds of steps sent recipes use (note 2960, Part 2),
    # one file for a notebook in this user's state folder.
    #
    # A key is a run of steps, or the whole of a recipe. It holds only names
    # compiled into burl (`.token`), on the way in and on the way back out,
    # so nothing a person or an assistant typed is in the file or printed
    # from it. Every trouble drops the count: nothing here raises.
    class Counts
      DIRECTORY     = "recipe-counts"
      VERSION       =         1
      MOST_BYTES    = 1_048_576
      MOST_KEYS     =      2000
      KEYS_A_RECIPE =       100
      NEIGHBORS     = 2..5
      WHOLE_STEPS   = 20
      WHOLE         = "whole: "
      BETWEEN       = " > "
      UNUSED        = 180.days
      HIGHEST       = 1_000_000_000_i64
      # A verb note's step, whose name is a person's title; and a step that
      # does not read.
      OWN_VERB = "a verb"
      UNREAD   = "?"

      # What one recipe adds to a key.
      record Delta, runs : Int32 = 0, sessions : Int32 = 0, failed : Int32 = 0,
        marked : Int32 = 0, undone : Int32 = 0, previews : Int32 = 0

      record Row, runs : Int64, sessions : Int64, failed : Int64, marked : Int64,
        undone : Int64, previews : Int64, first : String, last : String

      enum State
        Empty
        Counted
        Unreadable
        UnknownId
      end

      record Table, state : State, since : String = "", rows : Hash(String, Row) = {} of String => Row

      @@known : Set(String)?

      # The name a step is counted by: burl's own step's name and its slots.
      def self.token(signature : BurlRecipe::Signature) : String
        return OWN_VERB unless signature.origin.built_in? || signature.burl_own?
        "#{signature.name}(#{signature.slots.map(&.name).join(',')})"
      end

      # Every name a key may hold.
      def self.known : Set(String)
        @@known ||= begin
          none = Vocabulary.new(Array({Int64, String, String}).new, ->(_ref : WikiLinks::Ref) { nil.as(Int64?) })
          names = none.library.signatures.map { |signature| token(signature) }.to_set
          names << OWN_VERB << UNREAD
        end
      end

      def self.key?(key : String) : Bool
        steps = key.lchop(WHOLE)
        most = key.starts_with?(WHOLE) ? WHOLE_STEPS : NEIGHBORS.end
        parts = steps.split(BETWEEN, most + 1)
        parts.size <= most && parts.all? { |part| known.includes?(part) }
      end

      # The keys of one recipe, whose steps are `tokens` on `lines`: the
      # whole, then each run of neighbors, shortest first, each key once.
      # With each, whether it holds a line of `held`; nil is every line.
      def self.keys(tokens : Array(String), lines : Array(Int32), held : Set(Int32)?) : Array({String, Bool})
        found = {} of String => Bool
        keep = ->(prefix : String, from : Int32, size : Int32) do
          key = prefix + tokens[from, size].join(BETWEEN)
          holds = held.nil? || lines[from, size].any? { |line| held.includes?(line) }
          if found.has_key?(key)
            found[key] = true if holds
          elsif found.size < KEYS_A_RECIPE
            found[key] = holds
          end
        end
        keep.call(WHOLE, 0, tokens.size) if 1 <= tokens.size <= WHOLE_STEPS
        NEIGHBORS.each do |size|
          (tokens.size - size + 1).times { |from| keep.call("", from, size) }
        end
        found.to_a
      end

      def self.default_dir : String
        File.join(Paths.state_dir, DIRECTORY)
      end

      def initialize(@dir : String = Counts.default_dir)
      end

      def read(id : String) : Table
        return Table.new(:unknown_id) unless OutsideIds.valid?(id)
        return Table.new(:empty) unless File.info?(@dir, follow_symlinks: false)
        return Table.new(:unreadable) unless folder?
        load(data(id))
      rescue
        Table.new(:unreadable)
      end

      # Adds one recipe's counts, on `day` (YYYY-MM-DD). False when they were
      # dropped: another is writing, the disk is full, the file cannot be
      # read, or the id is not one burl made.
      def add(id : String, deltas : Hash(String, Delta), day : String) : Bool
        return false unless OutsideIds.valid?(id)
        make_folder
        return false unless folder?
        locked(id) do
          sweep(id)
          table = load(data(id))
          next false if table.state.unreadable?
          rows = table.rows
          deltas.each { |key, delta| rows[key] = added(rows[key]?, delta, day) if Counts.key?(key) }
          since = table.since.empty? ? day : table.since
          write(id, text_within(rows, since, day))
          true
        end
      rescue
        false
      end

      # Removes the notebook's counts. Whether there were any. It waits for
      # a count being written, which would otherwise write the old rows back,
      # and leaves the lock file: with it gone, two could each hold one.
      # Raises when they cannot be removed.
      def delete(id : String) : Bool
        return false unless OutsideIds.valid?(id) && folder?
        return false unless File.info?(data(id), follow_symlinks: false)
        # A lock that is not a plain file stops every writer too.
        return remove(id) unless plain?(lock(id))
        locked(id, wait: true) { remove(id) }
      end

      private def remove(id : String) : Bool
        sweep(id)
        File.delete?(data(id))
      end

      private def data(id : String) : String
        File.join(@dir, "#{id}.json")
      end

      private def lock(id : String) : String
        File.join(@dir, "#{id}.lock")
      end

      # A folder of our own, and not a link to one.
      private def folder? : Bool
        File.info?(@dir, follow_symlinks: false).try(&.type.directory?) || false
      end

      private def make_folder : Nil
        Dir.mkdir_p(File.dirname(@dir))
        Dir.mkdir(@dir, 0o700) unless File.info?(@dir, follow_symlinks: false)
        File.chmod(@dir, 0o700) if folder?
      rescue File::AlreadyExistsError
        # Another burl-mcp made it first.
      end

      # Nothing there, or a plain file: never a link.
      private def plain?(path : String) : Bool
        info = File.info?(path, follow_symlinks: false)
        info.nil? || info.type.file?
      end

      # Runs the block holding the notebook's lock. Unless `wait`, it gives up:
      # a count may be lost, a run is never held.
      private def locked(id : String, wait : Bool = false, & : -> Bool) : Bool
        return false unless plain?(lock(id))
        File.open(lock(id), "a", perm: File::Permissions.new(0o600)) do |file|
          if wait
            file.flock_exclusive
            next yield
          end
          3.times do |attempt|
            sleep 5.milliseconds if attempt > 0
            begin
              file.flock_exclusive(blocking: false)
            rescue IO::Error
              next
            end
            return yield
          end
          false
        end
      end

      # What a burl-mcp that was killed left half written.
      private def sweep(id : String) : Nil
        Dir.each_child(@dir) do |name|
          File.delete?(File.join(@dir, name)) if name.starts_with?("#{id}.tmp-")
        end
      end

      private def write(id : String, text : String) : Nil
        temp = File.join(@dir, "#{id}.tmp-#{Random::Secure.hex(8)}")
        begin
          File.write(temp, text, perm: File::Permissions.new(0o600))
          File.rename(temp, data(id))
        ensure
          File.delete?(temp)
        end
      end

      private def load(path : String) : Table
        return Table.new(:empty) unless File.info?(path, follow_symlinks: false)
        return Table.new(:unreadable) unless plain?(path) && File.size(path) <= MOST_BYTES
        json = JSON.parse(File.read(path))
        keys = json["version"]?.try(&.as_i64?) == VERSION ? json["keys"]?.try(&.as_h?) : nil
        return Table.new(:unreadable) unless keys
        rows = {} of String => Row
        keys.each do |key, value|
          next unless Counts.key?(key)
          row(value).try { |read| rows[key] = read }
        end
        Table.new(:counted, day?(json["since"]?) || "", rows)
      rescue JSON::ParseException | TypeCastError | KeyError
        Table.new(:unreadable)
      end

      private def row(value : JSON::Any) : Row?
        fields = value.as_h? || return
        first = day?(fields["first"]?) || return
        last = day?(fields["last"]?) || return
        number = ->(name : String) { (fields[name]?.try(&.as_i64?) || 0_i64).clamp(0_i64, HIGHEST) }
        Row.new(number.call("runs"), number.call("sessions"), number.call("failed"),
          number.call("marked"), number.call("undone"), number.call("previews"), first, last)
      end

      private def day?(value : JSON::Any?) : String?
        value.try(&.as_s?).try { |text| text if text.matches?(/\A\d{4}-\d\d-\d\d\z/) }
      end

      private def added(row : Row?, delta : Delta, day : String) : Row
        row ||= Row.new(0, 0, 0, 0, 0, 0, day, day)
        more = ->(had : Int64, add : Int32) { {had + add, HIGHEST}.min }
        Row.new(more.call(row.runs, delta.runs), more.call(row.sessions, delta.sessions),
          more.call(row.failed, delta.failed), more.call(row.marked, delta.marked),
          more.call(row.undone, delta.undone), more.call(row.previews, delta.previews),
          row.first, {row.last, day}.max)
      end

      # The file's text, after the keys long unused and then those with the
      # fewest runs have made room. Sorted by key, so it shows no order.
      private def text_within(rows : Hash(String, Row), since : String, day : String) : String
        oldest = (Time.parse_utc(day, "%F") - UNUSED).to_s("%F")
        kept = rows.to_a.reject { |_, row| row.last < oldest }
        kept.sort_by! { |_, row| {-row.runs, invert(row.last)} }
        kept = kept.first(MOST_KEYS)
        loop do
          text = text_of(kept, since)
          return text if text.bytesize <= MOST_BYTES || kept.empty?
          kept = kept.first(kept.size * 9 // 10)
        end
      end

      # Sorts the latest day first.
      private def invert(day : String) : Int64
        -day.delete('-').to_i64
      end

      private def text_of(rows : Array({String, Row}), since : String) : String
        JSON.build do |json|
          json.object do
            json.field "version", VERSION
            json.field "since", since
            json.field "keys" do
              json.object do
                rows.sort_by(&.[0]).each do |key, row|
                  json.field key do
                    json.object do
                      json.field "runs", row.runs
                      json.field "sessions", row.sessions
                      json.field "failed", row.failed
                      json.field "marked", row.marked
                      json.field "undone", row.undone
                      json.field "previews", row.previews
                      json.field "first", row.first
                      json.field "last", row.last
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
