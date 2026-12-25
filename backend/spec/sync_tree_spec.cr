require "./spec_helper"

# A pull of a whole notebook by diff, the desk's and the Mac's (plan 247
# slice B, design note 1930, "Pull and send by diff"). Helpers are prefixed
# `st_`, since every backend spec shares one binary.

# A home with a few notes, saved several times so it names several
# checkpoints, and a desk that is a plain snapshot of it. Every write is
# attributed, as a person's writes in burl-ui are.
private def st_pair(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  st_pair_attributed { |home, desk| yield home, desk }
ensure
  Burl::Attribution.process = saved
end

private def st_pair_attributed(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    work = notes.create(nil, "Work", body: "w1")
    notes.create(work.id, "Log", body: (1..30).map { |i| "line #{i}" }.join('\n'))
    notes.create(nil, "Other", body: "o1")
    home.save
    notes.set_body(work.id, "w1\nw2")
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
end

private def st_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

# A note's body by title.
private def st_body(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
end

private def st_append(db : Burl::Database, title : String, line : String) : Nil
  id = db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  Burl::Notes.new(db.db).append_body(id, line)
  db.save
end

# A pull from `home` into a rebuilt file at `dest`, as `burl-backend pull`
# does it. Returns what home sent.
private def st_pull(home : Burl::Database, desk : Burl::Database, dest : String) : Burl::SyncExchange::Tree
  plan = Burl::SyncExchange.plan_pull(desk, st_rows(home))
  tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
  Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
  tree
end

# `merge PATH DEST` as the CLI verb runs it.
private def st_merge(desk : Burl::Database, dest : String) : Nil
  desk.import_from!(dest)
  Burl::SyncExchange.keep_pulled!(desk, dest)
  desk.save
end

# `send`: home drains a snapshot of the desk.
private def st_send(desk : Burl::Database, home : Burl::Database) : Nil
  with_scratch_path do |snapshot|
    desk.publish_snapshot_to(snapshot)
    home.import_from!(snapshot)
    home.save
  end
end

describe "a whole-notebook pull by diff" do
  # The base of the drain. Home's rows reach the desk's notebook only after
  # the merge; added at the pull, the merge would take home's live tree as
  # its base, and home's edit before the pull would not land.
  # Predicted: the desk ends with its own line and home's first one; home
  # with all three.
  it "lands home's and the desk's edits when home edits after a pull (base)" do
    st_pair do |home, desk|
      st_append(home, "Log", "home before the pull")
      st_append(desk, "Log", "desk edit")
      with_scratch_path do |dest|
        st_pull(home, desk, dest)
        st_append(home, "Log", "home after the pull")
        st_merge(desk, dest)
        st_send(desk, home)
      end
      desk_log = st_body(desk, "Log")
      desk_log.should contain("desk edit")
      desk_log.should contain("home before the pull")
      desk_log.should_not contain("home after the pull")
      home_log = st_body(home, "Log")
      home_log.should contain("desk edit")
      home_log.should contain("home before the pull")
      home_log.should contain("home after the pull")
    end
  end

  # Predicted: the rebuilt file merges to the same live tree as home's
  # whole snapshot, so the carried rows give the drain the same base.
  it "merges to the same tree as a whole snapshot" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      st_append(desk, "Other", "desk edit")
      with_scratch_path do |twin_path|
        desk.publish_snapshot_to(twin_path)
        twin = Burl::Database.open(twin_path)
        begin
          with_scratch_path do |whole|
            home.publish_snapshot_to(whole)
            twin.import_from!(whole)
          end
          with_scratch_path { |dest| st_pull(home, desk, dest); st_merge(desk, dest) }
          desk.merkle.root_hash.should eq(twin.merkle.root_hash)
          st_body(desk, "Log").should contain("home edit")
        ensure
          twin.close
        end
      end
    end
  end

  # Predicted: after a merge the desk names every checkpoint and history
  # row home names, under home's name, hash and time.
  it "keeps home's history on the desk after the merge" do
    st_pair do |home, desk|
      st_append(home, "Log", "a")
      st_append(home, "Log", "b")
      with_scratch_path { |dest| st_pull(home, desk, dest); st_merge(desk, dest) }
      mine = desk.merkle.roots.map { |r| {r.name, r.hash, r.created_at} }.to_set
      theirs = home.merkle.roots.select { |r| Burl::SyncExchange::HISTORY_KINDS.includes?(r.kind) }
      theirs.size.should be >= 4
      theirs.each { |r| mine.should contain({r.name, r.hash, r.created_at}) }
    end
  end

  # A note's hash covers its shortcuts' filenames, so the rebuilt file
  # holds home's shortcuts on each note, as a whole snapshot does, and none
  # of the desk's. Found by the real-display pass: the seeded notebook has
  # one, and the checkout refused a rebuilt tree that lacked it.
  # Predicted: the pull rebuilds, and the file's shortcuts are home's.
  it "carries home's shortcuts into the pulled file, and none of the desk's" do
    st_pair do |home, desk|
      log = home.db.query_one("SELECT id FROM notes WHERE title = 'Log'", as: Int64)
      Burl::Attachments.new(home.db).add_shortcut(log, "/home/elsewhere/talk.pdf", "talk.pdf")
      home.save
      other = desk.db.query_one("SELECT id FROM notes WHERE title = 'Other'", as: Int64)
      Burl::Attachments.new(desk.db).add_shortcut(other, "/desk/only.pdf", "only.pdf")
      desk.save
      with_scratch_path do |dest|
        st_pull(home, desk, dest)
        fetched = Burl::Database.open(dest)
        begin
          fetched.merkle.root_hash.should eq(home.merkle.root_hash)
          fetched.db.query_all("SELECT filename FROM shortcuts ORDER BY filename", as: String).should eq(["talk.pdf"])
        ensure
          fetched.close
        end
      end
    end
  end

  # A home that is itself a copy this desk published carries the copy's
  # lineage: the drain advances the desk's record of the copy instead of
  # discovering a base (#224). After the first pull the desk holds the
  # copy's rows verbatim, so the base search's newest shared row is newer
  # than the copy's lineage pin; the pulled file still has to name the tree
  # that pin names, or the second drain discovers a base and the lineage
  # stops moving.
  # Predicted: after each of two pulls the desk's record of the copy stands
  # at the copy's live tree.
  it "advances a published copy's lineage on every pull, not only the first" do
    with_test_db do |desk|
      Burl::Notes.new(desk.db).create(nil, "Shared", body: "before")
      desk.save
      with_scratch_path do |copy_path|
        copy_id = desk.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          2.times do |round|
            Burl::Notes.new(copy.db).create(nil, "On the road #{round}", body: "later")
            copy.save
            with_scratch_path { |dest| st_pull(copy, desk, dest); st_merge(desk, dest) }
            consumed = desk.db.query_one("SELECT hex(consumed_root) FROM published_copies WHERE copy_id = ?",
              copy_id, as: String?)
            consumed.try(&.downcase).should eq(copy.merkle.root_hash)
          end
        ensure
          copy.close
        end
      end
    end
  end

  # Predicted: a pull that is never merged changes nothing in the desk's
  # notebook.
  it "writes nothing to the desk's notebook at the pull" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      roots = desk.merkle.roots.size
      objects = desk.db.scalar("SELECT count(*) FROM objects").as(Int64)
      with_scratch_path { |dest| st_pull(home, desk, dest) }
      desk.merkle.roots.size.should eq(roots)
      desk.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
    end
  end

  # Predicted: once merged, a second pull with no edits wants nothing and
  # sends no object.
  it "sends nothing when nothing changed" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      with_scratch_path { |dest| st_pull(home, desk, dest); st_merge(desk, dest) }
      edges = desk.db.scalar("SELECT count(*) FROM object_edges").as(Int64)
      3.times do
        with_scratch_path do |dest|
          tree = st_pull(home, desk, dest)
          tree.roots.should be_empty
          tree.objects.should be_empty
          st_merge(desk, dest)
        end
      end
      desk.db.scalar("SELECT count(*) FROM object_edges").as(Int64).should eq(edges)
    end
  end

  # Predicted: a home checkpoint the desk dropped after holding it is not
  # asked for again.
  it "never asks again for a root the desk thinned" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      with_scratch_path { |dest| st_pull(home, desk, dest); st_merge(desk, dest) }
      named_once = desk.merkle.roots.map(&.hash).tally.select { |_, n| n == 1 }.keys.to_set
      newest = home.merkle.roots("checkpoint").first.name
      thinned = home.merkle.roots("checkpoint").find! do |r|
        r.name != newest && desk.merkle.root_hash_named(r.name) && named_once.includes?(r.hash)
      end
      desk.db.exec "DELETE FROM merkle_roots WHERE name = ?", thinned.name
      # The fixture fired: the desk names that tree nowhere now, as after a
      # real thinning, so only the record can stop it being asked for.
      desk.merkle.roots.map(&.hash).should_not contain(thinned.hash)
      Burl::SyncExchange.plan_pull(desk, st_rows(home)).want.should_not contain(thinned.name)
    end
  end

  # Predicted: the rebuilt file holds home's live tree and note text, and
  # every root home sent, under home's name, hash and time.
  it "rebuilds home's live tree and the roots it sent in the pulled file" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      with_scratch_path do |dest|
        tree = st_pull(home, desk, dest)
        # The fixture fired: home sent at least one root the desk lacked.
        tree.roots.should_not be_empty
        fetched = Burl::Database.open(dest)
        begin
          fetched.merkle.root_hash.should eq(home.merkle.root_hash)
          st_body(fetched, "Log").should eq(st_body(home, "Log"))
          rows = fetched.merkle.roots.map { |r| {r.name, r.hash, r.created_at} }.to_set
          tree.roots.each { |r| rows.should contain({r.name, r.hash, r.created_at}) }
          # And nothing but home's rows and its live row: no row the
          # rebuild wrote for itself, and none of the desk's own.
          homes = home.merkle.roots.map { |r| {r.name, r.hash, r.created_at} }.to_set
          fetched.merkle.roots.reject(&.kind.==("live")).each do |r|
            homes.should contain({r.name, r.hash, r.created_at})
          end
          fetched.db.scalar("SELECT count(*) FROM shortcuts").as(Int64).should eq(0)
        ensure
          fetched.close
        end
      end
    end
  end

  # A desk that merged whole snapshots before this slice names home's trees
  # only in its own rows, under its own clock, so the base is a tree both
  # sides named after the copy, not the copy's own. Taken from the copy,
  # the base is older: the desk's merge of home's edit to Doomed reads as
  # the desk's own edit, and home's deletion of Doomed is then dropped.
  # Predicted: the diff pull deletes Doomed, as a whole snapshot does.
  it "picks the base a whole snapshot picks on a desk that merged snapshots before" do
    st_pair do |home, desk|
      st_append(home, "Log", "a")
      notes = Burl::Notes.new(home.db)
      doomed = notes.create(nil, "Doomed", body: "d1")
      home.save
      with_scratch_path do |whole|
        home.publish_snapshot_to(whole)
        desk.import_from!(whole)
        desk.save
      end
      notes.set_body(doomed.id, "d1\nd2")
      home.save
      with_scratch_path do |whole|
        home.publish_snapshot_to(whole)
        desk.import_from!(whole)
        desk.save
      end
      notes.delete(doomed.id)
      home.save
      # The fixture fired: the desk holds Doomed as home last changed it.
      st_body(desk, "Doomed").should eq("d1\nd2")
      with_scratch_path { |dest| st_pull(home, desk, dest); st_merge(desk, dest) }
      desk.db.query_one?("SELECT 1 FROM notes WHERE title = 'Doomed'", as: Int64).should be_nil
    end
  end

  # Predicted: a held hash home does not hold changes nothing about what
  # is sent.
  it "ignores a held hash home does not hold" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      plan = Burl::SyncExchange.plan_pull(desk, st_rows(home))
      plain = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
      bogus = Burl::SyncExchange.tree_down(home, plan.want, plan.held + ["ab" * 32])
      bogus.objects.map(&.hash).should eq(plain.objects.map(&.hash))
    end
  end

  # Predicted: merging a copy that is not a pull keeps no history and
  # writes no record.
  it "keeps nothing after merging a file that is not a pull" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      with_scratch_path do |whole|
        home.publish_snapshot_to(whole)
        desk.import_from!(whole)
        Burl::SyncExchange.keep_pulled!(desk, whole).should eq(0)
      end
      desk.db.scalar("SELECT count(*) FROM sync_peers").as(Int64).should eq(0)
    end
  end

  # Predicted: the attribution rows that travel are the new line's, not
  # the notebook's.
  it "sends the attribution rows of the lines it sends" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      with_scratch_path do |dest|
        tree = st_pull(home, desk, dest)
        sent = tree.identity.find! { |t| t.table == "line_attributions" }.rows.size
        total = home.db.scalar("SELECT count(*) FROM line_attributions").as(Int64)
        # The fixture fired: home attributes many lines, and one is new.
        total.should be > 10
        sent.should be > 0
        sent.should be < total
      end
    end
  end

  # A write travels exactly when an attribution it names travels, so a
  # write whose lines all stay home stays home too (rule:attrscope).
  it "sends the writes its attribution rows name, and no others" do
    st_pair do |home, desk|
      st_append(home, "Log", "home edit")
      with_scratch_path do |dest|
        tree = st_pull(home, desk, dest)
        named = st_identity_column(tree, "line_attributions", "write_id").to_set
        all = home.db.query_all("SELECT write_id FROM attribution_writes", as: String).to_set
        # The fixture fired: some writes are named, and some stay home.
        named.should_not be_empty
        (all - named).should_not be_empty
        st_identity_column(tree, "attribution_writes", "write_id").to_set.should eq(named)
      end
    end
  end

  # A pin home keeps for a copy it published is carried in the pulled file
  # when the desk holds its tree, and the pull's record names it, so the
  # drain can find its base. The merge then adopts home's history rows the
  # record names, and never a pin: home's pins are the bases of home's own
  # copies.
  it "adopts home's named history after the merge, and none of home's pins" do
    st_pair do |home, desk|
      with_scratch_path { |copy| home.publish_copy_to(copy) }
      pins = home.merkle.roots.select { |r| r.kind == "pin" }.map(&.name)
      st_append(home, "Log", "home edit")
      with_scratch_path do |dest|
        tree = st_pull(home, desk, dest)
        pulled = Burl::Database.open(dest)
        begin
          recorded = Burl::SyncExchange.recorded_roots(pulled, Burl::SyncExchange::PULL_PEER, Burl::SyncExchange::PULLED_SCOPE)
        ensure
          pulled.close
        end
        # The fixture fired: home has a pin, and the pull's record names it.
        pins.should_not be_empty
        (recorded & pins.to_set).should_not be_empty
        st_merge(desk, dest)
        names = desk.merkle.roots.map(&.name).to_set
        tree.roots.each { |row| names.should contain(row.name) }
        (names & pins.to_set).should be_empty
      end
    end
  end

  # SYNC-TIE (plan 2184). `created_at` counts milliseconds, so a fast
  # machine can write two checkpoints in one. The pull carries the newest
  # row both files hold and every row after it, and a tie made the older
  # checkpoint count as "at or after" too: one row more than a slower
  # machine carries. Checkpoint names order as they were made
  # (`Merkle.checkpoint_name`), so the name breaks the tie as the order of
  # writing would. Predicted: the tied pull carries the rows the spaced
  # pull carries, the newer checkpoint and not the older.
  it "carries the same rows when home's last two checkpoints share a millisecond" do
    spaced = st_carried(tied: false)
    tied = st_carried(tied: true)
    tied[:carried].size.should eq(spaced[:carried].size)
    tied[:carried].should contain(tied[:newer])
    tied[:carried].should_not contain(tied[:older])
  end

  # Predicted: with the tie, the rows carried still give the drain the
  # base a whole snapshot gives.
  it "merges to the same tree as a whole snapshot when two checkpoints share a millisecond" do
    st_pair do |home, desk|
      st_tie_checkpoints(home, desk, tied: true)
      st_append(home, "Log", "home edit")
      st_append(desk, "Other", "desk edit")
      with_scratch_path do |twin_path|
        desk.publish_snapshot_to(twin_path)
        twin = Burl::Database.open(twin_path)
        begin
          with_scratch_path do |whole|
            home.publish_snapshot_to(whole)
            twin.import_from!(whole)
          end
          with_scratch_path { |dest| st_pull(home, desk, dest); st_merge(desk, dest) }
          desk.merkle.root_hash.should eq(twin.merkle.root_hash)
          st_body(desk, "Log").should contain("home edit")
        ensure
          twin.close
        end
      end
    end
  end
end

private ST_AT_FORMAT = "%Y-%m-%dT%H:%M:%S.%LZ"

# Moves the older of home's two newest checkpoints, in both files, to the
# newer one's millisecond (`tied`) or to the millisecond before it, and
# returns their names, older first. Neither moves later, so every row
# written after the pair still comes after it. The desk is a snapshot, so
# it holds both rows verbatim.
private def st_tie_checkpoints(home : Burl::Database, desk : Burl::Database, tied : Bool) : {String, String}
  newest = home.merkle.roots("checkpoint").first(2)
  newest.size.should eq(2)
  newer, older = newest[0], newest[1]
  newer_at = Time.parse_utc(newer.created_at, ST_AT_FORMAT)
  older_at = (tied ? newer_at : newer_at - 1.millisecond).to_s(ST_AT_FORMAT)
  {home, desk}.each do |db|
    db.db.exec("UPDATE merkle_roots SET created_at = ? WHERE name = ?", older_at, older.name)
  end
  {older.name, newer.name}
end

# The names a pull from a fresh pair carries, with home's last two
# checkpoints tied or a millisecond apart.
private def st_carried(tied : Bool)
  result = nil
  st_pair do |home, desk|
    older, newer = st_tie_checkpoints(home, desk, tied)
    carried = Burl::SyncExchange.plan_pull(desk, st_rows(home)).carried.map(&.name)
    result = {carried: carried, older: older, newer: newer}
  end
  result.not_nil!
end

# One column of one identity table in what home sent.
private def st_identity_column(tree : Burl::SyncExchange::Tree, table : String, column : String) : Array(String)
  found = tree.identity.find! { |t| t.table == table }
  index = found.columns.index!(column)
  found.rows.map { |row| row[index].as_s }
end

# The identity rows a pull receives are checked by the rule an upload's
# are: each table must be one of the format's identity tables, and each
# column one that table has in the file being written. A tree that names
# anything else is refused, and the rebuilt file is not left behind.
private def st_pull_forged(home : Burl::Database, desk : Burl::Database, dest : String,
                           & : Array(Burl::SyncExchange::IdentityTable) -> Array(Burl::SyncExchange::IdentityTable)) : Nil
  plan = Burl::SyncExchange.plan_pull(desk, st_rows(home))
  tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
  forged = tree.copy_with(identity: yield tree.identity)
  Burl::SyncExchange.rebuild!(desk, forged, plan, dest) { |hash| raise "fetched #{hash}" }
end

describe "the identity rows a pull receives" do
  it "refuses a table that is not an identity table" do
    st_pair do |home, desk|
      with_scratch_path do |dest|
        expect_raises(Burl::SyncExchange::Error, /"notes" as an identity table/) do
          st_pull_forged(home, desk, dest) do |identity|
            identity + [Burl::SyncExchange::IdentityTable.new("notes", ["title"], [[JSON::Any.new("planted")]])]
          end
        end
        File.exists?(dest).should be_false
        desk.db.scalar("SELECT count(*) FROM notes WHERE title = 'planted'").as(Int64).should eq(0)
      end
    end
  end

  it "refuses a column the identity table here does not have" do
    st_pair do |home, desk|
      with_scratch_path do |dest|
        expect_raises(Burl::SyncExchange::Error, /attribution_writes rows name the column "nope"/) do
          st_pull_forged(home, desk, dest) do |identity|
            identity.map do |t|
              t.table == "attribution_writes" ? t.copy_with(columns: ["nope"] + t.columns[1..]) : t
            end
          end
        end
        File.exists?(dest).should be_false
      end
    end
  end

  # What a copy one format behind meets when home's `guidance_writes` rows
  # name a column its table lacks (v45's `counter` at a v44 copy): the
  # table and the column by name, and nothing written.
  it "refuses a guidance_writes column the table here does not have, by name" do
    st_pair do |home, desk|
      with_scratch_path do |dest|
        before = desk.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64)
        expect_raises(Burl::SyncExchange::Error, /guidance_writes rows name the column "later", which that table here does not have/) do
          st_pull_forged(home, desk, dest) do |identity|
            identity.map do |t|
              t.table == "guidance_writes" ? t.copy_with(columns: t.columns + ["later"]) : t
            end
          end
        end
        File.exists?(dest).should be_false
        desk.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(before)
      end
    end
  end

  # The presence control: the same pull, unforged, is rebuilt.
  it "rebuilds the file when every table and column is one the file has" do
    st_pair do |home, desk|
      with_scratch_path do |dest|
        st_pull_forged(home, desk, dest) { |identity| identity }
        File.exists?(dest).should be_true
      end
    end
  end
end

# `guidance_acceptance.at_counter` (format v45) is this machine's own: no
# pull and no send names the table, and a copy pulled from a home that
# has pressed starts with none of its presses and works without them.
describe "this machine's guidance presses and a sync" do
  it "carries no press in a pull or a send, and the pulled copy presses for itself" do
    st_pair do |home, desk|
      work = Burl::Notes.new(home.db).all.find { |n| n.title == "Work" }.not_nil!
      Burl::Guidance.new(home.db).set(work.id, ["Lanes never push."])
      Burl::Guidance.new(home.db).accept!(work.id)
      home.save
      home.db.query_all("SELECT at_counter FROM guidance_acceptance", as: Int64?).should eq([0_i64])
      with_scratch_path do |dest|
        plan = Burl::SyncExchange.plan_pull(desk, st_rows(home))
        tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
        tree.identity.map(&.table).should_not contain("guidance_acceptance")
        Burl::SyncExchange.up(home, [] of String, whole_identity: true).identity.map(&.table)
          .should_not contain("guidance_acceptance")
        Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
        pulled = Burl::Database.open(dest)
        begin
          guidance = Burl::Guidance.new(pulled.db, "another-device")
          id = Burl::Notes.new(pulled.db).all.find { |n| n.title == "Work" }.not_nil!.id
          guidance.of(id).map(&.text).should eq(["Lanes never push."])
          pulled.db.scalar("SELECT count(*) FROM guidance_acceptance WHERE device = 'another-device'").as(Int64).should eq(0)
          guidance.cascade(id).complete?.should be_false
          guidance.accept!(id)
          guidance.cascade(id).text.should eq("Lanes never push.")
        ensure
          pulled.close
        end
      end
    end
  end
end

# Every table's row count, and the live root: what a refused switch must
# leave exactly as it found it.
private def st_whole_state(db : Burl::Database) : {String, Hash(String, Int64)}
  tables = db.db.query_all("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name", as: String)
  {db.merkle.root_hash, tables.to_h { |t| {t, db.db.scalar(%(SELECT count(*) FROM "#{t}")).as(Int64)} }}
end

# The phone's diff pull: the same check, before the switch writes
# anything, so a refused payload leaves no new object, no fork pin and no
# row behind.
describe "the identity rows a phone's switch receives" do
  it "refuses a table that is not an identity table before anything is written" do
    with_test_db do |home|
      note = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo")
      home.save
      with_scratch_path do |phone_path|
        Burl::Fork.write!(home, note.id, phone_path)
        phone = Burl::Database.open(phone_path)
        begin
          Burl::Notes.new(home.db).set_body(note.id, "one, later\ntwo")
          home.save
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, note.id, fresh_path)
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", note.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              live = payload.live.not_nil!
              planted = Burl::SyncExchange::IdentityTable.new("notes", ["title"], [[JSON::Any.new("planted")]])
              forged = live.copy_with(identity: live.identity + [planted])
              before = st_whole_state(phone)

              expect_raises(Burl::SyncExchange::Error, /"notes" as an identity table/) do
                Burl::SyncExchange.switch!(phone, forged) { |hash| raise "no bytes asked for, got #{hash}" }
              end
              st_whole_state(phone).should eq(before)
              phone.merkle.root_hash_named("fork:#{result.copy_id}").should be_nil
            ensure
              fresh.close
            end
          end
        ensure
          phone.close
        end
      end
    end
  end
end

# SYNC-TWINS. Every side of these specs writes under one device id, so a note
# added at the same place on both takes one sort key on both.

private def st_add(db : Burl::Database, title : String) : Nil
  notes = Burl::Notes.new(db.db)
  work = db.db.query_one("SELECT id FROM notes WHERE title = 'Work'", as: Int64)
  notes.create(work, title)
  db.save
end

private def st_titles(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT title FROM notes ORDER BY title", as: String)
end

private def st_twin_count(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM (SELECT 1 FROM notes GROUP BY parent_id, sort_key HAVING count(*) > 1)").as(Int64)
end

# Puts `second` under `first`'s key, as an older burl could leave them.
private def st_make_twins(db : Burl::Database, first : String, second : String) : Nil
  db.db.exec("UPDATE notes SET sort_key = (SELECT sort_key FROM notes WHERE title = ?) WHERE title = ?", first, second)
  db.merkle.rebuild!
  db.save
end

# Gives `title`'s row the highest rowid, so that among twins it comes last.
private def st_last_row(db : Burl::Database, title : String) : Nil
  id = db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  db.db.using_connection do |conn|
    conn.exec("BEGIN")
    conn.exec("PRAGMA defer_foreign_keys = ON")
    conn.exec("DELETE FROM note_hashes WHERE note_id = ?", id)
    conn.exec("UPDATE blocks SET note_id = 1000000 WHERE note_id = ?", id)
    conn.exec("UPDATE notes SET id = 1000000 WHERE id = ?", id)
    conn.exec("COMMIT")
  end
  db.merkle.rebuild!
  db.save
end

# The home and the desk hold one pair of the same two notes, in opposite rowid
# order: stuck, as the pull of one tree onto the other cannot keep its order.
private def st_stuck(&)
  st_pair do |home, _old|
    st_add(home, "H-note")
    st_add(home, "B-note")
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      desk = Burl::Database.open(path)
      begin
        st_make_twins(home, "H-note", "B-note")
        st_make_twins(desk, "H-note", "B-note")
        st_last_row(desk, "H-note")
        st_append(desk, "Log", "desk later")
        st_append(home, "Other", "home later")
        yield home, desk
      ensure
        desk.close
      end
    end
  end
end

# Both texts have arrived and no pair is left on either side.
private def st_unstuck(home : Burl::Database, desk : Burl::Database) : Nil
  {home, desk}.each do |db|
    st_body(db, "Log").should contain("desk later")
    st_body(db, "Other").should contain("home later")
    st_twin_count(db).should eq(0)
  end
  home.merkle.root_hash.should eq(desk.merkle.root_hash)
end

private def st_round(home : Burl::Database, desk : Burl::Database) : Nil
  with_scratch_path do |dest|
    st_pull(home, desk, dest)
    st_merge(desk, dest)
  end
  st_send(desk, home)
end

describe "a sync where two sibling notes take one sort key (SYNC-TWINS)" do
  it "goes on syncing after each side added a note at the same place" do
    st_pair do |home, desk|
      st_add(home, "H-note")
      st_add(desk, "B-note")
      st_round(home, desk)
      st_round(home, desk)
      st_append(desk, "Log", "desk later")
      st_round(home, desk)
      st_append(home, "Log", "home later")
      st_round(home, desk)
      {home, desk}.each do |db|
        st_titles(db).should contain("H-note")
        st_titles(db).should contain("B-note")
        st_body(db, "Log").should contain("desk later")
        st_body(db, "Log").should contain("home later")
        st_twin_count(db).should eq(0)
      end
      home.merkle.root_hash.should eq(desk.merkle.root_hash)
    end
  end

  # The home opens its file with this build and is repaired; the desk's file
  # has not been opened since, as an older desk's would not have been.
  it "syncs a stuck pair again where only the home has repaired" do
    st_stuck do |home, desk|
      with_scratch_path do |path|
        home.publish_snapshot_to(path)
        upgraded = Burl::Database.open(path)
        begin
          st_round(upgraded, desk)
          st_round(upgraded, desk)
          st_unstuck(upgraded, desk)
        ensure
          upgraded.close
        end
      end
    end
  end

  # The home still holds the pair and sends it as it is.
  it "syncs a stuck pair again where only the desk has repaired" do
    st_stuck do |home, desk|
      path = desk.path
      desk.close
      upgraded = Burl::Database.open(path)
      begin
        st_round(home, upgraded)
        st_round(home, upgraded)
        st_unstuck(home, upgraded)
      ensure
        upgraded.close
      end
    end
  end
end
