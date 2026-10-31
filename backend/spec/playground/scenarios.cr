require "uri"
require "./harness"

# The named scenarios (#221). Read `harness.cr` first for why they live
# here rather than in `play.cr` or in a spec file, and for the #205 gate
# every one of them has to clear.
#
# ## What is deliberately *not* here
#
# `backend/spec/import_spec.cr` gained unit specs for generation-2 copies
# and `cp` siblings with #218/#219 (commit 177482e), and they are not
# repeated. That suite owns the question "does the lineage join pick the
# right row"; these own "does the app still work when the same thing
# happens to files on a disk". The difference is not decoration -- every
# scenario below closes and reopens each database between steps, so a
# drain that only ever existed inside one connection's transaction fails
# here and passes there, and every one of them asserts the polyglot lean
# tail, which does not exist until something calls `#save`.
#
# ## The shape they all share
#
# Home is `parent.burl` and is the only file made with `Database.create`.
# Everything else is produced by a burl verb (`publish_copy_to`,
# `save_copy_to`) or by `cp`, because the point is what those verbs
# stamp. Files are named after their role in the lineage rather than
# after devices, since two of these have three generations and "laptop"
# stops helping at that depth.
module Burl::Playground
  # `notes` as it stood before `Burl::Migrate`'s 0 -> 1 step, read at
  # compile time the way `migrate_spec.cr` and `Database::SCHEMA_SQL`
  # both read theirs -- a fixture read off disk at runtime would pass or
  # fail depending on where the binary was run from, and `play.cr` runs
  # this from the repo root while the spec runs it from `backend/`.
  #
  # Namespaced rather than top-level so it can coexist with
  # `migrate_spec.cr`'s constant of the same name in one spec binary.
  SCHEMA_V0_SQL = {{ read_file("#{__DIR__}/../fixtures/schema_v0.sql") }}

  # A small world with links, a tree, and three formats, made the way a
  # person makes one. Every scenario starts from this so that a drain has
  # something to carry that is not all markdown: the merge tiers are
  # defined over blocks, and `todotxt` and `richtext` notes split into
  # blocks like any other -- which is exactly the assumption worth having
  # a whole-file test of.
  def self.seed_world(path : String) : Nil
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Home", body: "Start at [[Projects]] or [[Journal]].")
      projects = notes.create(nil, "Projects", body: "Active: [[Burl history]]\nParked: [[Old idea]]")
      notes.create(projects.id, "Burl history", body: "retention landed\nrevert landed\nx test it @play")
      notes.create(projects.id, "Old idea", body: "a thing that seemed clever in June")
      journal = notes.create(nil, "Journal", body: "")
      notes.create(journal.id, "2026-08-22", body: "Carved out #153 with #149 in the room.")
      notes.create(journal.id, "todo.txt",
        body: "(A) play with revert +burl\n(B) read ADR-0026 +burl", format: "todotxt")
      db.save
    ensure
      db.close
    end
  end

  def self.note_titled(db : Burl::Database, title : String) : Burl::Note
    Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
      raise "no note titled #{title.inspect} in #{db.path}"
  end

  def self.body_of(db : Burl::Database, title : String) : String
    note_titled(db, title).body
  end

  def self.has_note?(db : Burl::Database, title : String) : Bool
    !Burl::Notes.new(db.db).all.find { |note| note.title == title }.nil?
  end

  def self.first_block(db : Burl::Database, title : String) : String
    Burl::Blocks.new(db.db).of(note_titled(db, title).id)[0].stable_id
  end

  def self.user_version(db : Burl::Database) : Int64
    db.db.scalar("PRAGMA user_version").as(Int64)
  end

  def self.table?(db : Burl::Database, name : String) : Bool
    !db.db.query_one?(
      "SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = :name", name, as: Int64).nil?
  end

  # `#save_copy_to` answers `nil` for a `.in_memory` session and only
  # then (#220): a session with no home cannot keep the other half of a
  # lineage — `App#open_database!` closes it moments later — so it
  # writes a plain unstamped `.burl` rather than stamping one nothing
  # could ever be the far end of.
  #
  # Every database in these scenarios is opened from a file on disk, so
  # a `nil` here is a broken premise rather than a case to handle. It
  # says so by name and once, which a `.not_nil!` at each call site
  # would not: the failure a reader has to recognise is "the source was
  # never file-backed", and `Nil assertion failed` names nothing.
  def self.stamped(copy_id : String?) : String
    copy_id || raise Failed.new(
      "save_copy_to stamped no lineage -- its source was an in-memory session")
  end

  # Home, published once. Returns the copy id, with both files at rest.
  def self.publish(from : String, to : String) : String
    copy_id = ""
    db = Burl::Database.open(from)
    begin
      copy_id = db.publish_copy_to(to)
    ensure
      db.save
      db.close
    end
    copy_id
  end

  # ------------------------------------------------------------------
  # Generation-2 copies: a save-as of a save-as.
  #
  # Three files, `parent -> child -> grandchild`, and the second hop is
  # `#save_copy_to` rather than `#publish_copy_to` because that is the
  # File menu's verb and the one somebody actually reaches for. Both
  # stamp identically since #195, which is itself worth exercising from
  # a whole file rather than taking on trust.
  # ------------------------------------------------------------------

  scenario "gen2-up",
    "a copy of a copy drains back into its parent, and the parent still drains home" do |run|
    parent = run.path("parent.burl")
    child = run.path("child.burl")
    grand = run.path("grandchild.burl")

    seed_world(parent)
    child_id = publish(parent, child)
    grand_id = ""
    run.with_file(child) { |db, _, _| grand_id = stamped(db.save_copy_to(grand)) }
    run.say "parent -> child (#{child_id[0, 8]}) -> grandchild (#{grand_id[0, 8]})"

    # The premise the rest stands on, asserted from the files rather than
    # assumed: a copy is a `VACUUM INTO` of its source, so the grandchild
    # inherited the child's whole `published_copies` table and then had
    # its own row flipped on the way out. Two rows claiming to be the
    # copy, both true, which is #218.
    run.with_file(grand) do |db, _, _|
      run.eq "the grandchild claims both lineages",
        db.db.scalar("SELECT count(*) FROM published_copies WHERE is_copy = 1"), 2
    end

    run.with_file(grand) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Old idea"), "reworked two generations out")
      notes.create(nil, "Written on the second copy", body: "only the grandchild has this")
    end

    pin_before = ""
    run.with_file(child) do |db, _, _|
      pin_before = db.merkle.root_hash_named("fork:#{child_id}").not_nil!
      result = db.import_from!(grand)
      run.not "the grandchild drains into the copy that published it", result.nothing_to_do
      run.eq "and it queued nothing", result.conflict_count, 0
      # The bookkeeping went to the lineage the child *published*...
      run.not "the published lineage is stamped consumed",
        db.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", grand_id).nil?
      # ...and the lineage the child *is* the copy in was left alone.
      # That is the whole of #219, and the assertion with teeth is three
      # steps below, where the child has to still be drainable home.
      run.is "the lineage the child is the copy in kept its own record",
        db.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", child_id).nil?
      run.eq "and its fork pin did not move", db.merkle.root_hash_named("fork:#{child_id}"), pin_before
      run.coherent(db)
    end

    # Reopened from disk, which is the layer a unit spec does not reach:
    # everything above happened inside one connection.
    run.with_file(child) do |db, _, _|
      run.eq "the grandchild's edit survived save/close/reopen",
        body_of(db, "Old idea"), "reworked two generations out"
      run.is "so did the note it created", has_note?(db, "Written on the second copy")
    end
    run.tail_names "the child's polyglot tail names the arrived note",
      child, "Written on the second copy"

    run.with_file(parent) do |db, _, _|
      result = db.import_from!(child)
      run.not "the child still drains into the database that published it", result.nothing_to_do
      run.eq "the grandchild's text arrived two hops up",
        body_of(db, "Old idea"), "reworked two generations out"
      run.is "and so did its note", has_note?(db, "Written on the second copy")
      run.coherent(db)
    end
    run.tail_names "the parent's polyglot tail names it too",
      parent, "Written on the second copy"
  end

  scenario "gen2-down",
    "the parent copy drains forward into the copy of the copy" do |run|
    parent = run.path("parent.burl")
    child = run.path("child.burl")
    grand = run.path("grandchild.burl")

    seed_world(parent)
    child_id = publish(parent, child)
    run.with_file(child) { |db, _, _| db.save_copy_to(grand) }

    run.with_file(child) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Burl history"), "edited one generation up")
      notes.create(nil, "Written on the first copy", body: "only the child has this")
    end

    # The grandchild published nothing, so neither `is_copy = 1` row it
    # carries is one it may stamp: this resolves as a discovery, and the
    # base is the tree both files name. The pin it inherited must come
    # through untouched.
    pin_before = ""
    run.with_file(grand) do |db, _, _|
      pin_before = db.merkle.root_hash_named("fork:#{child_id}").not_nil!
      result = db.import_from!(child)
      run.not "the child drains forward into the copy of itself", result.nothing_to_do
      run.eq "and it queued nothing", result.conflict_count, 0
      run.eq "the inherited fork pin did not move",
        db.merkle.root_hash_named("fork:#{child_id}"), pin_before
      run.coherent(db)
    end

    run.with_file(grand) do |db, _, _|
      # The whole body, not just the edited line: `Burl history` is three
      # blocks and only the first was rewritten, so this says the merge
      # replaced one block and left the other two rather than shipping
      # the note whole.
      run.eq "the child's edit replaced one block and left its neighbours",
        body_of(db, "Burl history"),
        "edited one generation up\nrevert landed\nx test it @play"
      run.is "and so is its note", has_note?(db, "Written on the first copy")
    end
    run.tail_names "the grandchild's polyglot tail names it",
      grand, "Written on the first copy"

    # Draining the same bytes twice must find nothing, and must say so
    # rather than replaying the merge -- the discovered-source re-drain
    # key is the pinned tree, since there is no id to key on.
    run.with_file(grand) do |db, _, _|
      again = db.import_from!(child)
      run.is "draining the same file again finds nothing to do", again.nothing_to_do
      run.eq "in the same sentence every nothing-to-do case reads (#453)",
        again.detail, "import successful, no changes"
    end
  end

  scenario "gen2-skip",
    "a copy of a copy drains into the grandparent, and the child still lands after it" do |run|
    parent = run.path("parent.burl")
    child = run.path("child.burl")
    grand = run.path("grandchild.burl")

    seed_world(parent)
    child_id = publish(parent, child)
    grand_id = ""
    run.with_file(child) { |db, _, _| grand_id = stamped(db.save_copy_to(grand)) }

    run.with_file(grand) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Old idea"), "the grandchild went straight home")
      notes.create(nil, "Skipped a generation", body: "never touched the child on the way")
    end

    # The grandparent published the *child*, not this file. It drains --
    # that was never the wrong part, and the content arriving two hops
    # up is what this scenario is named for -- but it drains as a
    # **discovery** (#224). The grandchild says `is_copy = 1` about its
    # own lineage, and the grandparent holds no row for that lineage at
    # all; only a copy-out downstream of home could have minted one, so
    # the file in front of it is a descendant of the child rather than
    # the child. Home has nothing to stamp, and the base it discovers is
    # the fork point either way.
    fork_pin = ""
    run.with_file(parent) do |db, _, _|
      fork_pin = db.merkle.root_hash_named("fork:#{child_id}").not_nil!
      result = db.import_from!(grand)
      run.not "the grandchild drains straight into the grandparent", result.nothing_to_do
      run.eq "and it queued nothing", result.conflict_count, 0
      run.eq "it took the discovered path, not the stamp it could not prove",
        db.db.scalar("SELECT count(*) FROM imports WHERE copy_id IS NULL"), 1
      # A drain adopts objects, notes and blocks. It must not adopt
      # *bookkeeping*: home has no business holding a row for a lineage
      # it never published, and a row it did not mint would let it think
      # it had published the grandchild.
      run.eq "and the grandparent adopted no lineage it never published",
        db.db.scalar("SELECT count(*) FROM published_copies WHERE copy_id = :id", grand_id), 0
      run.coherent(db)
    end

    run.with_file(parent) do |db, _, _|
      run.eq "the grandchild's edit is on disk two hops up",
        body_of(db, "Old idea"), "the grandchild went straight home"
      run.is "and so is its note", has_note?(db, "Skipped a generation")
    end
    run.tail_names "the grandparent's polyglot tail names it",
      parent, "Skipped a generation"

    # The aftermath, which is #224 and which this scenario used to stop
    # short of. Before the fix, the grandchild's drain advanced the
    # grandparent's `fork:<child_id>` pin and `consumed_root` to the
    # *grandchild's* root -- a root the child has never held -- so the
    # child's own drain then diffed against a base it had never seen,
    # read everything the grandchild contributed as a theirs-side
    # deletion, and reverted it. No conflict, no refusal, nothing in the
    # UI to notice. Measured here both ways round before the ticket was
    # filed, and the two lines that would have failed are the two note
    # assertions at the bottom.
    run.with_file(parent) do |db, _, _|
      run.eq "the grandparent's record of the child still names the fork point",
        db.merkle.root_hash_named("fork:#{child_id}"), fork_pin
      run.is "and the child is not recorded as consumed anywhere it never stood",
        db.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id AND is_copy = 0",
          child_id).nil?
    end

    run.with_file(child) do |db, notes, _|
      notes.create(nil, "Written on the child after all", body: "the middle generation, later")
    end
    run.with_file(parent) do |db, _, _|
      result = db.import_from!(child)
      run.not "the child still drains into the grandparent afterwards", result.nothing_to_do
      run.eq "and this one is the stamped path, because the child really is the copy",
        db.db.scalar("SELECT count(*) FROM imports WHERE copy_id = :id", child_id), 1
      run.coherent(db)
    end

    run.with_file(parent) do |db, _, _|
      run.is "the child's own note arrived", has_note?(db, "Written on the child after all")
      # The two that were silently destroyed.
      run.eq "and the grandchild's edit was not reverted under it",
        body_of(db, "Old idea"), "the grandchild went straight home"
      run.is "nor was its note deleted", has_note?(db, "Skipped a generation")
    end
    run.tail_names "and the tail still names the grandchild's note",
      parent, "Skipped a generation"
  end

  # ------------------------------------------------------------------
  # `cp` siblings: #219, from a whole file.
  #
  # A plain `cp` of a published copy is not a burl verb and stamps
  # nothing, so the sibling carries its source's `is_copy = 1` row and
  # claims to *be* the copy -- which it is, in the only sense that row
  # has ever meant. Draining it into the copy it was cloned from used to
  # resolve that row, stamp it consumed and advance the pin the copy
  # needs to reach its real parent. Nothing refused, and the damage
  # surfaced weeks later at a different file.
  # ------------------------------------------------------------------

  scenario "cp-sibling",
    "a cp sibling drains both ways, and the copy still reaches its real parent (#219)" do |run|
    parent = run.path("parent.burl")
    child = run.path("child.burl")
    sibling = run.path("sibling.burl")

    seed_world(parent)
    child_id = publish(parent, child)

    # `cp`, deliberately: no verb, no stamp, no new lineage. The sidecars
    # are not copied because there are none -- `#save` folds the WAL back
    # in with a TRUNCATE checkpoint, which is also the state `Import`'s
    # at-rest gate insists on.
    FileUtils.cp(child, sibling)
    run.is "the cp sibling is at rest, with no WAL of its own",
      !File.exists?("#{sibling}-wal") || File.size("#{sibling}-wal").zero?

    run.with_file(sibling) do |db, notes, blocks|
      run.eq "the sibling claims to be the copy, because it is one",
        db.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id", child_id), 1
      blocks.set_text(first_block(db, "Burl history"), "the sibling wrote this")
      notes.create(nil, "Written on the sibling", body: "only the cp has this")
    end

    pin_before = ""
    run.with_file(child) do |db, _, _|
      pin_before = db.merkle.root_hash_named("fork:#{child_id}").not_nil!
      result = db.import_from!(sibling)
      run.not "the sibling drains into the copy it was cloned from", result.nothing_to_do
      # The two assertions #219 is about. The sibling is a stranger to
      # this lineage; resolving it must not touch the row and the pin
      # that are the copy's only link back to the database that
      # published it.
      run.is "the copy's own lineage row is not stamped consumed",
        db.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id AND is_copy = 1", child_id).nil?
      run.eq "and its fork pin still names the tree it forked from",
        db.merkle.root_hash_named("fork:#{child_id}"), pin_before
      run.coherent(db)
    end

    run.with_file(child) do |db, _, _|
      # Whole body: one of `Burl history`'s three blocks was rewritten,
      # and the other two have to still be there.
      run.eq "the sibling's edit is on disk, and only its own block moved",
        body_of(db, "Burl history"),
        "the sibling wrote this\nrevert landed\nx test it @play"
      run.is "and so is its note", has_note?(db, "Written on the sibling")
    end
    run.tail_names "the copy's polyglot tail names it", child, "Written on the sibling"

    # The regression that was silent. Before #219 this refused with
    # "fork pins disagree", weeks after the sibling drain that caused it.
    run.with_file(parent) do |db, _, _|
      result = db.import_from!(child)
      run.not "the copy still drains back to its real parent afterwards", result.nothing_to_do
      run.eq "carrying what the sibling wrote", body_of(db, "Burl history"),
        "the sibling wrote this\nrevert landed\nx test it @play"
      run.coherent(db)
    end
    run.tail_names "and the parent's tail names the sibling's note", parent, "Written on the sibling"

    # The other direction: the copy back into the sibling. Also a
    # discovery -- the sibling published nothing either -- and it must
    # bring the parent's tree with it.
    run.with_file(parent) do |db, notes, _|
      notes.create(nil, "Written at home", body: "after everything else")
    end
    run.with_file(child) { |db, _, _| db.import_from!(parent) }
    run.with_file(sibling) do |db, _, _|
      result = db.import_from!(child)
      run.not "the copy drains outward into its cp sibling", result.nothing_to_do
      run.is "carrying what home wrote", has_note?(db, "Written at home")
      run.coherent(db)
    end
    run.tail_names "and the sibling's tail names it", sibling, "Written at home"
  end

  # ------------------------------------------------------------------
  # The `cp` sibling seen from the other end: #224.
  #
  # `cp-sibling` above is home *being* the copy. This is home being the
  # database that published it, which is where the sibling's claim has
  # teeth -- home really did publish that lineage, so the row resolves,
  # the fork pins match, and the sibling takes the stamped path. It is
  # not detectable and it is not wrong: a `cp` mints nothing, so the
  # sibling and the copy are the same file as far as anything written
  # in either of them goes, and #195 says the sibling has to keep
  # draining.
  #
  # What is wrong is the next drain. Home has now recorded the lineage
  # as standing at the sibling's root, and the copy has never held that
  # tree -- so diffing from it reads everything the sibling contributed
  # as a deletion on the copy's side and takes it back out. The fix is
  # not to refuse either drain but to stop *reading* a record the file
  # in front of you cannot stand behind: theirs has to name the tree, or
  # there is no stamped answer and the base is discovered instead.
  # ------------------------------------------------------------------

  scenario "cp-imposter",
    "a cp sibling drains home, and the copy's own drain does not revert it (#224)" do |run|
    parent = run.path("parent.burl")
    child = run.path("child.burl")
    sibling = run.path("sibling.burl")

    seed_world(parent)
    child_id = publish(parent, child)
    FileUtils.cp(child, sibling)

    run.with_file(sibling) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Old idea"), "the sibling rewrote this")
      notes.create(nil, "From the sibling", body: "only the cp has this")
    end

    consumed = ""
    run.with_file(parent) do |db, _, _|
      result = db.import_from!(sibling)
      run.not "the cp sibling drains into the database that published its source",
        result.nothing_to_do
      consumed = db.db.scalar(
        "SELECT consumed_root FROM published_copies WHERE copy_id = :id AND is_copy = 0",
        child_id).as(Bytes).hexstring
      run.coherent(db)
    end

    # The whole of what home can see, and it is enough: the copy does
    # not name the tree home recorded the lineage standing at.
    run.with_file(child) do |db, notes, _|
      run.eq "the copy names no such tree, because it never held one",
        db.db.scalar("SELECT count(*) FROM merkle_roots WHERE hash = :hash", consumed), 0
      notes.create(nil, "Written on the copy", body: "the published one, later")
    end

    run.with_file(parent) do |db, _, _|
      result = db.import_from!(child)
      run.not "the copy still drains too", result.nothing_to_do
      run.eq "and it did not read the record it could not stand behind",
        db.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id AND is_copy = 0",
          child_id).as(Bytes).hexstring, consumed
      run.coherent(db)
    end

    run.with_file(parent) do |db, _, _|
      run.is "the copy's own note arrived", has_note?(db, "Written on the copy")
      # The two that were silently destroyed before the fix, with no
      # conflict queued and nothing refused.
      run.eq "and the sibling's edit was not reverted under it",
        body_of(db, "Old idea"), "the sibling rewrote this"
      run.is "nor was its note deleted", has_note?(db, "From the sibling")
    end
    run.tail_names "and the parent's tail still names the sibling's note",
      parent, "From the sibling"

    # A discovered re-drain keys on the pinned tree, so the same bytes
    # a second time find nothing rather than replaying the merge.
    run.with_file(parent) do |db, _, _|
      run.is "draining the copy again finds nothing to do",
        db.import_from!(child).nothing_to_do
    end
  end

  # ------------------------------------------------------------------
  # An old-schema file. Two of these exist in the wild (ADR-0025's table
  # names them), which is the whole reason this is built rather than
  # reasoned about: `user_version = 0`, no `published_copies`, no
  # `merkle_roots`, no `blocks` -- nothing the reintegration engine
  # stands on. Opening it migrates it forward, and the question is
  # whether what comes out the other side is a first-class citizen of a
  # lineage or merely a file that opens.
  # ------------------------------------------------------------------

  scenario "old-schema",
    "a user_version = 0 file, opened, migrated, published and drained both ways" do |run|
    legacy = run.path("legacy.burl")
    copy = run.path("legacy-copy.burl")

    Burl::Support.replay_sql_script(SCHEMA_V0_SQL, into: legacy)
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(legacy))}?foreign_keys=1") do |db|
      db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) " \
              "VALUES (1, NULL, 1.0, 'Welcome', 'Start here, see [[Sooner]].')"
      db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) " \
              "VALUES (2, 1, 1.0, 'Sooner', 'A note about herons.')"
      # Blank lines and a whitespace-only line, because the v5 step splits
      # every body in the file into blocks and this is the body that says
      # whether the split was lossless -- and blocks are what the merge
      # tiers are defined over, so a lossy split here would show up as a
      # phantom conflict at the drain rather than as a migration failure.
      db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) " \
              "VALUES (3, NULL, 2.0, 'Awkward', 'First line\n\n\nFourth line\n   \n')"
      db.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (1, 2, 'ref')"
    end

    run.eq "the fixture really is a v0 file",
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(legacy))}") { |db|
        db.scalar("PRAGMA user_version").as(Int64)
      }, 0_i64
    run.eq "with none of the tables reintegration stands on",
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(legacy))}") { |db|
        db.scalar("SELECT count(*) FROM sqlite_schema WHERE type = 'table' " \
                  "AND name IN ('published_copies', 'merkle_roots', 'blocks', 'imports')").as(Int64)
      }, 0_i64

    # `Database.open` migrates and saves. Nothing else is done to it --
    # this is exactly what happens when somebody double-clicks the file.
    run.with_file(legacy) do |db, _, _|
      run.eq "opening it migrated the file forward",
        user_version(db), Burl::Migrate::CURRENT_VERSION.to_i64
      run.is "it has the lineage table now", table?(db, "published_copies")
      run.is "and a live tree to fork from", !db.merkle.stored_root_hash.nil?
      run.eq "the awkward body came through the block split intact",
        body_of(db, "Awkward"), "First line\n\n\nFourth line\n   \n"
      run.coherent(db)
    end

    copy_id = publish(legacy, copy)
    run.with_file(copy) do |db, notes, blocks|
      blocks.set_text(first_block(db, "Sooner"), "A note about herons, and egrets.")
      notes.create(nil, "Added after the migration", body: "on the copy")
    end
    run.with_file(legacy) do |db, notes, _|
      notes.create(nil, "Added at home", body: "on the migrated original")
    end

    run.with_file(legacy) do |db, _, _|
      result = db.import_from!(copy)
      run.not "the copy of a migrated file drains home", result.nothing_to_do
      run.eq "and it queued nothing", result.conflict_count, 0
      run.not "the lineage is stamped consumed",
        db.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id AND is_copy = 0", copy_id).nil?
      run.coherent(db)
    end
    run.with_file(legacy) do |db, _, _|
      run.eq "the copy's edit landed on a body the migration wrote",
        body_of(db, "Sooner"), "A note about herons, and egrets."
      run.is "and its note is here", has_note?(db, "Added after the migration")
      run.is "without losing what home wrote", has_note?(db, "Added at home")
    end
    run.tail_names "the migrated file's polyglot tail names the arrived note",
      legacy, "Added after the migration"

    # And back out: home's own note has to reach the copy. This is the
    # direction that needs the base a second time, from the advanced pin
    # rather than the fork root.
    run.with_file(copy) do |db, _, _|
      result = db.import_from!(legacy)
      run.not "the migrated file drains back out into its copy", result.nothing_to_do
      run.is "carrying what home wrote", has_note?(db, "Added at home")
      run.coherent(db)
    end
    run.tail_names "and the copy's tail names it", copy, "Added at home"
  end

  # ------------------------------------------------------------------
  # A copy that never diverged. The friendly non-event, and the one
  # sentence it comes back with regardless of *why* there was nothing
  # to do (#453, Paul's own correction) -- user-visible text, printed
  # by the CLI and shown by the UI's merge report, and therefore worth
  # an assertion rather than a shrug. It used to be two different
  # sentences depending on whether the copy had ever been drained
  # before; that distinction was engine business nobody clicking Import
  # asked about, and both collapsed into one.
  # ------------------------------------------------------------------

  scenario "never-diverged",
    "an untouched copy is nothing to do, and says so the same way every time" do |run|
    parent = run.path("parent.burl")
    copy = run.path("copy.burl")

    seed_world(parent)
    copy_id = publish(parent, copy)

    root_before = ""
    run.with_file(parent) do |db, _, _|
      root_before = db.merkle.root_hash

      # The dry run first, because `.report` and `.apply!` answering
      # differently is the one lie the preview exists to prevent -- and
      # the preview is what a person actually reads before choosing.
      report = db.import_report(copy)
      run.is "the preview says there is nothing to do", report.nothing_to_do
      run.eq "in the sentence a person reads",
        report.detail, "import successful, no changes"

      result = db.import_from!(copy)
      run.is "and so does the drain", result.nothing_to_do
      run.eq "in the same sentence", result.detail, "import successful, no changes"

      # A non-event must be a non-write. Every one of these would move if
      # the drain had opened its transaction at all.
      run.is "it recorded no import", result.import_id.nil?
      run.eq "wrote nothing to the tree", db.merkle.root_hash, root_before
      run.eq "started no import row", db.db.scalar("SELECT count(*) FROM imports"), 0
      run.is "and left the lineage unconsumed",
        db.db.scalar("SELECT consumed_at FROM published_copies WHERE copy_id = :id AND is_copy = 0", copy_id).nil?
    end

    # The *other* nothing-to-do case, which only exists after a real
    # drain: the copy has changed since it was published, been taken,
    # and not moved since. Same non-event, same sentence -- #453 is
    # exactly that this case and the one above used to read
    # differently and should not have.
    run.with_file(copy) do |db, notes, _|
      notes.create(nil, "Something at last", body: "so there is a second drain to have")
    end
    run.with_file(parent) do |db, _, _|
      result = db.import_from!(copy)
      run.not "a diverged copy is a real drain", result.nothing_to_do
    end
    run.with_file(parent) do |db, _, _|
      again = db.import_from!(copy)
      run.is "draining it a second time is nothing to do", again.nothing_to_do
      run.eq "in the identical sentence as the untouched case above",
        again.detail, "import successful, no changes"
    end
    run.tail_names "the note from the one real drain is in the tail",
      parent, "Something at last"
  end
end

# #408: the seeded operation sequence and its three named pairs.
require "./sequences"
