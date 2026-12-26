require "./import"

module Burl
  # A fork drained into a copy that did not make it (plan 2028, REVIEW 2526
  # option A; design note 2545, Revision 3). Home's record of a fork, its
  # `published_copies` row and `fork:<copy_id>` pin, lives only in the file
  # that made the fork, and no sync carries it. A copy that synced with that
  # file still holds the notes the fork was taken from, so the fork's own
  # base can stand in for the record, once this copy has vouched for it.
  #
  # This runs only after `.discover_base` has refused, and only for a fork
  # this copy holds no record of. The copy that made the fork holds one, so
  # even a file stripped of the rows its own drain needs gets today's
  # refusal there, never a second record.
  module Import
    # Drawn in the file browser's hint line, after `could not use <file>: `,
    # so it keeps to `.discover_base`'s budget of about 100 characters.
    FORK_NOT_HERE = "this copy lacks lines that fork started from: " \
                    "import it where it was made, or sync with that copy first"

    # A vouched base: the fork's copy id and the tree.
    record Vouched, copy_id : String, tree : String

    # The base a fork brings for itself, or a refusal. `claims` is theirs'
    # `is_copy = 1` rows (copy id, the tree the fork was written as) and
    # `pins` theirs' named roots by name. `theirs` reads the fork's objects,
    # `theirs_root` is its live tree, and `conn` is home's.
    #
    # A claim this copy holds any record of is skipped: it is this copy's
    # own fork, or one it already took back, and that drain's base comes from
    # the record or not at all.
    #
    # Each other claim offers two trees: its `fork:` pin, which advances when
    # the copy that made the fork drains it, then the tree it was written as,
    # which never moves. The newer tree first, for a smaller diff, which
    # matters for #430: an older base reads more of home's notes as "mine
    # changed" and loses a deletion the fork made to one of them. Each is
    # offered only when theirs holds its root.
    #
    # `refusal` is `.discover_base`'s. It is raised again unchanged when no
    # checked note of any offered tree is a note here: that file is
    # unrelated, and today's sentence is the right one.
    def self.vouched_base(conn : DB::Connection, theirs : Merkle, theirs_root : String,
                          claims : Array({String, String}), pins : Hash(String, String),
                          refusal : NoCommonRoot) : Vouched
      # The note whose guidance the drain never takes back, either way
      # (`Pass#guidance_writable?`, `.unplace`'s `from_home`).
      from_home = theirs_pins(theirs, theirs_root)["guidance_from_home"]?
      related = false
      claims.each do |(copy_id, written)|
        next if Copies.known?(conn, copy_id)                             # rule:vouchknown
        [pins["fork:#{copy_id}"]?, written].compact.uniq!.each do |tree| # rule:vouchorder
          next unless theirs.object_kind(tree) == "root"
          case vouch(conn, theirs, tree, from_home)
          in .vouched?   then return Vouched.new(copy_id, tree)
          in .unrelated? then next
          in .partial?   then related = true
          end
        end
      end
      raise Refused.new(FORK_NOT_HERE) if related
      raise refusal
    end

    # What one tree's notes are to this copy.
    enum Vouch
      Vouched   # every checked note is one this copy's trees reach, whole
      Partial   # some checked note is a note here, but not every one is reached
      Unrelated # no checked note is a note here
    end

    # Whether this copy can vouch for `tree` as a base it held.
    #
    # Only a whole note object vouches. Line ids, and lines alone, are what a
    # link shares: a base vouched for by them can be forged from one link
    # (burl-forkbreak, H1-H4). A note object's hash covers every field of the
    # note, every line's text and its children's hashes, so it can only be
    # produced by holding the whole note and everything under it.
    #
    # The notes checked are the tree's top-level notes, which in a fork is
    # the forked note, and the children of the fork's own folder, the linked
    # notes. Checking a note checks its subtree. The folder is a top-level
    # note titled `Fork::LINKED_FOLDER` that is not a note here: only the fork
    # has it, its own fields merge nothing here, and its children are each
    # checked whole.
    #
    # A checked note vouches when one of this notebook's own trees reaches
    # the hash it has with the fields a fork writes for itself replaced by
    # this copy's current ones (`.as_here`):
    #
    # - its parent: a fork puts the forked note at its top, and the linked
    #   notes in the folder;
    # - a linked note's sort key too: the fork orders the folder for itself.
    #   Parent and sort key are a note's place (`FORK_PLACEMENT`), which the
    #   merge already treats as the fork's own while a linked note stays in
    #   the folder;
    # - its guidance, for the note theirs names `guidance_from_home` only: a
    #   fork writes the cascade above the forked note onto it, read-only,
    #   and the drain never takes it back.
    #
    # Every other field is hashed as the base has it. Children are never
    # replaced. The place and guidance are this copy's current ones, so a move
    # or re-guiding here since the fork still matches, and never reaches the
    # merge: the merge keeps the forked and linked notes' places as this copy's
    # (`fork_placement`). A note this copy has deleted has no current place and
    # refuses. One this copy has since edited still vouches through history
    # until compaction drops that version.
    private def self.vouch(conn : DB::Connection, theirs : Merkle, tree : String, from_home : String?) : Vouch
      checked = [] of {String, String, Bool}
      theirs.root_children(tree).each do |hash|
        top = theirs.note_object(hash)
        if top.title == Fork::LINKED_FOLDER && !note_here?(conn, top.stable_id) # rule:vouchfolder
          top.children.each { |child| checked << {child, theirs.note_object(child).stable_id, true} }
        else
          checked << {hash, top.stable_id, false}
        end
      end
      return Vouch::Unrelated if checked.none? { |(_, sid, _)| note_here?(conn, sid) } # rule:vouchunrelated
      # A note not here, or not rewritable, has no hash: nil is never reached.
      wanted = checked.map { |(hash, sid, linked)| as_here(conn, theirs, hash, sid, linked, sid == from_home) }
      reached = reached_objects(conn, wanted.compact)
      wanted.all? { |hash| reached.includes?(hash) } ? Vouch::Vouched : Vouch::Partial # rule:vouchreached
    end

    private def self.note_here?(conn : DB::Connection, stable_id : String) : Bool
      !conn.query_one?("SELECT 1 FROM notes WHERE stable_id = ?", stable_id, as: Int64).nil?
    end

    # The hash theirs' note object `hash` has with its parent, a `linked`
    # note's sort key, and with `guidance` its guidance, replaced by this
    # copy's current ones. Nil when the note is not here, or its object is
    # one this build cannot rewrite.
    private def self.as_here(conn : DB::Connection, theirs : Merkle, hash : String, sid : String,
                             linked : Bool, guidance : Bool) : String?
      Merkle.settle(conn)
      row = conn.query_one?(<<-SQL, sid, as: {String?, String, String}) || return nil
        SELECT p.stable_id, n.sort_key, lower(hex(nh.hash))
        FROM notes n LEFT JOIN notes p ON p.id = n.parent_id JOIN note_hashes nh ON nh.note_id = n.id
        WHERE n.stable_id = ?
        SQL
      parent, sort_key, live = row
      body = theirs.object(hash) || return nil
      edges = theirs.edges_of(hash)
      body = with_place(body, parent, linked ? sort_key : nil)                                          # rule:vouchparent
      body, edges = with_guidance(body, edges, Merkle.new(conn).note_object(live).guidance) if guidance # rule:vouchguidance
      Merkle.digest(Merkle.preimage(body, edges))
    rescue Merkle::Error | ArgumentError | IndexError
      nil
    end

    # A netstring's end, from its start at `at`: the index after its comma.
    private def self.net_end(bytes : Bytes, at : Int32) : Int32
      colon = bytes.index(':'.ord.to_u8, at) || raise ArgumentError.new("no netstring at #{at}")
      length = String.new(bytes[at, colon - at]).to_i
      raise ArgumentError.new("no netstring at #{at}") unless bytes[colon + 1 + length]? == ','.ord.to_u8
      colon + 1 + length + 1
    end

    # An optional field's end (`-`, or `+` and a netstring).
    private def self.opt_end(bytes : Bytes, at : Int32) : Int32
      bytes[at] == '-'.ord.to_u8 ? at + 1 : net_end(bytes, at + 1)
    end

    private def self.opt(value : String?) : String
      value ? "+#{value.bytesize}:#{value}," : "-"
    end

    # The note body's fields up to its guidance marker, in
    # `Merkle.serialize_note`'s order: tag, stable id, parent, sort key,
    # title, format, extension, icon, rich spans, archived. Returns where the
    # parent starts and ends, and where the marker is.
    private def self.fields(bytes : Bytes) : {Int32, Int32, Int32}
      at = net_end(bytes, net_end(bytes, 0))
      parent_end = opt_end(bytes, at)
      after_format = net_end(bytes, net_end(bytes, net_end(bytes, parent_end)))
      marker = net_end(bytes, opt_end(bytes, opt_end(bytes, opt_end(bytes, after_format))))
      {at, parent_end, marker}
    end

    # The body with its parent replaced, and its sort key too when one is
    # given. The sort key is the netstring right after the parent.
    private def self.with_place(body : String, parent : String?, sort_key : String?) : String
      bytes = body.to_slice
      at, parent_end, _ = fields(bytes)
      rest = parent_end
      key = ""
      if sort_key
        rest = net_end(bytes, parent_end)
        key = "#{sort_key.bytesize}:#{sort_key},"
      end
      String.new(bytes[0, at]) + opt(parent) + key + String.new(bytes[rest, bytes.size - rest])
    end

    # The guidance marker is `+` with the guidance object as edge 0, or `-`
    # with no such edge (`Merkle.serialize_note`).
    private def self.with_guidance(body : String, edges : Array(String), guidance : String?) : {String, Array(String)}
      bytes = body.to_slice
      _, _, marker = fields(bytes)
      had = bytes[marker] == '+'.ord.to_u8
      raise ArgumentError.new("no guidance marker") unless had || bytes[marker] == '-'.ord.to_u8
      rest = had ? edges[1..] : edges
      text = String.new(bytes[0, marker]) + (guidance ? "+" : "-") + String.new(bytes[marker + 1, bytes.size - marker - 1])
      {text, guidance ? [guidance] + rest : rest}
    end

    # Which of `hashes` one of this notebook's own trees reaches: its live
    # tree, its history and checkpoints, and the versions its note log keeps.
    #
    # Holding an object is not enough. An upload stores its objects before
    # its drain, and one that is refused leaves them until a GC. Pins are
    # left out for the same reason: `sync-up:` pins name an upload in
    # flight, `import:` pins name trees a drain received, and the `fork:` and
    # `fork-written:` pins a vouched drain writes name the fork's trees. What
    # this copy took from a drain is in its live tree and its history anyway.
    #
    # One walk of every tree this notebook keeps, about what a compaction's
    # mark costs, and only on a drain that reached `.vouched_base`.
    private def self.reached_objects(conn : DB::Connection, hashes : Array(String)) : Set(String)
      found = Set(String).new
      return found if hashes.empty?
      conn.query_each(<<-SQL, hashes.uniq.to_json) { |rs| found << rs.read(String) }
        WITH RECURSIVE reachable(hash) AS (
            SELECT hash FROM merkle_roots WHERE kind IN ('live', 'history', 'checkpoint') -- rule:vouchroots
            UNION
            SELECT version FROM note_log WHERE version IS NOT NULL
            UNION
            SELECT e.child_hash FROM object_edges e JOIN reachable r ON e.parent_hash = r.hash
        )
        SELECT lower(hex(hash)) FROM reachable WHERE lower(hex(hash)) IN (SELECT value FROM json_each(?))
        SQL
      found
    end
  end
end
