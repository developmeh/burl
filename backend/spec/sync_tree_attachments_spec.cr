require "./spec_helper"

# Which attachment bytes a whole-notebook pull asks home for (plan 280,
# SYNCREFETCH). The rebuilt file starts as the desk's snapshot, so it
# needs bytes only for a row the snapshot lacks. Every `fetch` here
# stands for one `GET /file/<hash>` from the router. Helpers are
# prefixed `sta_`, since every backend spec shares one binary.

private def sta_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

# A pull from `home` into a rebuilt file at `dest`, then the merge, as
# burl-ui's pull does them. Returns the hashes the rebuild fetched.
private def sta_pull_and_merge(home : Burl::Database, desk : Burl::Database) : Array(String)
  fetched = [] of String
  with_scratch_path do |dest|
    plan = Burl::SyncExchange.plan_pull(desk, sta_rows(home))
    tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
    Burl::SyncExchange.rebuild!(desk, tree, plan, dest) do |hash|
      fetched << hash
      Burl::Attachments.local_bytes(home.db, hash) || raise "home does not hold #{hash}"
    end
    desk.import_from!(dest)
    Burl::SyncExchange.keep_pulled!(desk, dest)
    desk.save
  end
  fetched
end

private def sta_note_id(db : Burl::Database, title : String) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
end

# A home with a note carrying a large file and a note to edit, and a desk
# that is a snapshot of it. Every write is attributed, as a person's
# writes in burl-ui are.
private def sta_pair(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    notes.create(nil, "Log", body: "l1")
    big = notes.create(nil, "Big", body: "b")
    Burl::Attachments.new(home.db).add_chunked(big.id, "big.bin", Random.new(7).random_bytes(3 * Burl::Attachments::CHUNK_BYTES))
    Burl::Attachments.new(home.db).add(big.id, "small.txt", "small bytes".to_slice)
    home.save
    with_scratch_path do |desk_path|
      home.publish_snapshot_to(desk_path)
      desk = Burl::Database.open(desk_path)
      begin
        yield home, desk
      ensure
        desk.close
      end
    end
  end
ensure
  Burl::Attribution.process = saved
end

describe "the attachment bytes a whole-notebook pull fetches" do
  # A light copy holds a file as an absent handle: the row is there, the
  # bytes are not. The rebuild needs no bytes for a row its snapshot
  # already holds, so a pull that touches no attachment asks home for
  # none. Read up front for every attachment in home's tree, each absent
  # handle was fetched on every pull, and dropped again because the row
  # was already there. Predicted: 0 fetches, and the handle stays absent
  # for a rehydrate to fill.
  it "fetches nothing for a one-line change when the desk holds a file only as an absent handle" do
    sta_pair do |home, desk|
      desk.db.exec "DELETE FROM file_chunks"
      desk.db.exec "UPDATE files SET size_stored = 0, codec = 'stored'"
      Burl::Attachments.new(desk.db).absent_handles.size.should eq(1)
      Burl::Notes.new(home.db).append_body(sta_note_id(home, "Log"), "l2")
      home.save

      sta_pull_and_merge(home, desk).should be_empty
      desk.db.query_one("SELECT body FROM notes WHERE title = 'Log'", as: String).should contain("l2")
      Burl::Attachments.new(desk.db).absent_handles.size.should eq(1)
    end
  end

  # Presence control for the test above: the same pull, with a file the
  # desk does not hold at all, fetches exactly that file, once, though
  # two notes carry it.
  it "fetches exactly the new files, each once, when home attaches them" do
    sta_pair do |home, desk|
      notes = Burl::Notes.new(home.db)
      attachments = Burl::Attachments.new(home.db)
      shared = "the same bytes on two notes".to_slice
      first = notes.create(nil, "First", body: "f")
      second = notes.create(nil, "Second", body: "s")
      attachments.add(first.id, "a.txt", shared)
      attachments.add(second.id, "a.txt", shared)
      attachments.add(second.id, "b.txt", "only here".to_slice)
      # Bytes the desk already holds, under another name: not fetched.
      attachments.add(second.id, "again.txt", "small bytes".to_slice)
      home.save

      fetched = sta_pull_and_merge(home, desk)
      fetched.sort.should eq([Burl::Attachments.content_digest(shared),
                              Burl::Attachments.content_digest("only here".to_slice)].sort)
      desk.db.query_one("SELECT count(*) FROM sqlar", as: Int64).should eq(5)

      Burl::Notes.new(home.db).append_body(sta_note_id(home, "Log"), "l2")
      home.save
      sta_pull_and_merge(home, desk).should be_empty
    end
  end
end

# ADR-0055's skipped attachments, on a pull. A drain before ADR-0055
# carried no attachment, and the files it skipped are recorded on every
# drain after it, by note and filename. Until 2026-12-09 such a file
# never arrived at the side that lacked it ("Keep it out"), so a desk
# that lacked it fetched it on every pull and dropped it in the merge:
# the Mac lacked 547 of them, on live and archived notes. Paul,
# 2026-12-09: "yes, they arrive on the next pull; deletion stays blocked
# and different bytes still wait for me".

private def sta_skip_record(desk : Burl::Database, keys : Array({String, String})) : Nil
  desk.db.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root, " \
               "carried_attachments, skipped_attachments, state) " \
               "VALUES ('sta-skips', 'copy', x'00', x'00', x'00', 1, ?, 'accepted')",
    keys.map(&.to_a).to_json
end

# The desk's copy of `filename` on note `title` dropped, as a blind drain
# left it: the row goes and the note rehashes, so the desk's tree no
# longer lists it while the trees both sides share still do.
private def sta_drop_on_desk(desk : Burl::Database, title : String, filename : String) : Nil
  id = sta_note_id(desk, title)
  desk.db.exec "DELETE FROM sqlar WHERE note_id = ? AND filename = ?", id, filename
  desk.merkle.touch!(id)
  desk.save
end

private def sta_text(db : Burl::Database, title : String, filename : String) : String?
  db.db.query_one?("SELECT data FROM sqlar WHERE note_id = ? AND filename = ?",
    sta_note_id(db, title), filename, as: Bytes).try { |b| String.new(b) }
end

# Home: two notes with a file each, `Old` archived; the desk a snapshot.
private def sta_archived_pair(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    notes.create(nil, "Log", body: "l1")
    live = notes.create(nil, "Live", body: "v")
    old = notes.create(nil, "Old", body: "o")
    Burl::Attachments.new(home.db).add(live.id, "live.txt", "live bytes".to_slice)
    Burl::Attachments.new(home.db).add(old.id, "old.txt", "old bytes".to_slice)
    Burl::Archive.archive!(notes, old.id)
    home.save
    with_scratch_path do |desk_path|
      home.publish_snapshot_to(desk_path)
      desk = Burl::Database.open(desk_path)
      begin
        yield home, desk, live, old
      ensure
        desk.close
      end
    end
  end
ensure
  Burl::Attribution.process = saved
end

private def sta_edit_log(home : Burl::Database, line : String) : Nil
  Burl::Notes.new(home.db).append_body(sta_note_id(home, "Log"), line)
  home.save
end

describe "a pull and the attachments an older drain skipped" do
  # The Mac's state: the desk lacks two skipped files, on a live note and
  # an archived one, that the trees both sides share still list, so home
  # has not changed those notes since and the plan never visits them.
  # Predicted: the first pull brings both and fetches exactly them; the
  # next fetches nothing.
  it "brings a skipped file the desk lacks on the next pull, archived note included, and then stops fetching" do
    sta_archived_pair do |home, desk, live, old|
      sta_drop_on_desk(desk, "Live", "live.txt")
      sta_drop_on_desk(desk, "Old", "old.txt")
      sta_skip_record(desk, [{live.stable_id, "live.txt"}, {old.stable_id, "old.txt"}])
      sta_edit_log(home, "l2")

      sta_pull_and_merge(home, desk).sort.should eq(
        [Burl::Attachments.content_digest("live bytes".to_slice),
         Burl::Attachments.content_digest("old bytes".to_slice)].sort)
      sta_text(desk, "Live", "live.txt").should eq("live bytes")
      sta_text(desk, "Old", "old.txt").should eq("old bytes")
      Burl::Notes.new(desk.db).find(sta_note_id(desk, "Old")).not_nil!.archived?.should be_true

      sta_edit_log(home, "l3")
      sta_pull_and_merge(home, desk).should be_empty
    end
  end

  # The same, where home attaches the file after the desk's snapshot, so
  # the plan does visit the note: the arrival is the per-file merge's.
  it "brings a skipped file home attached since, on the pull that carries it" do
    sta_archived_pair do |home, desk, live, _old|
      attachments = Burl::Attachments.new(home.db)
      attachments.add(live.id, "new.txt", "new bytes".to_slice)
      home.save
      sta_skip_record(desk, [{live.stable_id, "new.txt"}])

      sta_pull_and_merge(home, desk).should eq([Burl::Attachments.content_digest("new bytes".to_slice)])
      sta_text(desk, "Live", "new.txt").should eq("new bytes")
      sta_edit_log(home, "l2")
      sta_pull_and_merge(home, desk).should be_empty
    end
  end

  # Absence control: a file the desk deleted itself, which no drain
  # skipped, stays deleted. Home has not changed it, so the desk's
  # deletion is the change that stands.
  it "leaves a file the desk deleted itself deleted, when no drain skipped it" do
    sta_archived_pair do |home, desk, _live, _old|
      sta_drop_on_desk(desk, "Live", "live.txt")
      sta_edit_log(home, "l2")

      sta_pull_and_merge(home, desk)
      sta_text(desk, "Live", "live.txt").should be_nil
      desk.db.query_one("SELECT body FROM notes WHERE title = 'Log'", as: String).should contain("l2")
    end
  end

  # Deletion stays blocked: a skipped file home lacks and the desk holds
  # stays on the desk.
  it "keeps a skipped file on the desk when home lacks it" do
    sta_archived_pair do |home, desk, live, _old|
      Burl::Attachments.new(home.db).remove(Burl::Attachments.new(home.db).list(live.id).first)
      home.save
      sta_skip_record(desk, [{live.stable_id, "live.txt"}])
      sta_edit_log(home, "l2")

      sta_pull_and_merge(home, desk)
      sta_text(desk, "Live", "live.txt").should eq("live bytes")
    end
  end
end

describe "the attachment bytes a renamed file needs" do
  # A rename at home is, to the rebuild, the old row deleted and a new
  # one added with the same bytes. The old row goes first, so its bytes
  # are no longer in the file being built; the desk's notebook, which the
  # rebuild never writes, still holds them. Predicted: 0 fetches.
  it "fetches nothing when home renames a file the desk holds" do
    sta_pair do |home, desk|
      attachments = Burl::Attachments.new(home.db)
      small = attachments.list(sta_note_id(home, "Big")).find! { |a| a.filename == "small.txt" }
      attachments.rename(small, "renamed.txt")
      home.save

      sta_pull_and_merge(home, desk).should be_empty
      desk.db.query_one("SELECT count(*) FROM sqlar WHERE filename = 'renamed.txt'", as: Int64).should eq(1)
      desk.db.query_one("SELECT count(*) FROM sqlar WHERE filename = 'small.txt'", as: Int64).should eq(0)
    end
  end
end
