require "db"
require "./sort_key"
require "./device_id"
require "./write_transaction"

module Burl
  # A note's guidance for a model (#525).
  #
  # ## What this is, and what it deliberately is not
  #
  # #525 is a cascading `CLAUDE.md` living inside the notebook: a note
  # can carry instructions for an agent, they cascade to its children,
  # they travel with the file, and they are inert until a person accepts
  # them. **Almost none of that is here.** There is no acceptance, no
  # cascade, no `enable` pin, no MCP tool and no UI. This slice is
  # storage, drain and revert — the three that had to be answered before
  # any of the rest was worth building — and this class exists to give
  # them a real verb:
  #
  # > can an object hung off a note by a named field **three-way merge
  # > on a drain**, and **be reverted by `Checkout`**?
  #
  # Both answers are yes, which is what Paul's 2026-09-21 ruling to land
  # this shape rests on.
  #
  # ## Why guidance is not a child note
  #
  # It was going to be, for the merge tooling, and Paul ruled against it
  # on 2026-09-12:
  #
  # > a child note has too many additional features that an agent using
  # > the direct spec of the tool could configure incorrectly or
  # > maliciously
  #
  # A guidance *note* would be a tree node with the whole MCP write
  # surface on it — rename, move, set an icon, change a format, give it
  # children, reorder it — so an agent working from the tool schemas
  # alone could reshape the thing holding the instructions it is about
  # to follow, without doing anything the schemas call wrong. On a
  # feature whose entire subject is instructions a model will obey, that
  # is the cost that mattered, and it is a larger one than the exclusion
  # bookkeeping a note would also have cost.
  #
  # ## Lines, for the same reason a body is lines
  #
  # Guidance is a list of `guidance_blocks` rows, one per line, in
  # `ordinal` order — `Blocks`' shape exactly, and its members hash as
  # ordinary `Merkle::BLOCK_TAG` objects. **That is the whole reason
  # this shape was chosen over a scalar field on the note.** A scalar
  # merges the way `icon` merges: whole-value, last writer wins — which
  # on prose silently discards one side's edits. Blocks merge line by
  # line through the machinery `Import` already has.
  #
  # ## What it does NOT re-mint, and why that matters here
  #
  # `#set` replaces every line and mints a fresh `stable_id` for each.
  # For a merge fixture that is the *wrong* verb to reach for by
  # habit — two sides that each re-mint identities have no line in
  # common and the three-way tiers never fire. `#set_line` is the
  # editor-shaped edit that keeps a line's identity, and it is what a
  # drain spec wants. The same distinction `Blocks#set_body` and
  # `Blocks#set_text` draw, for the same reason.
  class Guidance
    class Error < Exception; end

    record Line,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    def initialize(@db : Merkle::Session, @device_id : String = DeviceId.current,
                   merkle : Merkle? = nil)
      @merkle = merkle || Merkle.new(@db)
    end

    # One note's guidance, in order. Empty for a note carrying none,
    # which is the same answer as a note whose guidance was deleted —
    # the two are one state, and `Merkle#guidance_blob` returns nil for
    # both so they hash identically.
    def of(note_id : Int64) : Array(Line)
      lines = [] of Line
      @db.query(<<-SQL, note_id) do |rs|
        SELECT stable_id, ordinal, text, rich_spans FROM guidance_blocks
        WHERE note_id = :note_id ORDER BY ordinal
        SQL
        rs.each do
          lines << Line.new(rs.read(String), rs.read(String),
            rs.read(String), rs.read(String?))
        end
      end
      lines
    end

    def text(note_id : Int64) : String
      of(note_id).map(&.text).join("\n")
    end

    # Replace a note's guidance wholesale. Every line gets a new
    # `stable_id`: this is the "paste a new document in" verb, not the
    # "edit a line" one. See the class header on why that matters for a
    # merge fixture.
    def set(note_id : Int64, lines : Array(String)) : Nil
      WriteTransaction.open(@db) do |conn|
        conn.exec "DELETE FROM guidance_blocks WHERE note_id = :id", note_id
        previous = nil.as(String?)
        lines.each do |line|
          previous = SortKey.key_between(previous, nil, @device_id)
          conn.exec(<<-SQL, note_id, previous, line, UUID.random.hexstring)
            INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        end
      end
      @merkle.touch!(note_id)
    end

    # Rewrite one line, keeping its identity — the edit a person makes.
    # This is what lets two sides diverge on a line the base also had,
    # which is the only way the three-way tiers are reachable at all.
    def set_line(stable_id : String, text : String) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = conn.query_one?("SELECT note_id FROM guidance_blocks WHERE stable_id = :sid",
          stable_id, as: Int64) || raise Error.new("no guidance line #{stable_id}")
        conn.exec "UPDATE guidance_blocks SET text = :text WHERE stable_id = :sid", text, stable_id
        id
      end
      @merkle.touch!(note_id)
    end

    # Rewrite one line's text **and** its formatting in one window --
    # the resolver's call (#525, and #506's argument transplanted
    # unchanged).
    #
    # `Blocks#set_text`'s three-argument form exists because a span is a
    # byte offset into the text beside it, so on a line whose text is
    # being replaced the two columns are one value: writing them as two
    # transactions publishes a moment -- and, if the second never comes,
    # a file -- where the old spans sit over the new words. That is not
    # an annoyance, it is bold over characters nobody styled.
    #
    # Guidance rows carry `rich_spans` for exactly the reason `#to_v23`
    # gives: the shapes are identical so the *merge* can be the same
    # code. The resolver is the other half of that, and without this
    # overload taking theirs on a guidance line would drop theirs' spans
    # and leave mine's over theirs' words -- #506 reintroduced in the
    # new set, by the half of the path that was not copied.
    def set_line(stable_id : String, text : String, rich_spans : String?) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = conn.query_one?("SELECT note_id FROM guidance_blocks WHERE stable_id = :sid",
          stable_id, as: Int64) || raise Error.new("no guidance line #{stable_id}")
        conn.exec "UPDATE guidance_blocks SET text = :text, rich_spans = :rich_spans WHERE stable_id = :sid",
          text, rich_spans, stable_id
        id
      end
      @merkle.touch!(note_id)
    end
  end
end
