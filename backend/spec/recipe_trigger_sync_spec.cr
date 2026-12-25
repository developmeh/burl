require "./spec_helper"
require "file_utils"

# Two real copies each add a page under the watched note and each makes its
# contents table, then they merge (note 2871, case 5): the table is made
# once more, and no conflict is left. Every `twin_` name is this file's own.

private TWIN_RECIPE = <<-RECIPE
  Recipe: Contents
    Trigger: the notes under [[Projects]] change
    Notes of [[Projects]] as pages
    Rows from pages taking .link and "h2" or blank as found
    Replace rows of table named "Contents" in [[Overview]] with found
  RECIPE

private def twin_as(device : String, &)
  saved = ENV["BURL_DEVICE_ID"]?
  ENV["BURL_DEVICE_ID"] = device
  begin
    yield
  ensure
    saved ? (ENV["BURL_DEVICE_ID"] = saved) : ENV.delete("BURL_DEVICE_ID")
  end
end

# One computer: its copy of the notebook and what it has seen.
private record Twin, device : String, db : Burl::Database, state : String do
  def notes : Burl::Notes
    Burl::Notes.new(db.db)
  end

  def named(title : String) : Burl::Note
    notes.all.find! { |note| note.title == title }
  end

  def seen : Burl::Recipe::Trigger::Seen
    Burl::Recipe::Trigger::Seen.new(db.path, state)
  end

  def accept : Nil
    twin_as(device) do
      recipe = named("Contents")
      Burl::Recipe::Acceptance.new(db.db, notes, device).accept!(recipe.id).should be_true
      Burl::Recipe::Trigger.accepted!(notes, seen, recipe)
      db.save
    end
  end

  def page(title : String, heading : String) : Nil
    twin_as(device) do
      notes.create(named("Projects").id, title, "## #{heading}")
      db.save
    end
  end

  # One look, `minutes` after ten: how many runs it started.
  def check(minutes : Int32) : Int32
    twin_as(device) do
      ran = Burl::Recipe::Trigger.run_due!(notes, Burl::Recipe::Acceptance.new(db.db, notes, device),
        Burl::Recipe::Trigger::RunLog.new(db.db), seen, Time.utc(2099, 1, 5, 10, minutes), device)
      db.save
      ran.map(&.outcome).each(&.should eq("ran"))
      ran.size
    end
  end

  def table : Array(String)
    named("Overview").body.lines.select(&.starts_with?('|'))
  end

  # The data rows' page names, sorted.
  def listed : Array(String)
    table.skip(2).compact_map { |row| row.match(/Alpha|Beta|Gamma/).try(&.[0]) }.sort!
  end
end

private def twin_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

# The desk pulls home and merges, then sends what it has; conflicts of each.
private def twin_sync(home : Twin, desk : Twin) : {Int32, Int32}
  pulled = sent = 0
  with_scratch_path do |dest|
    twin_as(desk.device) do
      plan = Burl::SyncExchange.plan_pull(desk.db, twin_rows(home.db))
      tree = Burl::SyncExchange.tree_down(home.db, plan.want, plan.held)
      Burl::SyncExchange.rebuild!(desk.db, tree, plan, dest) { |hash| raise "fetched #{hash}" }
      pulled = desk.db.import_from!(dest).conflict_count.to_i
      Burl::SyncExchange.keep_pulled!(desk.db, dest)
      desk.db.save
    end
  end
  held = Burl::SyncExchange.plan_pull(desk.db, twin_rows(home.db)).held
  up = Burl::SyncExchange.up(desk.db, held)
  twin_as(home.device) do
    pin = Burl::SyncExchange.ingest_up!(home.db, up)
    begin
      sent = Burl::Import.apply_objects!(home.db, up, desk.device).conflict_count.to_i
    ensure
      Burl::SyncExchange.release_up!(home.db, pin)
    end
    home.db.save
  end
  {pulled, sent}
end

# A home with the recipe, its table made for the page Alpha, and a desk that
# is a plain copy of it, each accepted on its own computer.
private def twin_pair(&)
  state = File.tempname("burl-twin")
  begin
    with_test_db do |db|
      twin_as("home") do
        notes = Burl::Notes.new(db.db)
        projects = notes.create(nil, "Projects")
        notes.create(projects.id, "Alpha", "## First")
        notes.create(nil, "Overview", "## Contents\n\n| Note | Heading |\n|---|---|\n")
        notes.create(nil, "Contents", TWIN_RECIPE, format: "recipe")
        db.save
      end
      home = Twin.new("home", db, File.join(state, "home"))
      home.accept
      with_scratch_path do |path|
        db.publish_snapshot_to(path)
        copy = Burl::Database.open(path)
        begin
          desk = Twin.new("desk", copy, File.join(state, "desk"))
          desk.accept
          yield home, desk
        ensure
          copy.close
        end
      end
    end
  ensure
    FileUtils.rm_rf(state)
  end
end

describe "a contents table made on two copies, then merged" do
  # Each order of the two names, so neither side's row is always the first.
  { {"Beta", "Gamma"}, {"Gamma", "Beta"} }.each do |(at_home, at_desk)|
    it "is made once more with #{at_home} added at home and #{at_desk} on the desk, and leaves no conflict" do
      twin_pair do |home, desk|
        home.page(at_home, "From home")
        desk.page(at_desk, "From desk")
        home.check(1).should eq(1)
        desk.check(1).should eq(1)

        twin_sync(home, desk).should eq({0, 0})

        home.check(5).should eq(1)
        home.listed.should eq(["Alpha", "Beta", "Gamma"])
        home.table.size.should eq(5)
        home.check(10).should eq(0)
        {"merge_conflicts", "write_conflicts"}.each do |table|
          home.db.db.query_one("SELECT COUNT(*) FROM #{table}", as: Int64).should eq(0)
        end

        # And the desk has it after the next sync, with nothing to decide.
        twin_sync(home, desk).should eq({0, 0})
        desk.check(15)
        desk.listed.should eq(["Alpha", "Beta", "Gamma"])
        desk.table.should eq(home.table)
        twin_sync(home, desk).should eq({0, 0})
      end
    end
  end
end
