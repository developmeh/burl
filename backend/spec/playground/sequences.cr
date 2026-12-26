require "./harness"

# #408: Import and Conflicts driven through a seeded sequence of
# concurrent operations, and three named pairs nobody had written down.
#
# Every reintegration example before this was a pair somebody imagined,
# and the five bugs of #357-#361 were each a two-copy interleaving nobody
# had imagined. This scenario draws the interleavings from a seeded
# `Random` instead, over the operations a person actually makes, and
# states only ADR-0016 part 6's claims about the result -- nothing
# stronger, and never a byte compare, because history and audit rows
# legitimately differ between any two runs.
#
# ## The claims, and why each is that strong and no stronger
#
# - **No text written on either side is missing from home after a drain,
#   unless a queued conflict row names it.** "Written" is tracked as
#   tokens, unique words each operation writes into a body. A token
#   counts only while it is still in its own side's file at drain time,
#   because that side may have deleted the note or edited the block
#   again. A token, not a whole block, because `Diff3` legitimately
#   merges two edits of one block into text neither side wrote whole.
#   One shape rests on what the engine does rather than on this claim:
#   a subtree deleted on one side against an edit below it on the other.
#   With the MERKLEORPHAN fix no seed in 1-300 fired on it, though
#   nothing counts how often the shape came up. A tree row that carried
#   no text would make this claim fire on a correct merge (burl-support).
# - **A second drain from the consumed root is nothing to do.**
# - **The tree is acyclic, and every parent exists.**
# - **Every hash a queued row names resolves to an object.**
# - **After `compact!`, the merkle tree is consistent and nothing in the
#   store names bytes that are gone.**
#
# ## Bounded
#
# At most two copies, `ROUNDS` rounds of `OPS_PER_ROUND` operations per
# side, on `seed_world`'s seven notes. Each round saves and closes every
# file, so the drains read files at rest, as `Import` requires.
#
# ## The seed
#
# `just check` runs `FIXED_SEED`: the sandbox is no place for a runtime
# lottery (#233). `just scenarios ops-random --seed N` runs any other,
# and leaves its files under `playground-scenarios/ops-random/`. A
# failure names its seed, because `playground_spec.cr` deletes the
# directory and the sandbox discards it anyway.
module Burl::Playground
  # Seed 3 reaches MERKLEORPHAN through two copies. copy2 wraps
  # *Journal* under a note it made and drains first, so home has
  # *Journal* under a parent copy1 lacks. copy1 edited *2026-08-22*, a
  # child of *Journal*, and on master `7194144a` its drain lost that
  # edit: "no text either side wrote is missing from home", with
  # tokcopy18z missing. It is green with the MERKLEORPHAN fix. Chosen
  # from a sweep of seeds 1-100 on master (32 failed, every one
  # MERKLEORPHAN) and 1-300 with the fix (0 failed). A change to the
  # operations, or to anything they read (`Notes#all`'s order, sort
  # keys, the queued rows), changes what a seed draws, so re-check this
  # one then.
  FIXED_SEED = 3_u64

  ROUNDS        = 3
  OPS_PER_ROUND = 4
  FORMATS       = {"markdown", "plain", "todotxt"}

  @@seed : UInt64? = nil

  # Set by `play.cr -- scenarios ... --seed N`; nil means `FIXED_SEED`.
  def self.seed=(seed : UInt64?) : Nil
    @@seed = seed
  end

  def self.seed : UInt64
    @@seed || FIXED_SEED
  end

  # What the play was doing, for a failure that is an exception rather
  # than a claim: the engine raising mid-drain and an operation raising
  # mid-round are different findings.
  @@phase = "setup"

  def self.phase : String
    @@phase
  end

  def self.phase=(phase : String) : Nil
    @@phase = phase
  end

  # One file in the play: home or a copy, with the device id its edits
  # carry (two sides sharing one device id would tie every sort key) and
  # the tokens it has written.
  class Side
    getter name : String
    getter path : String
    getter device : String
    getter written = [] of String

    def initialize(@name : String, @path : String, @device : String)
    end
  end

  # The operations, drawn and applied. One per play, holding the seeded
  # `Random`, so a seed fixes every draw in order.
  class OpPlay
    getter rng : Random::PCG32

    def initialize(@run : Run, seed : UInt64)
      @rng = Random::PCG32.new(seed)
      @tokens = 0
    end

    # A word nothing else contains: `tok<side><n>z`, where the `z` stops
    # `tokhome1z` from matching inside `tokhome12z`.
    def token(side : Side) : String
      @tokens += 1
      "tok#{side.name}#{@tokens}z".tap { |tok| side.written << tok }
    end

    def with_side(side : Side, &) : Nil
      db = Burl::Database.open(side.path)
      begin
        yield db, Burl::Notes.new(db.db, side.device), Burl::Blocks.new(db.db, side.device)
      ensure
        db.save
        db.close
      end
    end

    # One round of a side's operations, in one open of its file.
    def round(side : Side, number : Int32) : Nil
      with_side(side) do |_, notes, blocks|
        OPS_PER_ROUND.times { apply_one(side, number, notes, blocks) }
      end
    end

    OPS = {
      :create, :create, :edit, :edit, :edit, :reorder, :move, :move,
      :delete, :rename, :format, :wrap_move,
    }

    private def apply_one(side : Side, round : Int32, notes : Burl::Notes, blocks : Burl::Blocks) : Nil
      all = notes.all
      op = OPS.sample(@rng)
      op = :create if all.empty?
      Burl::Playground.phase = "round #{round}, #{side.name}, #{op}"
      case op
      when :create
        parent = pick_parent(all)
        tok = token(side)
        notes.create(parent.try(&.id), "n #{tok}", body: tok)
        say side, round, "create \"n #{tok}\" under #{title_of(parent)}"
      when :edit
        note = all.sample(@rng)
        tok = token(side)
        existing = blocks.of(note.id)
        if existing.empty?
          blocks.append(note.id, tok)
          say side, round, "edit #{note.title.inspect}: a first block #{tok}"
        else
          block = existing.sample(@rng)
          blocks.set_text(block.stable_id, "#{block.text} #{tok}")
          say side, round, "edit #{note.title.inspect}: append #{tok} to a block"
        end
      when :reorder
        # Among its siblings, as the editor's Alt+Up/Alt+Down does: a
        # `Notes#move` to the same parent with a key in another gap.
        # (`Blocks#reorder` has no production caller and takes ordinals.)
        candidates = all.select { |n| all.count { |m| m.parent_id == n.parent_id } >= 2 }
        return apply_create(side, round, notes, all) if candidates.empty?
        note = candidates.sample(@rng)
        siblings = all.select { |n| n.parent_id == note.parent_id && n.id != note.id }.sort_by(&.sort_key)
        gap = @rng.rand(siblings.size + 1)
        lower = gap.zero? ? nil : siblings[gap - 1].sort_key
        key = notes.sort_key_between(lower, siblings[gap]?.try(&.sort_key), under: note.parent_id)
        notes.move(note.id, note.parent_id, key)
        say side, round, "reorder #{note.title.inspect} to sibling gap #{gap}"
      when :move
        note = all.sample(@rng)
        parent = pick_parent(all - subtree(notes, note))
        notes.move(note.id, parent.try(&.id), notes.next_sort_key(parent.try(&.id)))
        say side, round, "move #{note.title.inspect} under #{title_of(parent)}"
      when :delete
        # Keep a world to operate on: a delete takes its subtree with it,
        # so it is drawn only from notes whose loss leaves four or more.
        deletable = all.select { |n| all.size - subtree(notes, n).size >= 4 }
        return apply_create(side, round, notes, all) if deletable.empty?
        note = deletable.sample(@rng)
        notes.delete(note.id)
        say side, round, "delete #{note.title.inspect} and its subtree"
      when :rename
        note = all.sample(@rng)
        title = "r #{@tokens += 1} #{side.name}"
        notes.rename(note.id, title)
        say side, round, "rename #{note.title.inspect} to #{title.inspect}"
      when :format
        note = all.sample(@rng)
        format = (FORMATS.to_a - [note.format]).sample(@rng)
        notes.set_format(note.id, format)
        say side, round, "format #{note.title.inspect} -> #{format}"
      when :wrap_move
        # MERKLEORPHAN's shape: a note made this round, and a note with
        # children moved under it.
        parents = all.select { |n| !notes.children(n.id).empty? }
        return apply_create(side, round, notes, all) if parents.empty?
        moved = parents.sample(@rng)
        tok = token(side)
        wrapper = notes.create(pick_parent(all - subtree(notes, moved)).try(&.id), "w #{tok}", body: tok)
        notes.move(moved.id, wrapper.id, notes.next_sort_key(wrapper.id))
        say side, round, "wrap #{moved.title.inspect} under new \"w #{tok}\""
      end
    end

    private def apply_create(side : Side, round : Int32, notes : Burl::Notes, all : Array(Burl::Note)) : Nil
      parent = pick_parent(all)
      tok = token(side)
      notes.create(parent.try(&.id), "n #{tok}", body: tok)
      say side, round, "create \"n #{tok}\" under #{title_of(parent)}"
    end

    # A parent from `pool`, or the top level a quarter of the time.
    private def pick_parent(pool : Array(Burl::Note)) : Burl::Note?
      return nil if pool.empty? || @rng.rand(4) == 0
      pool.sample(@rng)
    end

    private def subtree(notes : Burl::Notes, root : Burl::Note) : Array(Burl::Note)
      found = [root]
      queue = [root.id]
      while id = queue.shift?
        notes.children(id).each do |child|
          found << child
          queue << child.id
        end
      end
      found
    end

    private def title_of(note : Burl::Note?) : String
      note ? note.title.inspect : "the top level"
    end

    private def say(side : Side, round : Int32, line : String) : Nil
      @run.say "r#{round} #{side.name}: #{line}"
    end
  end

  # Every note's body in a database, joined: where a token is looked for.
  def self.all_text(db : Burl::Database) : String
    Burl::Notes.new(db.db).all.map(&.body).join("\n")
  end

  def self.text_at(path : String) : String
    db = Burl::Database.open(path)
    begin
      all_text(db)
    ensure
      db.close
    end
  end

  # The tokens a side wrote that are still in its file.
  def self.standing(side : Side) : Array(String)
    text = text_at(side.path)
    side.written.select { |tok| text.includes?(tok) }
  end

  # Every parent a note names exists, and no note is its own ancestor.
  def self.tree_faults(db : Burl::Database) : Array(String)
    parents = {} of Int64 => Int64?
    Burl::Notes.new(db.db).all(including_views: true).each { |n| parents[n.id] = n.parent_id }
    faults = [] of String
    parents.each do |id, parent|
      if parent && !parents.has_key?(parent)
        faults << "note #{id} names parent #{parent}, which does not exist"
        next
      end
      seen = Set{id}
      at = parent
      while at
        if seen.includes?(at)
          faults << "note #{id} is its own ancestor"
          break
        end
        seen << at
        at = parents[at]?
      end
    end
    faults
  end

  # Hashes a pending row names that are not in `objects`.
  def self.unresolved_conflict_hashes(db : Burl::Database) : Array(String)
    missing = [] of String
    db.db.query(<<-SQL) do |rs|
      SELECT c.id || ' ' || h.col
        FROM merge_conflicts c
        JOIN (SELECT id, 'base' AS col, base_hash AS hash FROM merge_conflicts
              UNION ALL SELECT id, 'mine', mine_hash FROM merge_conflicts
              UNION ALL SELECT id, 'theirs', theirs_hash FROM merge_conflicts) h
          ON h.id = c.id
       WHERE c.resolved_at IS NULL
         AND h.hash IS NOT NULL
         AND h.hash NOT IN (SELECT hash FROM objects)
      SQL
      rs.each { missing << rs.read(String) }
    end
    missing
  end

  # The text every pending row carries, where a token a drain did not
  # apply may legitimately be instead of in a body.
  def self.conflict_text(db : Burl::Database) : String
    db.pending_conflicts.flat_map { |row| [row.base_text, row.mine_text, row.theirs_text] }.compact.join("\n")
  end

  # The checks every drain is followed by, on home open after it.
  #
  # The hash claim goes first: reading a queued row's text
  # (`pending_conflicts`) raises `Merkle::Error` on a hash with no object,
  # so after the text claim it could never fail by name.
  def self.after_drain(run : Run, db : Burl::Database, carried : Array(String), copy : String) : Nil
    run.eq "after draining #{copy}, every hash a queued row names resolves",
      unresolved_conflict_hashes(db), [] of String
    run.eq "after draining #{copy}, the tree is acyclic and every parent exists",
      tree_faults(db), [] of String
    text = all_text(db)
    queued = conflict_text(db)
    missing = carried.reject { |tok| text.includes?(tok) || queued.includes?(tok) }
    run.eq "after draining #{copy}, no text either side wrote is missing from home " \
           "unless a queued conflict names it", missing, [] of String
  end

  # The play itself, as a function of the seed, so the scenario and a
  # sweep run the identical thing.
  def self.play_ops(run : Run, seed : UInt64) : Nil
    play = OpPlay.new(run, seed)
    rng = play.rng
    home = Side.new("home", run.path("parent.burl"), "playhome")
    seed_world(home.path)
    copies = (1..(rng.rand(2) + 1)).map do |i|
      Side.new("copy#{i}", run.path("copy#{i}.burl"), "playcopy#{i}").tap { |c| publish(home.path, c.path) }
    end
    run.say "seed #{seed}: home and #{copies.size} cop#{copies.size == 1 ? "y" : "ies"}"

    sides = [home] + copies
    (1..ROUNDS).each do |round|
      sides.shuffle(rng).each { |side| play.round(side, round) }
    end

    order = copies.shuffle(rng)
    run.say "drain order: #{order.map(&.name).join(", ")}"
    order.each do |copy|
      Burl::Playground.phase = "draining #{copy.name}"
      carried = standing(copy) + standing(home) + copies.reject(&.same?(copy)).flat_map { |c| standing_at(c, home) }
      play.with_side(home) do |db, _, _|
        db.import_from!(copy.path)
        after_drain(run, db, carried.uniq, copy.name)
      end
    end

    Burl::Playground.phase = "resolving"
    play.with_side(home) do |db, _, _|
      pending = db.pending_conflicts
      run.say "#{pending.size} queued row(s) to resolve"
      pending.each do |row|
        choices = [Burl::Conflicts::Resolution::Mine, Burl::Conflicts::Resolution::Theirs]
        choices << Burl::Conflicts::Resolution::Edited unless row.scalar || row.view
        choice = choices.sample(rng)
        edited = choice.edited? ? "#{row.theirs_text} #{play.token(home)}" : nil
        begin
          db.resolve_conflict!(row.id, choice, edited)
        rescue refused : Burl::Conflicts::Refused
          # An answer, not a fault: theirs would put a note under its own
          # descendant. A person told so keeps the arrangement they have.
          run.say "row #{row.id}: #{choice} refused (#{refused.reason}), resolved as mine"
          db.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
        end
      end
      run.eq "every queued row is resolved", db.pending_conflict_count, 0
      run.eq "after resolving, the tree is acyclic and every parent exists",
        tree_faults(db), [] of String
    end

    Burl::Playground.phase = "second drains"
    order.each do |copy|
      play.with_side(home) do |db, _, _|
        run.is "a second drain of #{copy.name} from the consumed root is nothing to do",
          db.import_from!(copy.path).nothing_to_do
      end
    end

    Burl::Playground.phase = "compacting"
    play.with_side(home) do |db, _, _|
      db.compact!
      run.coherent(db)
    end
  end

  # Text a copy already drained into home: what home holds of it now,
  # which a later drain must not lose either.
  def self.standing_at(copy : Side, home : Side) : Array(String)
    text = text_at(home.path)
    copy.written.select { |tok| text.includes?(tok) }
  end

  scenario "ops-random",
    "a seeded sequence of creates, edits, reorders, moves, deletes, renames, format changes and " \
    "wrap-moves on home and its copies drains with nothing lost (#408)" do |run|
    seed = Burl::Playground.seed
    Burl::Playground.phase = "setup"
    begin
      play_ops(run, seed)
    rescue ex : Failed
      raise Failed.new("#{ex.message}\n#{replay(run, seed)}")
    rescue ex
      trace = ex.backtrace?.try(&.first(8).join("\n      ")) || "(no backtrace)"
      raise Failed.new("#{run.name}: raised #{ex.class} during #{Burl::Playground.phase}: #{ex.message}\n" \
                       "      #{trace}\n#{replay(run, seed)}")
    end
  end

  # ------------------------------------------------------------------
  # Three named pairs (#408). Every fixture before these published once
  # (import_spec.cr), moved a note on one side only (conflicts_spec.cr),
  # and never compacted a copy before it drained.
  # ------------------------------------------------------------------

  scenario "two-lineages",
    "two copies published from one home each drain home, and home drains back out into both" do |run|
    home = run.path("parent.burl")
    copy_a = run.path("copy-a.burl")
    copy_b = run.path("copy-b.burl")
    seed_world(home)
    publish(home, copy_a)
    publish(home, copy_b)
    run.with_file(home) do |db, _, _|
      run.eq "home has published two lineages",
        db.db.scalar("SELECT count(*) FROM published_copies WHERE is_copy = 0"), 2
    end

    run.with_file(copy_a) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Old idea"), "rewritten on copy a")
      notes.create(nil, "Written on a", body: "only copy a has this")
    end
    run.with_file(copy_b) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Burl history"), "rewritten on copy b")
      notes.create(nil, "Written on b", body: "only copy b has this")
    end

    {copy_a, copy_b}.each do |copy|
      run.with_file(home) do |db, _, _|
        result = db.import_from!(copy)
        run.not "#{File.basename(copy)} drains home", result.nothing_to_do
        run.eq "and queues nothing", result.conflict_count, 0
        run.coherent(db)
      end
    end
    run.with_file(home) do |db, _, _|
      run.eq "home holds copy a's edit", body_of(db, "Old idea"), "rewritten on copy a"
      run.eq "and copy b's", first_line(body_of(db, "Burl history")), "rewritten on copy b"
      run.is "and both new notes", has_note?(db, "Written on a") && has_note?(db, "Written on b")
    end
    {copy_a, copy_b}.each do |copy|
      run.with_file(home) do |db, _, _|
        run.is "a second drain of #{File.basename(copy)} into home is nothing to do",
          db.import_from!(copy).nothing_to_do
      end
    end

    # The other way: each copy takes what the other lineage brought home.
    {copy_a, copy_b}.each do |copy|
      run.with_file(copy) do |db, _, _|
        result = db.import_from!(home)
        run.not "home drains out into #{File.basename(copy)}", result.nothing_to_do
        run.eq "and queues nothing", result.conflict_count, 0
        run.coherent(db)
      end
      run.with_file(copy) do |db, _, _|
        run.is "#{File.basename(copy)} now holds both new notes",
          has_note?(db, "Written on a") && has_note?(db, "Written on b")
        run.eq "and both edits", {body_of(db, "Old idea"), first_line(body_of(db, "Burl history"))},
          {"rewritten on copy a", "rewritten on copy b"}
      end
    end
    run.tail_names "home's polyglot tail names copy b's note", home, "Written on b"
  end

  scenario "move-two-parents",
    "one note moved under two different parents, one on each side, lands under one of them, once" do |run|
    home = run.path("parent.burl")
    copy = run.path("copy.burl")
    seed_world(home)
    publish(home, copy)

    run.with_file(home) do |db, notes, _|
      notes.move(note_titled(db, "Old idea").id, note_titled(db, "Journal").id,
        notes.next_sort_key(note_titled(db, "Journal").id))
    end
    run.with_file(copy) do |db, notes, _|
      notes.move(note_titled(db, "Old idea").id, note_titled(db, "Home").id,
        notes.next_sort_key(note_titled(db, "Home").id))
    end

    run.with_file(home) do |db, notes, _|
      db.import_from!(copy)
      run.eq "the note is at home exactly once",
        notes.all.count { |n| n.title == "Old idea" }, 1
      parent = notes.find(note_titled(db, "Old idea").parent_id.not_nil!).try(&.title)
      run.is "under one of the two parents it was given", {"Journal", "Home"}.includes?(parent)
      run.eq "the tree is acyclic and every parent exists", tree_faults(db), [] of String
      run.eq "every hash a queued row names resolves", unresolved_conflict_hashes(db), [] of String
      run.coherent(db)
    end

    # If the drain asked rather than chose, theirs is the copy's parent.
    run.with_file(home) do |db, notes, _|
      sid = note_titled(db, "Old idea").stable_id
      rows = db.pending_conflicts.select { |row| row.note_stable_id == sid }
      rows.each { |row| db.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Theirs) }
      parent = notes.find(note_titled(db, "Old idea").parent_id.not_nil!).try(&.title)
      run.is "resolved, or left as the drain chose, the note is under one of the two",
        {"Journal", "Home"}.includes?(parent)
      run.say "#{rows.size} row(s) named the note; it is under #{parent}"
      run.is "a second drain is nothing to do", db.import_from!(copy).nothing_to_do
    end
  end

  scenario "compact-both-ends",
    "a copy carried across compact! on both ends still drains, with both sides' edits" do |run|
    home = run.path("parent.burl")
    copy = run.path("copy.burl")
    seed_world(home)
    copy_id = publish(home, copy)

    run.with_file(home) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Old idea"), "rewritten at home")
      notes.create(nil, "Written at home", body: "home has this")
    end
    run.with_file(copy) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Burl history"), "rewritten on the copy")
      notes.create(nil, "Written on the copy", body: "the copy has this")
    end

    # As hard as the policy goes: every history root pruned on both ends.
    {home, copy}.each do |path|
      run.with_file(path) do |db, _, _|
        db.compact!(history_keep: 0, history_max_age_days: 0)
        run.coherent(db)
      end
    end
    run.with_file(home) do |db, _, _|
      run.not "home's fork pin survives its compaction",
        db.merkle.root_hash_named("fork:#{copy_id}").nil?
    end

    run.with_file(home) do |db, _, _|
      result = db.import_from!(copy)
      run.not "the compacted copy drains into the compacted home", result.nothing_to_do
      run.eq "and queues nothing", result.conflict_count, 0
      run.coherent(db)
    end
    run.with_file(home) do |db, _, _|
      run.eq "home kept its own edit", body_of(db, "Old idea"), "rewritten at home"
      run.eq "and has the copy's", first_line(body_of(db, "Burl history")), "rewritten on the copy"
      run.is "and both new notes", has_note?(db, "Written at home") && has_note?(db, "Written on the copy")
      run.is "a second drain is nothing to do", db.import_from!(copy).nothing_to_do
      db.compact!
      run.coherent(db)
    end
    run.tail_names "home's polyglot tail names the copy's note", home, "Written on the copy"
  end

  # The seed, and the last of the narration, for a failure: the spec
  # deletes the files, so this is all a reader of the sandbox log gets.
  def self.replay(run : Run, seed : UInt64) : String
    told = run.log.reject(&.starts_with?("  ok")).last(16).join("\n")
    "  seed #{seed}: replay with `just scenarios ops-random --seed #{seed}`\n" \
    "  the play so far (last 16 steps):\n#{told}"
  end

  def self.first_line(body : String) : String
    body.lines.first? || ""
  end
end
