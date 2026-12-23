require "./spec_helper"

# Plan 280's backlog, items (c) and (d) of lane-busywrites' audit
# (2026-10-07; lane-280cd). A reintegration write that another program's
# lock refuses part way must leave nothing a later pass cannot finish:
# (c) a merge apply's link sync, and (d) a conflict resolve's pins.
#
# The refusal is injected as the error a held lock raises,
# `WriteRefused` over a real `SQLite3::Exception`, on the nth call of the
# write in question. It is off (0) everywhere but here.
module RefuseNth
  class_property sync_links_at = 0
  class_property unpin_at = 0
  class_property fired = 0
  class_property relinking = false

  def self.refuse(db : DB::Database | DB::Connection) : NoReturn
    RefuseNth.fired += 1
    begin
      db.exec "SELECT * FROM refuse_nth_no_such_table"
    rescue ex : SQLite3::Exception
      raise Burl::WriteRefused.new(ex)
    end
    raise "unreachable"
  end
end

# The link pass of a merge is `#relink_all!`, and each link of it is
# resolved once. Neither method names a constant: `previous_def` reads the
# original again in this file's scope.
class Burl::Notes
  def relink_all! : Nil
    RefuseNth.relinking = true
    previous_def
  ensure
    RefuseNth.relinking = false
  end

  def resolve_title(title : String) : Int64?
    if RefuseNth.relinking && RefuseNth.sync_links_at > 0
      RefuseNth.sync_links_at -= 1
      RefuseNth.refuse(@db) if RefuseNth.sync_links_at == 0
    end
    previous_def
  end
end

class Burl::Merkle
  def unpin!(name : String) : Nil
    if RefuseNth.unpin_at > 0
      RefuseNth.unpin_at -= 1
      RefuseNth.refuse(@db) if RefuseNth.unpin_at == 0
    end
    previous_def
  end
end

# Every row of `links`, as a sorted list, so two states compare whole.
private def links_of(db : Burl::Database) : Array(String)
  rows = [] of String
  db.db.query("SELECT src_id, dst_id, kind FROM links") do |rs|
    rs.each { rows << "#{rs.read(Int64)}>#{rs.read(Int64)}:#{rs.read(String)}" }
  end
  rows.sort
end

# The links every note's body says it has: a full re-sync, measured
# without being kept (the transaction is rolled back).
private def links_bodies_say(db : Burl::Database) : Array(String)
  wanted = [] of String
  db.db.transaction do |tx|
    notes = Burl::Notes.new(tx.connection)
    notes.all(including_views: true).each { |n| notes.sync_links!(n.id, n.body) }
    tx.connection.query("SELECT src_id, dst_id, kind FROM links") do |rs|
      rs.each { wanted << "#{rs.read(Int64)}>#{rs.read(Int64)}:#{rs.read(String)}" }
    end
    tx.rollback
  end
  wanted.sort
end

describe "a merge apply whose link sync is refused part way (plan 280 (c), lane-280cd)" do
  it "leaves every note's links matching its body once the lock frees" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", body: "one")
        notes.create(nil, "Beta", body: "two")
        home.save
        home.publish_copy_to(copy_path)

        # On the copy, two notes gain links: each body names another note.
        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          copy_notes.create(nil, "Gamma", body: "see [[Alpha]]")
          copy_notes.create(nil, "Delta", body: "see [[Beta]]")
        ensure
          copy.save
          copy.close
        end

        RefuseNth.fired = 0
        RefuseNth.sync_links_at = 2
        begin
          home.import_from!(copy_path)
        rescue Burl::WriteRefused
        end
        RefuseNth.sync_links_at = 0
        # The fixture fired: the second note's link sync was refused.
        RefuseNth.fired.should eq(1)
        # Nothing was written (coordinator's AC, 2026-10-14): the refusal
        # refused the whole apply.
        Burl::Notes.new(home.db).all.count { |n| n.title == "Gamma" }.should eq(0)

        # The lock is free now. Applying again is the person's retry, and
        # it succeeds, because the copy was never consumed.
        home.import_from!(copy_path)

        links_of(home).should eq(links_bodies_say(home))
        links_of(home).size.should eq(2)
        Burl::Notes.new(home.db).all.count { |n| n.title == "Gamma" }.should eq(1)
      end
    end
  end
end

describe "a conflict resolve refused after its claim (plan 280 (d), lane-280cd)" do
  {1, 2}.each do |which|
    it "leaves no import pin behind once the lock frees (unpin #{which} of 2 refused)" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          notes.create(nil, "Alpha", body: "one")
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            blocks = Burl::Blocks.new(copy.db)
            note = Burl::Notes.new(copy.db).all.find! { |n| n.title == "Alpha" }
            blocks.set_text(blocks.of(note.id)[0].stable_id, "THEIRS on the train")
          ensure
            copy.save
            copy.close
          end
          blocks = Burl::Blocks.new(home.db)
          note = notes.all.find! { |n| n.title == "Alpha" }
          blocks.set_text(blocks.of(note.id)[0].stable_id, "MINE at the desk")
          home.save
          home.import_from!(copy_path).conflict_count.should eq(1)
          home.merkle.roots.map(&.name).count(&.starts_with?("import:")).should be > 0

          row = home.pending_conflicts.first
          RefuseNth.fired = 0
          RefuseNth.unpin_at = which
          begin
            home.resolve_conflict!(row.id, Burl::Conflicts::Resolution::Mine)
          rescue Burl::WriteRefused
          end
          RefuseNth.unpin_at = 0
          RefuseNth.fired.should eq(1)

          # The lock is free. A person whose answer did not take answers
          # again; one whose answer took has nothing left to answer.
          unless home.pending_conflicts.empty?
            home.resolve_conflict!(home.pending_conflicts.first.id, Burl::Conflicts::Resolution::Mine)
          end

          home.pending_conflicts.should be_empty
          home.merkle.roots.map(&.name).select(&.starts_with?("import:")).should be_empty
        end
      end
    end
  end
end
