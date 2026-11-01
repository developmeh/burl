require "./spec_helper"

# UNKNOWNSCHEMA (plan 285). A drain opens its own `BEGIN IMMEDIATE`, and
# its adoption of the copy's objects (`Import.read_source`) another, so
# neither passed `WriteTransaction.open`'s refusals: on v1.69.0 a drain
# into a notebook whose schema this build does not know merged and exited
# 0. Both now ask `WriteTransaction.refuse_unwritable!` first, which is
# the same list `.open` asks.
#
# Every route into a drain goes through one of the two seams below:
# `Database#import_from!` (`burl-backend merge`, `serve`'s receive, the
# UI's Apply, which the Serve panel's Pull also reaches) and
# `Database#import_report` (`burl-backend report`, the UI's preview, the
# MCP report tool). Each refusal on the list is made to fire on the drain,
# and home is checked unchanged after each.
#
# The dry run works on a temporary copy of home (`VACUUM INTO`), so it
# never writes home. It refuses where the import it previews would be
# refused for a reason the copy carries: an unknown schema or a newer
# burl's tree. The copy carries no pool state, so for a held, replaced or
# moved-away home the preview runs, home is still unchanged, and the drain
# is what refuses.

private def dg_raw(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# Home with Alpha, published as a copy; the copy then rewrites Alpha's
# second line, so a drain has something to apply.
private def dg_family(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      seed = Burl::Database.create(home_path)
      Burl::Notes.new(seed.db).create(nil, "Alpha", body: "one\ntwo\nthree")
      seed.save
      seed.publish_copy_to(copy_path)
      seed.close
      copy = Burl::Database.open(copy_path)
      begin
        sid = Burl::Blocks.new(copy.db).of(Burl::Notes.new(copy.db).all.find!(&.title.==("Alpha")).id)[1].stable_id
        Burl::Blocks.new(copy.db).set_text(sid, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end
      home = Burl::Database.open(home_path)
      begin
        yield home, copy_path
      ensure
        home.close
      end
    end
  end
end

# What a refused drain must leave as it was: the live tree, the record of
# imports, and the object store a dry run's adoption writes into.
private def dg_state(home : Burl::Database) : {String, Int64, Int64}
  {home.merkle.root_hash,
   home.db.scalar("SELECT count(*) FROM imports").as(Int64),
   home.db.scalar("SELECT count(*) FROM objects").as(Int64)}
end

# The live tree one note tag ahead of this build, as `migrate_spec`'s
# file from the future is made.
private def dg_wind_tree_forward(db : DB::Database) : Nil
  future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
  db.query_all("SELECT hex(hash), body FROM objects WHERE kind = 'note'",
    as: {String, String}).each do |(hex, body)|
    ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
    hash = Burl::Merkle.digest(ahead)
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), ahead.bytesize, ahead
    db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
  end
end

# Each member of `refuse_unwritable!`'s list: how to put home in that
# state, and how to put it back so `with_scratch_path` can clean up.
private DG_MEMBERS = {
  "UnknownSchemaRefused" => {
    ->(home : Burl::Database) {
      dg_raw(home.path) do |raw|
        raw.exec "ALTER TABLE imports ADD COLUMN mystery_column TEXT"
        raw.exec "CREATE TABLE mystery_table (token TEXT PRIMARY KEY)"
      end
      Burl::SchemaKnowledge.remember!(home.db)
      Burl::SchemaKnowledge.unknown_objects_for(home.db).size.should eq(2)
      nil
    },
    ->(home : Burl::Database) { nil },
  },
  "NewerFileRefused" => {
    ->(home : Burl::Database) {
      dg_wind_tree_forward(home.db)
      Burl::SchemaKnowledge.remember!(home.db)
      Burl::SchemaKnowledge.from_the_future?(home.db).should be_true
      nil
    },
    ->(home : Burl::Database) { nil },
  },
  "HeldElsewhereRefused" => {
    ->(home : Burl::Database) { Burl::SchemaKnowledge.hold!(home.db); nil },
    ->(home : Burl::Database) { Burl::SchemaKnowledge.release!(home.db); nil },
  },
  "ReplacedRefused" => {
    ->(home : Burl::Database) {
      other = "#{home.path}.other"
      y = Burl::Database.create(other)
      y.close
      File.rename(other, home.path)
      Burl::Replacement.replaced?(home.db).should be_true
      nil
    },
    ->(home : Burl::Database) { nil },
  },
  "PathEmptyRefused" => {
    ->(home : Burl::Database) {
      File.rename(home.path, "#{home.path}.away")
      Burl::Replacement.empty_path(home.db).should eq(home.path)
      nil
    },
    ->(home : Burl::Database) { File.rename("#{home.path}.away", home.path); nil },
  },
}

private def dg_refused(name : String, ex : Exception) : Bool
  case name
  when "UnknownSchemaRefused" then ex.is_a?(Burl::UnknownSchemaRefused)
  when "NewerFileRefused"     then ex.is_a?(Burl::NewerFileRefused)
  when "HeldElsewhereRefused" then ex.is_a?(Burl::HeldElsewhereRefused)
  when "ReplacedRefused"      then ex.is_a?(Burl::ReplacedRefused)
  when "PathEmptyRefused"     then ex.is_a?(Burl::PathEmptyRefused)
  else                             false
  end
end

describe "a drain refuses what WriteTransaction.open refuses (UNKNOWNSCHEMA)" do
  DG_MEMBERS.each do |name, (arrange, restore)|
    {"import_from!", "import_report"}.each do |seam|
      # Pool state does not travel with the dry run's copy.
      refuses = seam == "import_from!" || {"UnknownSchemaRefused", "NewerFileRefused"}.includes?(name)
      it "#{seam} #{refuses ? "refuses with" : "previews, writing nothing, under"} #{name}" do
        dg_family do |home, copy_path|
          arrange.call(home)
          before = dg_state(home)
          raised = nil
          begin
            seam == "import_from!" ? home.import_from!(copy_path) : home.import_report(copy_path)
          rescue ex
            raised = ex
          ensure
            restore.call(home)
          end
          if refuses
            raised.should_not be_nil
            dg_refused(name, raised.not_nil!).should be_true,
              "#{seam} raised #{raised.class}: #{raised.try(&.message)}"
          else
            raised.should be_nil
          end
          dg_state(home).should eq(before)
        end
      end
    end
  end

  # The positive controls: a notebook this build knows still drains, and
  # one on an older schema migrates on open and then drains.
  it "still drains into a current-schema notebook" do
    dg_family do |home, copy_path|
      home.import_report(copy_path).blocks.size.should eq(1)
      home.import_from!(copy_path).conflict_count.should eq(0)
      Burl::Notes.new(home.db).all.find!(&.title.==("Alpha")).body.should eq("one\nTHEIRS on the train\nthree")
    end
  end

  it "migrates an older notebook and then drains into it" do
    with_scratch_path do |home_path|
      with_scratch_path do |copy_path|
        replay_sql_script(SCHEMA_V0_SQL_FOR_GUARD, into: home_path)
        dg_raw(home_path) do |raw|
          raw.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 2.0, 'Alpha', 'one')"
        end
        home = Burl::Database.open(home_path)
        begin
          Burl::SchemaKnowledge.unknown_objects_for(home.db).should be_empty
          home.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).create(nil, "From the copy", body: "x")
          ensure
            copy.save
            copy.close
          end
          home.import_from!(copy_path).conflict_count.should eq(0)
          Burl::Notes.new(home.db).all.map(&.title).should contain("From the copy")
        ensure
          home.close
        end
      end
    end
  end
end

# The oldest schema burl shipped (see migrate_spec.cr's SCHEMA_V0_SQL): the
# whole migration ladder runs on it.
SCHEMA_V0_SQL_FOR_GUARD = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}
