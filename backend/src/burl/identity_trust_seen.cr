require "digest/sha256"
require "random/secure"
require "./paths"
require "./identity_trust_changes"

module Burl
  module Identity
    # The trust levels a person last saw in Identity (REVIEW 3080), kept on
    # this computer: one file for each notebook and path in burl's state
    # folder, never in the notebook. What stands is compared with it, and
    # the difference is what is said: `#changes`.
    #
    # It records a look. Nothing that decides what counts reads it: a
    # level is `Trust.level_of`'s, whatever this file holds.
    #
    # The file's first line names the key the levels were read as; a file
    # read as another key, a missing one, and one with a line that is not
    # an entry all read as not seen yet (`#read` nil). Then what stands
    # is kept and nothing is said. There is no limit on its entries: they
    # are the notebook's own trust records, which every reader reads.
    class TrustSeen
      DIR    = "trust-seen"
      HEADER = "burl-trust-seen 1"
      KEY    = /SHA256:[A-Za-z0-9+\/]{43}/
      FIRST  = /\A#{HEADER}\t(#{KEY})\z/
      LINE   = /\A(#{KEY})\t(verified|trusted|guidance)\t(#{KEY}|-)\t(#{KEY}|-)\z/

      alias Kept = TrustChanges::Kept

      getter path : String

      # `notebook` is the notebook's id and `file` the path it is open at:
      # a copy of the notebook at another path has a file of its own.
      def initialize(notebook : String, file : String, dir : String = File.join(Paths.state_dir, DIR))
        name = Digest::SHA256.hexdigest("#{notebook}\0#{Identity.file_key(file)}")
        @path = File.join(dir, name)
      end

      # A word that is different whenever a row of the tables a level is
      # read from was added or taken away: asked on the frame, to know
      # whether the levels need reading again.
      def self.stamp(db : DB::Database | DB::Connection) : String
        db.query_one(<<-SQL, as: String)
          SELECT (SELECT count(*) || '.' || ifnull(max(rowid), 0) FROM trust_records)
            || ' ' || (SELECT count(*) || '.' || ifnull(max(rowid), 0) FROM cross_signatures)
            || ' ' || (SELECT count(*) || '.' || ifnull(max(rowid), 0) FROM key_revocations)
            || ' ' || (SELECT count(*) || '.' || ifnull(max(rowid), 0) FROM alias_certificates)
            || ' ' || (SELECT count(*) || '.' || ifnull(max(rowid), 0) FROM identity_keys)
          SQL
      end

      # The levels kept as read by `home`, nil when not seen yet: no file,
      # or one that reads and is not this format or this key's. A file
      # that is there and cannot be read raises, so nothing is kept over it.
      def read(home : String) : Array(Kept)?
        return nil unless File.file?(@path)
        text = File.read(@path)
        return nil unless text.valid_encoding? && text.ends_with?('\n')
        lines = text.split('\n', remove_empty: false)
        lines.pop
        first = lines.shift?.try { |line| FIRST.match(line) } || return nil
        return nil unless first[1] == home
        lines.map do |line|
          match = LINE.match(line) || return nil
          Kept.new(match[1], match[2], match[3] == "-" ? nil : match[3], match[4] == "-" ? nil : match[4])
        end
      end

      # Keeps `kept` as what `home` saw, in place of the file. Written
      # beside the file and renamed over it. False, and the file as it
      # was, when it cannot be written.
      def saw!(home : String, kept : Array(Kept)) : Bool
        return false unless FIRST.matches?("#{HEADER}\t#{home}")
        text = String.build do |io|
          io << HEADER << '\t' << home << '\n'
          kept.each do |each|
            io << each.subject << '\t' << each.level << '\t' << (each.decider || "-") << '\t' << (each.certifier || "-") << '\n'
          end
        end
        Dir.mkdir_p(File.dirname(@path), 0o700)
        beside = "#{@path}.#{Process.pid}.#{Random::Secure.hex(6)}.tmp"
        File.write(beside, text, perm: 0o600)
        begin
          File.rename(beside, @path)
        rescue ex
          File.delete?(beside)
          raise ex
        end
        true
      rescue
        false
      end

      # Keeps `now` for `subject` alone, nil for no level, and every other
      # entry as it was: a level changed in Identity is seen, a change not
      # yet shown there stays unseen. False when nothing is kept yet for
      # `home`, or it cannot be written.
      def saw_one!(home : String, subject : String, now : Kept?) : Bool
        saw_some!(home, {subject => now})
      end

      # Keeps each of `given` as it is there, nil for no level, and every
      # other entry as it was. False when nothing is kept yet for `home`,
      # or it cannot be read or written.
      def saw_some!(home : String, given : Hash(String, Kept?)) : Bool
        kept = read(home) || return false
        kept.reject! { |each| given.has_key?(each.subject) }
        given.each_value { |now| kept << now if now }
        saw!(home, kept.sort_by!(&.subject))
      rescue
        false
      end

      # Each person or agent whose level `home` reads differently now than
      # was last seen. The first time, what stands is kept and nothing is
      # said. With `home` nil, no key for the notebook, nothing is read
      # and nothing is written.
      def changes(conn : DB::Connection, home : String?) : Array(TrustChanges::Change)
        none = [] of TrustChanges::Change
        return none unless home
        kept = read(home)
        unless kept
          saw!(home, TrustChanges.standing(conn, home))
          return none
        end
        TrustChanges.since(conn, home, kept)
      end
    end
  end
end
