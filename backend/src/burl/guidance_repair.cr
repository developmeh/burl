require "./database"
require "./merkle"
require "./guidance"
require "./import"

module Burl
  # Finds a note whose guidance a drain doubled, and keeps one of the two
  # versions (plan 280, BUG GUIDANCEDUP AC 3).
  #
  # Before 3ae70bc1 every guidance save gave every line a new id. When
  # both copies had saved, a drain found no line in common and kept every
  # line of both, interleaved, reporting no conflicts. The two versions
  # are the guidance in the drain's tree before it (`pre_import_root`) and
  # in the copy's tree (`theirs_root`, which `import:<id>:consumed` keeps).
  #
  # ## The test
  #
  # A note's guidance rows are doubled when one recorded drain's two
  # versions share no line id, together have exactly the rows' ids, and
  # each version's lines appear in the rows with its text and in its
  # order. And the drain's base (`fork_root`) held non-empty guidance for
  # the note that shares no id with either version: both sides replaced
  # one shared guidance whole, which only a pre-fix save does. Two
  # additions to an empty base interleave the same way and are a correct
  # merge (burl-support, P1). Two pairs that both pass name no version and
  # are reported as ambiguous.
  #
  # ## What it cannot see
  #
  # A base tree that has been compacted away cannot tell a doubling from
  # two additions, so that note is reported and never repaired. Neither
  # is a doubled guidance edited since, or saved again by a pre-fix burl
  # so that every id is new: those get a hint.
  module GuidanceRepair
    # One version of a doubled guidance: its object's hash, its line ids
    # and texts in order, and where it came from in this notebook.
    record Half, hash : String, rows : Array({String, String}), origin : String,
      accepted : Bool

    record Doubled, note_id : Int64, note_stable_id : String, title : String,
      line_count : Int32, halves : {Half, Half}

    # A doubled-looking guidance nothing can repair. `joined_at` names the
    # drain whose versions it holds lines of, and is nil for a guidance
    # only its repeated lines point at.
    record Hint, note_id : Int64, title : String, repeats : Int32, joined_at : String? = nil

    record Ambiguous, note_id : Int64, title : String

    # Two versions a drain joined that the rows are exactly, whose base
    # tree is gone.
    record Unconfirmed, note_id : Int64, title : String, hashes : {String, String}, joined_at : String

    record Scan, doubled : Array(Doubled), ambiguous : Array(Ambiguous),
      unconfirmed : Array(Unconfirmed), hints : Array(Hint), carriers : Int32

    record Applied, note_id : Int64, title : String, kept : Half, removed : Int32, pin : String

    # The shortest hash `--keep` takes: what the dry run prints.
    KEEP_MIN = 12

    # Reads only, so it runs on a handle from `Database.open_reader`, which
    # does not migrate: the dry run must leave an older file's format as
    # it was.
    def self.scan(db : Database) : Scan
      guidance = Guidance.new(db.db)
      drains = db.db.query_all(<<-SQL, as: {String, Bytes, Bytes, Bytes}).map { |(at, f, t, p)| Drain.new(at, Merkle.hex(f), Merkle.hex(t), Merkle.hex(p)) }
        SELECT started_at, fork_root, theirs_root, pre_import_root FROM imports ORDER BY started_at DESC
        SQL
      found = Scan.new([] of Doubled, [] of Ambiguous, [] of Unconfirmed, [] of Hint, 0)
      carriers = 0
      each_carrier(db) do |id, stable_id, title|
        carriers += 1
        rows = guidance.of(id).map { |line| {line.stable_id, line.text} }
        judge(db, guidance, drains, id, stable_id, title, rows, found)
      end
      found.copy_with(carriers: carriers)
    end

    # Removes, in one write window, the rows of the version `keep` does not
    # name, after pinning the live tree as `guidance-repair:<uuid>` so the
    # doubled guidance stays recoverable. The result must hash to the kept
    # version exactly, or the window rolls back.
    def self.apply!(db : Database, keep : String) : Applied
      if keep.size < KEEP_MIN || !keep.matches?(/\A[0-9a-f]+\z/)
        raise Import::Refused.new("--keep takes at least #{KEEP_MIN} lowercase hex characters of a hash the dry run printed")
      end
      matches = [] of {Doubled, Half}
      scanned = scan(db)
      scanned.doubled.each do |found|
        found.halves.each { |half| matches << {found, half} if half.hash.starts_with?(keep) }
      end
      unless matches.size == 1
        # A hash the dry run printed for a doubling it could not confirm
        # (its base tree is gone) is not "not one of the two versions": say
        # what the run found (plan 280 backlog, GUIDANCEREPAIR cosmetics (a)).
        if unconfirmed = scanned.unconfirmed.find { |u| u.hashes.any?(&.starts_with?(keep)) }
          raise Import::Refused.new("#{keep} is one of the two versions in note #{unconfirmed.note_id} " \
                                    "#{unconfirmed.title.inspect}, but the tree before the drain of " \
                                    "#{unconfirmed.joined_at} is gone, so a doubling cannot be told from two " \
                                    "real additions and neither version can be kept by hash; nothing written")
        end
        raise Import::Refused.new("#{keep} is not one of the two versions of any doubled guidance; " \
                                  "run burl-backend repair-guidance #{db.path} to list them")
      end
      found, kept = matches.first
      removed = found.halves.find! { |half| half != kept }
      pin = "guidance-repair:#{UUID.random.hexstring}"
      merkle = db.merkle
      WriteTransaction.open(db.db) do |conn|
        merkle.on_connection(conn) do
          begin
            ReadOnly.check!(conn, found.note_id, ReadOnly::Write::Guidance)
          rescue ex : ReadOnly::Refused
            raise Import::Refused.new(ex.message.to_s)
          end
          merkle.pin!(pin)
          removed.rows.each do |(stable_id, _)|
            conn.exec "DELETE FROM guidance_blocks WHERE stable_id = ?", stable_id
          end
          merkle.touch!(found.note_id)
          now = merkle.hash_of(found.note_id, conn).try { |note| merkle.note_object(note).guidance }
          unless now == kept.hash
            raise Import::Refused.new("note #{found.title.inspect}: the rows left would not be " \
                                      "#{kept.hash[0, KEEP_MIN]}, so nothing was written")
          end
        end
      end
      Applied.new(found.note_id, found.title, kept, removed.rows.size, pin)
    end

    private def self.each_carrier(db : Database, &)
      db.db.query_all(<<-SQL, as: {Int64, String, String}).each { |row| yield *row }
        SELECT id, stable_id, title FROM notes
        WHERE id IN (SELECT note_id FROM guidance_blocks) ORDER BY id
        SQL
    end

    record Drain, at : String, fork : String, theirs : String, pre : String

    record Version, hash : String, lines : Array({String, String}) do
      def ids : Set(String)
        lines.map(&.[0]).to_set
      end
    end

    # What a drain's base says about a pair of versions it joined.
    enum Base
      # Non-empty guidance sharing no id with either version: both sides
      # replaced it whole.
      Replaced
      # No guidance there, or guidance one version kept ids of: the two
      # versions are additions a correct merge interleaves.
      Shared
      # The base tree, or an object on the way to the note, is gone.
      Gone
    end

    record Pair, x : Version, y : Version, at : String, base : Base

    # Sorts one note into `found`: doubled, ambiguous, unconfirmed, a hint,
    # or nothing.
    private def self.judge(db : Database, guidance : Guidance, drains : Array(Drain), id : Int64,
                           stable_id : String, title : String, rows : Array({String, String}), found : Scan) : Nil
      exact, partial = drain_pairs(db.merkle, drains, stable_id, rows)
      confirmed = exact.select(&.base.replaced?).uniq! { |pair| [pair.x.hash, pair.y.hash].sort }
      if confirmed.size == 1
        pair = confirmed.first
        found.doubled << Doubled.new(id, stable_id, title, rows.size, {
          Half.new(pair.x.hash, pair.x.lines, "this file's own before the drain of #{pair.at}", guidance.accepted?(stable_id, pair.x.hash)),
          Half.new(pair.y.hash, pair.y.lines, "arrived with the drain of #{pair.at}", guidance.accepted?(stable_id, pair.y.hash)),
        })
      elsif confirmed.size > 1
        found.ambiguous << Ambiguous.new(id, title)
      elsif gone = exact.find(&.base.gone?)
        found.unconfirmed << Unconfirmed.new(id, title, {gone.x.hash, gone.y.hash}, gone.at)
      elsif joined = partial.find(&.base.replaced?)
        found.hints << Hint.new(id, title, 0, joined.at)
      else
        repeats = rows.map(&.[1]).reject(&.blank?).tally.count { |_, n| n > 1 }
        found.hints << Hint.new(id, title, repeats) if repeats > 0
      end
    end

    # The drains whose two versions of this note share no line id. `exact`
    # holds those the rows are exactly the two of, interleaved, each line
    # with its version's text and in its version's order; `partial` holds
    # the rest whose versions both still have a line in the rows.
    private def self.drain_pairs(store : Merkle, drains : Array(Drain), stable_id : String,
                                 rows : Array({String, String})) : {Array(Pair), Array(Pair)}
      exact, partial = [] of Pair, [] of Pair
      ids = rows.map(&.[0])
      return {exact, partial} unless ids.uniq.size == ids.size
      text = rows.to_h
      present = ids.to_set
      drains.each do |drain|
        x = version(store, guidance_in(store, drain.pre, stable_id)[1]) || next
        y = version(store, guidance_in(store, drain.theirs, stable_id)[1]) || next
        next unless (x.ids & y.ids).empty?
        next if (x.ids & present).empty? || (y.ids & present).empty?
        pair = Pair.new(x, y, drain.at, base(store, drain, stable_id, x, y))
        fits = (x.ids | y.ids).size == ids.size && fits?(x, rows, text) && fits?(y, rows, text)
        (fits ? exact : partial) << pair
      end
      {exact, partial}
    end

    # Every line of `version` is in the rows with its text, in its order.
    private def self.fits?(version : Version, rows : Array({String, String}), text : Hash(String, String)) : Bool
      version.lines.all? { |(id, line)| text[id]? == line } &&
        rows.compact_map { |(id, _)| id if version.ids.includes?(id) } == version.lines.map(&.[0])
    end

    private def self.base(store : Merkle, drain : Drain, stable_id : String, x : Version, y : Version) : Base
      known, hash = guidance_in(store, drain.fork, stable_id)
      return Base::Gone unless known
      shared = version(store, hash)
      return Base::Shared unless shared
      shared.ids.intersects?(x.ids) || shared.ids.intersects?(y.ids) ? Base::Shared : Base::Replaced
    end

    # The guidance object `hash` names, as a version, or nil for no hash,
    # no lines, or an object that is gone or does not parse.
    private def self.version(store : Merkle, hash : String?) : Version?
      return nil unless hash
      lines = store.guidance_object(hash).blocks.map do |block|
        object = store.block_object(block)
        {object.stable_id, object.text}
      end
      Version.new(hash, lines) unless lines.empty?
    rescue Merkle::Error
      nil
    end

    # The guidance hash the note `stable_id` names in the tree at `root`.
    # The first value is false when that cannot be known: the tree, or an
    # object on the way to the note, is gone. A note the tree does not
    # hold, or one with no guidance, is `{true, nil}`.
    private def self.guidance_in(store : Merkle, root : String, stable_id : String) : {Bool, String?}
      store.object(root) || return {false, nil}
      complete = true
      queue = store.root_children(root)
      while hash = queue.pop?
        note = store.note_object?(hash)
        unless note
          complete = false
          next
        end
        return {true, note.guidance} if note.stable_id == stable_id
        queue.concat(note.children)
      end
      {complete, nil}
    rescue Merkle::Error
      {false, nil}
    end
  end
end
