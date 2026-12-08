require "./spec_helper"

# The rule #315, #316, #317, #319 and #320 each re-established by hand,
# asked as a question something answers (ticket #322).
#
# `Burl::WriteAudit`'s header carries the argument for asking SQLite
# rather than grepping the source, and the measurement that says
# `backend/` does not satisfy the rule everywhere yet. This file is the
# part that runs: the guard's own self-test, and then the named paths
# #317 and #322 put inside a window.
describe Burl::WriteAudit do
  # A guard nobody checks is a guard that can stop working silently, and
  # every assertion below would go on passing if it did -- #205's finding
  # about a scenario with no expectations, one layer up. So the guard is
  # made to fire, and made not to.
  describe "the guard itself" do
    it "sees a write that no window covers" do
      with_test_db do |db|
        violations = Burl::WriteAudit.watching do
          db.db.exec "INSERT OR IGNORE INTO dictionary (word) VALUES ('bare')"
        end
        violations.map(&.table).should eq(["dictionary"])
      end
    end

    it "does not see the same write inside one" do
      with_test_db do |db|
        violations = Burl::WriteAudit.watching do
          Burl::WriteTransaction.open(db.db) do |conn|
            conn.exec "INSERT OR IGNORE INTO dictionary (word) VALUES ('windowed')"
          end
        end
        violations.should be_empty
      end
    end

    # The distinction #322 asked for in as many words, and the reason
    # this is `sqlite3_update_hook` and not a regex over SQL text: a
    # read is not a thing the hook has to classify, because it never
    # fires for one. A `PRAGMA` and a `scalar` over a CTE are the two
    # shapes a grep for `.exec`/`.scalar` gets wrong in both directions.
    it "does not see reads at all -- query, scalar or PRAGMA" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Something")
        violations = Burl::WriteAudit.watching do
          db.db.scalar("SELECT COUNT(*) FROM notes")
          db.db.scalar("PRAGMA user_version")
          db.db.query("SELECT id FROM notes") { |rs| rs.each { rs.read(Int64) } }
          Burl::Merkle.new(db.db).garbage_count
        end
        violations.should be_empty
      end
    end

    # `Attachments#add_sqlar` and `#add_shortcut` are `INSERT`s issued
    # through `query_one`, because `RETURNING` makes the inserted row
    # the result set. #322 counted twenty-one bare writes by searching
    # for `@db.exec` and saw neither of them. The hook does, which is
    # the whole difference between the two kinds of guard.
    it "sees a write issued through query_one, which no search for exec finds" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Host")
        violations = Burl::WriteAudit.watching do
          db.db.query_one(
            "INSERT INTO shortcuts (note_id, filename, external_path) " \
            "VALUES (?, 'x.bin', '/tmp/x.bin') RETURNING id", note.id, as: Int64)
        end
        violations.map(&.table).should eq(["shortcuts"])
      end
    end
  end

  # The paths this ticket and #317 are about, asserted as one block
  # rather than one example each: the block *is* the scope statement,
  # and there is deliberately no way to mark a call inside it as
  # excused.
  describe "the mutators #317 and #322 put inside a window" do
    it "writes nothing outside one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        blocks = notes.blocks
        merkle = Burl::Merkle.new(db.db)
        dictionary = Burl::Dictionary.new(db.db)
        attachments = Burl::Attachments.new(db.db)

        note = notes.create(nil, "Target", body: "one\ntwo\nthree")
        other = notes.create(nil, "Elsewhere")
        rows = blocks.of(note.id)

        violations = Burl::WriteAudit.watching do
          # #317's twelve, so this file fails if one of them is ever
          # unwrapped -- `concurrency_spec.cr` proves they raise
          # `WriteRefused`, and this proves the window they raise it
          # from is still there.
          blocks.set_text(rows[0].stable_id, "x")
          blocks.set_rich_spans(rows[0].stable_id, nil)
          blocks.insert(note.id, "four", after: rows[2].ordinal)
          blocks.delete(rows[1].stable_id)
          blocks.reorder(rows[2].stable_id, before: rows[0].ordinal)
          notes.rename(note.id, "renamed")
          notes.set_format(note.id, "todotxt")
          notes.set_icon(note.id, "star")
          notes.set_extension(note.id, "rb")
          notes.set_rich_spans(note.id, "[]")
          notes.set_body(note.id, "a\nb")
          notes.move(note.id, other.id, "a")

          # #317's own list said "every `Blocks` mutator" and this was
          # not in it -- the standalone repair form, which nothing but a
          # spec calls and which the audit found from that spec.
          blocks.materialise!(note.id)

          # #322's own three files. `Merkle#retain!` was already done;
          # these are the six public writers that were not.
          merkle.recompute!(note.id)
          merkle.update_root!
          merkle.pin!("t322-pin")
          merkle.unpin!("t322-pin")
          merkle.retain!("t322")
          merkle.prune_history!(keep: 0, max_age_days: 0)
          merkle.prune_checkpoints!(dense_hours: 0, daily_keep_days: 0, monthly_keep_days: 0)
          merkle.rebuild!
          merkle.gc!

          dictionary.learn("t322word")
          dictionary.forget("t322word")

          sqlar = attachments.add_sqlar(note.id, "small.txt", "hello".to_slice)
          shortcut = attachments.add_shortcut(note.id, "/tmp/t322-nonexistent.bin")
          chunked = attachments.add_chunked(note.id, "chunky.bin", Bytes.new(64, 7_u8))
          attachments.remove(sqlar)
          attachments.remove(shortcut)
          attachments.remove(chunked)

          notes.delete(other.id)
        end

        fail(violations.map(&.to_s).join("\n")) unless violations.empty?
      end
    end
  end

  # #347's five, in the same shape and for the same reason. Kept as a
  # second block rather than folded into the one above because these
  # need a database with a *file* behind them -- `#publish_copy_to` and
  # `#save_copy_to` write bytes to a second path -- and because the
  # ticket they answer is a different one, which is what somebody
  # bisecting this file will want to see.
  describe "the writers #347 put inside a window" do
    it "writes nothing outside one" do
      with_test_db do |db|
        shaders = Burl::Shaders.new(db.db)
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Something to have a tree")

        dir = File.tempname("burl-347", "")
        Dir.mkdir_p(dir)
        begin
          violations = Burl::WriteAudit.watching do
            # `Shaders`. `#create` and `#set_source` are `RETURNING`
            # writes read back with `query_one`/`query_one?`, so a
            # search for `exec` finds neither -- which is exactly how
            # they outlived #322's pass. Only `#delete` was in the
            # sixteen the audit's header reports.
            shaders.create("t347", "void main() {}")
            shaders.set_source("t347", "void main() { /* two */ }")
            shaders.delete("t347")

            # `Database#stamp_fork!`'s pair, through both verbs that
            # reach it. Each was a `published_copies` INSERT plus a
            # `merkle_roots` pin in a transaction of its own, so a
            # refusal in the gap left a fork row with no GC root.
            copy_id = db.save_copy_to(File.join(dir, "saved.burl"))
            db.publish_copy_to(File.join(dir, "published.burl"))

            # And the pair that removes them, which had the same hole
            # in the mirror image: the unpin went first, so a refused
            # delete left home claiming a copy whose tree nothing was
            # keeping reachable.
            db.forget_copy!(copy_id.not_nil!)
          end

          fail(violations.map(&.to_s).join("\n")) unless violations.empty?
        ensure
          FileUtils.rm_rf(dir)
        end
      end
    end

    # The trap that shaped the fix, asserted rather than described.
    #
    # `Merkle#transactional` is reentrant within `Merkle`, and has no
    # way to be reentrant across classes: `Database` and its `@merkle`
    # hold two references to one `DB::Database`, so a `#pin!` called
    # from inside a `Database` window sees a `DB::Database`, concludes
    # nobody owns a transaction, and opens one.
    #
    # `Merkle#on_connection` is the way out, and this is the example
    # that would fail if somebody replaced it with the obvious thing.
    it "puts a pin inside a caller's window without opening a second one" do
      with_test_db do |db|
        merkle = Burl::Merkle.new(db.db)
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A tree to pin")

        violations = Burl::WriteAudit.watching do
          Burl::WriteTransaction.open(db.db) do |conn|
            merkle.on_connection(conn) { merkle.pin!("t347-nested") }
            conn.exec "INSERT OR IGNORE INTO dictionary (word) VALUES ('t347')"
          end
        end

        violations.should be_empty
        # The pin is really there, so this cannot pass by the window
        # having done nothing at all.
        merkle.root_hash_named("t347-nested").should_not be_nil
      end
    end

    # And the other half of that: the obvious spelling, measured rather
    # than predicted -- the first prediction was wrong, which is why this
    # is an example and not a sentence.
    #
    # The guess was `DB::PoolTimeout`: `Database.in_memory` builds its
    # pool with `max_pool_size=1`, so a nested checkout there waits
    # `checkout_timeout=0.5` for a connection the caller is holding and
    # gives up. But `Database.open` -- the file-backed path every one of
    # these writers actually runs on -- sets no pool size at all, so the
    # pool hands over a second connection without complaint.
    #
    # What happens instead is a **self-deadlock on SQLite's write lock**,
    # broken only by the timeout: the nested `BEGIN IMMEDIATE` asks for
    # the lock the outer window holds, on the same file in the same
    # process, and nothing can release it because the fiber holding it is
    # the one waiting. Five seconds later (`Database::BUSY_TIMEOUT_MS`)
    # it raises `Burl::WriteRefused` -- "database is locked", which
    # burl-ui's footer renders as `another program is writing` when the
    # other program is this one.
    #
    # That is the more misleading of the two failures and the one this
    # code can actually meet, so it is the one asserted here.
    it "self-deadlocks on the write lock if the pin opens its own window" do
      with_short_busy_timeout do
        with_test_db do |db|
          merkle = Burl::Merkle.new(db.db)
          Burl::Notes.new(db.db).create(nil, "A tree to pin")

          expect_raises(Burl::WriteRefused, /database is locked/) do
            Burl::WriteTransaction.open(db.db) do |conn|
              conn.exec "INSERT OR IGNORE INTO dictionary (word) VALUES ('t347')"
              merkle.pin!("t347-naive")
            end
          end

          merkle.root_hash_named("t347-naive").should be_nil
        end
      end
    end
  end

  # #341's one real fix: `Import.record_consumption_on_copy`. The other
  # two of #341's three named sites -- `.apply_schema_to` and
  # `Import.report_on` -- are deliberately left outside a window (see
  # their own comments) and deliberately outside this file's scope for
  # the same reason `write_audit.cr`'s header gives for #341 as a whole:
  # naming them here would assert something about paths that were
  # decided *not* to be windowed, and #205's finding about an unearned
  # pass is exactly what that would be.
  #
  # `record_consumption_on_copy` is private, reached only through
  # `Database#import_from!` (`Import.apply!`), so this drives the public
  # path rather than the method directly -- which also means it is the
  # one example in this file that watches a whole drain rather than one
  # call, and stays green only because the home-side write in `.apply!`
  # is *also* clean (a manual `BEGIN IMMEDIATE`/`COMMIT`, not a bare
  # autocommit -- see its own comment), which #341's own measurement
  # already established by never naming it as one of the sixteen.
  describe "the writer #341 put inside a window" do
    it "writes the copy-side consumed record and pin as one window" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          notes.create(nil, "Alpha", body: "one\ntwo\nthree")
          home.save
          copy_id = home.publish_copy_to(copy_path).not_nil!

          # Theirs has to actually move past the fork root, or `.apply!`
          # reads `source.theirs_root == base` in `.prepare` and returns
          # `nothing_to_do` *before* `record_consumption_on_copy` is ever
          # reached -- a mine-only change on `home` alone (the first
          # draft of this example) never gets there at all.
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).create(nil, "Written on the copy")
            copy.save
          ensure
            copy.close
          end

          violations = Burl::WriteAudit.watching do
            home.import_from!(copy_path)
          end

          fail(violations.map(&.to_s).join("\n")) unless violations.empty?

          # The copy-side write really happened, so this cannot pass by
          # the window having done nothing at all.
          copy = Burl::Database.open(copy_path)
          begin
            copy.db.scalar("SELECT consumed_root FROM published_copies WHERE copy_id = :id", copy_id)
              .should_not be_nil
            copy.merkle.root_hash_named("fork:#{copy_id}").should_not be_nil
          ensure
            copy.close
          end
        end
      end
    end
  end
end
