require "./spec_helper"

# Plan 1857 FORKDECOR: a fork carries the file's decoration. Paul ruled
# (plan 412, 2026-11-29) that a fork opens decorated the way home is, and
# a binding names a region of the window, not a note, so the decoration
# travels whole: every shader, every binding, and each binding's reach
# (`decor.reach.<region>`, plan 1857 G5).

private DRIFT = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(1.0); }\n"
private GRAIN = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.5); }\n"

private def decor_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == "Forked" } || raise "no note titled Forked"
end

private def with_decorated_home(decorated : Bool, &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Forked", body: "a line")
    if decorated
      shaders = Burl::Shaders.new(home.db)
      shaders.create("drift", DRIFT)
      shaders.create("grain", GRAIN)
      bindings = Burl::Bindings.new(home.db)
      bindings.set("divider", "drift")
      bindings.set("footer.rule", "grain")
      Burl::FileSettings.new(home.db, home.merkle).set!("decor.reach.divider", "32")
    end
    home.save
    with_scratch_path do |fork_path|
      yield home, fork_path
    end
  end
end

private def reading_fork(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

describe "Burl::Fork.write! and decoration (plan 1857 FORKDECOR)" do
  it "carries every shader and binding, with home's sources, names and times" do
    with_decorated_home(true) do |home, fork_path|
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      home_shaders = Burl::Shaders.new(home.db).all.map { |s| {s.name, s.source, s.created_at, s.updated_at} }
      home_bindings = Burl::Bindings.new(home.db).all.map { |b| {b.region, b.shader, b.created_at, b.updated_at} }
      reading_fork(fork_path) do |fork|
        Burl::Shaders.new(fork.db).all.map { |s| {s.name, s.source, s.created_at, s.updated_at} }.should eq(home_shaders)
        Burl::Bindings.new(fork.db).all.map { |b| {b.region, b.shader, b.created_at, b.updated_at} }.should eq(home_bindings)
      end
    end
  end

  it "carries each binding's reach" do
    with_decorated_home(true) do |home, fork_path|
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      reading_fork(fork_path) do |fork|
        Burl::FileSettings.new(fork.db, fork.merkle).get("decor.reach.divider").should eq("32")
      end
    end
  end

  it "records in the fork the decoration it was written with, and leaves home's tree alone" do
    with_decorated_home(true) do |home, fork_path|
      before = home.merkle.root_hash
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      home.merkle.root_hash.should eq(before)
      reading_fork(fork_path) do |fork|
        base = Burl::DecorDrain::Base.parse(Burl::FileSettings.new(fork.db, fork.merkle).get("decor_base")).not_nil!
        base.shaders.keys.should eq(["drift", "grain"])
        base.bindings.should eq({"divider" => "drift", "footer.rule" => "grain"})
      end
    end
  end

  it "writes no decoration from a home that has none (the absence control)" do
    with_decorated_home(false) do |home, fork_path|
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      reading_fork(fork_path) do |fork|
        Burl::Shaders.new(fork.db).count.should eq(0)
        Burl::Bindings.new(fork.db).count.should eq(0)
      end
    end
  end
end

private DEVICE = "fork-decoration-spec"

private def editing_fork(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

describe "Burl::Import of a fork's decoration (plan 1857 FORKDECOR)" do
  it "brings home a shader edited and a region bound in the fork, one preview row each" do
    with_decorated_home(true) do |home, fork_path|
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      editing_fork(fork_path) do |fork|
        Burl::Shaders.new(fork.db).set_source("drift", DRIFT.sub("1.0", "0.25"))
        Burl::Bindings.new(fork.db).set("context.rule", "drift")
      end
      preview = Burl::Import.report(home, fork_path, DEVICE)
      preview.nothing_to_do.should be_false
      preview.decoration.should eq(["drift changed", "context.rule bound to drift"])
      preview.decoration_line.should eq("2 decoration changes:")
      result = Burl::Import.apply!(home, fork_path, DEVICE)
      result.decoration_changed.should eq(2)
      Burl::Shaders.new(home.db).find("drift").not_nil!.source.should contain("0.25")
      Burl::Bindings.new(home.db).find("context.rule").not_nil!.shader.should eq("drift")
      # Drained again, the same fork brings nothing more.
      Burl::Import.report(home, fork_path, DEVICE).decoration.should be_empty
    end
  end

  it "shows no decoration row, and leaves home's decoration as it is, when the fork changed none" do
    with_decorated_home(true) do |home, fork_path|
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      Burl::Shaders.new(home.db).set_source("grain", GRAIN.sub("0.5", "0.6"))
      before = Burl::DecorDrain.shaders_on(home.db).map(&.source)
      Burl::Import.report(home, fork_path, DEVICE).decoration.should be_empty
      Burl::Import.apply!(home, fork_path, DEVICE)
      Burl::DecorDrain.shaders_on(home.db).map(&.source).should eq(before)
    end
  end

  it "keeps both of a shader changed at home and in the fork, the fork's as drift-fork" do
    with_decorated_home(true) do |home, fork_path|
      Burl::Fork.write!(home, decor_note(home).id, fork_path)
      editing_fork(fork_path) do |fork|
        Burl::Shaders.new(fork.db).set_source("drift", DRIFT.sub("1.0", "0.7"))
      end
      Burl::Shaders.new(home.db).set_source("drift", DRIFT.sub("1.0", "0.85"))
      Burl::Import.report(home, fork_path, DEVICE).decoration.should eq(
        ["drift changed here and in the fork: the fork's comes in as drift-fork"])
      Burl::Import.apply!(home, fork_path, DEVICE)
      shaders = Burl::Shaders.new(home.db)
      shaders.find("drift").not_nil!.source.should contain("0.85")
      shaders.find("drift-fork").not_nil!.source.should contain("0.7")
    end
  end
end
