require "./spec_helper"

# A shader that looks like the one ADR-0023 exists for: the spinning
# diamond, reading §3's uniform contract. Its *content* is what matters to
# these specs only in that it is multi-line GLSL with the characters a
# naive round trip mangles — a `#` directive in column one, tabs, a
# trailing newline, and a `--` that is a decrement rather than a SQL
# comment.
private SPINNING_DIAMOND = <<-GLSL
  #version 330

  in vec2 fragTexCoord;
  out vec4 finalColor;

  uniform float frame;
  uniform float open;
  uniform float phase;
  uniform vec4 accent;

  void main() {
      float spin = frame * (0.02 + 0.08 * open) + phase;
      vec2 p = fragTexCoord - vec2(0.5);
      float c = cos(spin), s = sin(spin);
      p = vec2(c * p.x - s * p.y, s * p.x + c * p.y);
      int i = 4;
      i--;
      float d = abs(p.x) + abs(p.y);
      finalColor = d < 0.35 ? accent : vec4(0.0);
  }

  GLSL

describe Burl::Shaders do
  it "round-trips GLSL byte for byte" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      stored = shaders.create("diamond", SPINNING_DIAMOND)
      stored.name.should eq("diamond")
      # Byte equality, not a shape check, and for the same reason the v5
      # migration spec insists on it for note bodies: GLSL is whitespace-
      # and newline-significant in ways a "close enough" round trip
      # silently breaks. A `#version` line that lost its leading position
      # is a compile error on somebody else's machine only.
      stored.source.should eq(SPINNING_DIAMOND)
      shaders.find("diamond").not_nil!.source.should eq(SPINNING_DIAMOND)
    end
  end

  it "survives a close and reopen, which is the whole point of the table" do
    # ADR-0010: the `.burl` is the product. A shader that only existed for
    # the life of one connection would satisfy every other example here.
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
      ensure
        db.close
      end

      reopened = Burl::Database.open(path)
      begin
        reopened.db.scalar("PRAGMA user_version").as(Int64)
          .should eq(Burl::Migrate::CURRENT_VERSION)
        Burl::Shaders.new(reopened.db).find("diamond").not_nil!
          .source.should eq(SPINNING_DIAMOND)
      ensure
        reopened.close
      end
    end
  end

  it "keys identical sources to one hash and different ones apart" do
    # The compile cache's whole contract (ADR-0023 §2): twenty rows
    # wearing one icon compile one program. Two *rows* with the same
    # source therefore have to produce the same key even though they are
    # different rows, which is exactly what a name-keyed or rowid-keyed
    # cache would get wrong.
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      a = shaders.create("diamond", SPINNING_DIAMOND)
      b = shaders.create("diamond-copy", SPINNING_DIAMOND)
      c = shaders.create("other", SPINNING_DIAMOND + "\n// different\n")

      a.content_hash.should eq(b.content_hash)
      a.content_hash.should_not eq(c.content_hash)
      # SHA-256 hex, the same spelling `Burl::Merkle` and
      # `files.content_hash` use — a truncated or differently-cased key
      # would be a collision nobody could debug from a spinning icon.
      a.content_hash.should match(/\A[0-9a-f]{64}\z/)
      # And a caller holding source without a row computes the same key,
      # which is what an editor mid-edit and the icon UI both need.
      Burl::Shader.content_hash_of(SPINNING_DIAMOND).should eq(a.content_hash)
    end
  end

  it "moves the hash when the source changes, and only then" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      before = shaders.create("diamond", SPINNING_DIAMOND)
      after = shaders.set_source("diamond", SPINNING_DIAMOND + "\n// v2\n").not_nil!

      after.source.should eq(SPINNING_DIAMOND + "\n// v2\n")
      after.content_hash.should_not eq(before.content_hash)
      # The cache key is the only invalidation there is, so a source edit
      # that left it equal would leave the *old compiled program* on
      # screen with nothing anywhere reporting a problem.
      shaders.find("diamond").not_nil!.content_hash.should eq(after.content_hash)
      after.created_at.should eq(before.created_at)
    end
  end

  it "reports an updated_at the file actually holds" do
    # `bindings_spec`'s example of the same name, for the table it named
    # as the other half. SQLite takes a `RETURNING` row BEFORE the AFTER
    # triggers run, and `shaders_set_updated_at` is one, so a
    # `set_source` answering from `UPDATE ... RETURNING` is a whole write
    # behind -- and `burl_shader_set` reports that answer.
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("diamond", "// one")
      # The sleep is the assertion, for the reason `bindings_spec` gives:
      # the trigger's clock is millisecond `strftime`, so without it the
      # two stamps usually share a millisecond and the stale answer is
      # right by accident.
      sleep 2.milliseconds
      edited = shaders.set_source("diamond", "// two").not_nil!
      stored = shaders.find("diamond").not_nil!
      edited.updated_at.should eq(stored.updated_at)
    end
  end

  it "lets the trigger stamp updated_at rather than the client" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      created = shaders.create("diamond", "// one")
      created.updated_at.should eq(created.created_at)

      # The value is SQLite's own clock in SQLite's own format, which is
      # the reason `shaders_set_updated_at` exists at all: `burl-mcp` and
      # the app can both have this file open (ADR-0015), and two
      # client-side clocks writing one column is two answers.
      updated = shaders.set_source("diamond", "// two").not_nil!
      updated.updated_at.should match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\z/)
      updated.updated_at.should be >= created.updated_at
    end
  end

  it "answers nil for a name it does not have, rather than raising" do
    # `notes.icon` has no foreign key, so an unresolved name is an
    # ordinary answer and the caller draws the text marker. A raise here
    # would make a perfectly openable `.burl` fail to draw a row.
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.find("never-stored").should be_nil
      shaders.exists?("never-stored").should be_false
      shaders.set_source("never-stored", "// nope").should be_nil
      shaders.delete("never-stored").should be_false
    end
  end

  it "lists by name, and counts" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.count.should eq(0)
      shaders.create("zeta", "// z")
      shaders.create("alpha", "// a")
      shaders.create("mu", "// m")
      # Name order, not insertion order: the icon UI's list must not
      # reshuffle itself because a row was rewritten.
      shaders.all.map(&.name).should eq(["alpha", "mu", "zeta"])
      shaders.count.should eq(3)
    end
  end

  it "refuses a second shader under one name, on the schema's authority" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("diamond", "// one")
      expect_raises(SQLite3::Exception) do
        shaders.create("diamond", "// two")
      end
      shaders.find("diamond").not_nil!.source.should eq("// one")
    end
  end

  it "leaves a note's icon alone when the shader it names is deleted" do
    # **The design decision this table's schema comment argues for.** No
    # foreign key, so no cascade and no SET NULL — deleting an icon must
    # not rewrite the user's notes, because `notes.icon` is inside a
    # note's content hash and the rewrite would surface on the next sync
    # as an edit nobody made.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      shaders = Burl::Shaders.new(db.db)
      shaders.create("diamond", SPINNING_DIAMOND)
      note = notes.create(nil, "Wears an icon", icon: "diamond")
      before = notes.merkle.hash_of(note.id)

      shaders.delete("diamond").should be_true

      still_there = notes.find(note.id).not_nil!
      still_there.icon.should eq("diamond")
      # The note did not change, so its hash did not either. This is the
      # assertion that would fail under `ON DELETE SET NULL`.
      notes.merkle.hash_of(note.id).should eq(before)
      notes.merkle.consistent?.should be_true
      # And the icon simply resolves to nothing, which is the caller's
      # cue to draw the text marker.
      shaders.find(still_there.icon.not_nil!).should be_nil
    end
  end

  it "lets a note wear an icon no shader ever defined" do
    # A `.burl` that arrived from somewhere else, or one whose icon
    # namespace #123 decides is wider than shader names. Neither may make
    # the file unopenable, and a foreign key would have made both an
    # error at write time.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "From elsewhere", icon: "🌱")
      notes.find(note.id).not_nil!.icon.should eq("🌱")
      Burl::Shaders.new(db.db).find("🌱").should be_nil
    end
  end

  it "exports and restores through SQL like every other table" do
    # `Burl::SqlExport` walks `sqlite_schema` rather than a table list, so
    # this is a claim about the new table being ordinary rather than about
    # the exporter — including the trigger, which the export emits
    # alongside its table.
    #
    # And it is the one example that exercises `to_v7`'s guard for real.
    # A replayed export carries the current schema with **no**
    # `user_version` behind it, so `Migrate.run` on the reopened file
    # reads 0 and walks every step — `CREATE TABLE shaders` against a
    # database that already has one would raise here, on somebody's
    # freshly recovered notes, which is exactly the failure `table?`
    # exists to prevent.
    with_test_db do |db|
      Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
      sql = String.build { |io| Burl::SqlExport.write(db.db, io) }

      with_scratch_path do |scratch|
        replay_sql_script(sql, into: scratch)
        replayed = Burl::Database.open(scratch)
        begin
          Burl::Shaders.new(replayed.db).find("diamond").not_nil!
            .source.should eq(SPINNING_DIAMOND)
          replayed.db.scalar(
            "SELECT COUNT(*) FROM sqlite_schema " \
            "WHERE type = 'trigger' AND name = 'shaders_set_updated_at'"
          ).as(Int64).should eq(1)
        ensure
          replayed.close
        end
      end
    end
  end
end
