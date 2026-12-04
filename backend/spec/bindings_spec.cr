require "./spec_helper"

describe Burl::Bindings do
  it "binds a region to a shader and reads it back" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      binding, created = bindings.set("divider", "grain")
      created.should be_true
      binding.region.should eq("divider")
      binding.shader.should eq("grain")
      bindings.find("divider").not_nil!.shader.should eq("grain")
    end
  end

  it "survives a close and reopen, which is the whole point of the table" do
    # #250's AC 3, the storage half: "I close and reopen the file and
    # every decoration is still there. Nothing decoration-related is in
    # settings.json." ADR-0024 §10 D1 is the rule underneath it -- a
    # decoration lives in the `.burl` and nowhere else -- and a binding
    # that only existed for the life of one connection would satisfy
    # every other example in this file.
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Bindings.new(db.db).set("panel.help.border", "ink")
      ensure
        db.close
      end

      reopened = Burl::Database.open(path)
      begin
        binding = Burl::Bindings.new(reopened.db).find("panel.help.border")
        binding.not_nil!.shader.should eq("ink")
      ensure
        reopened.close
      end
    end
  end

  it "keeps the decoration across a save, which rewrites the whole file" do
    # The other half of "closes and reopens": `Database#save` is not a
    # no-op copy, it rebuilds ADR-0011's lean ZIP tail over a fresh
    # `VACUUM INTO` image, and every schema step in `Migrate` charges
    # one at first open. A table nothing in that path knows about is
    # exactly the kind of thing that could be left behind by it, and
    # "nothing knows about it" is not an argument that it survives --
    # running the save is.
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Bindings.new(db.db).set("footer.rule", "grain")
        db.save
      ensure
        db.close
      end

      reopened = Burl::Database.open(path)
      begin
        Burl::Bindings.new(reopened.db).find("footer.rule").not_nil!.shader.should eq("grain")
      ensure
        reopened.close
      end
    end
  end

  it "rebinds a region rather than adding a second row for it" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      bindings.set("divider", "grain")
      binding, created = bindings.set("divider", "ink")
      created.should be_false
      binding.shader.should eq("ink")
      # The primary key is the region, so a region wears one shader.
      # ADR-0024 binds *a* shader to *a* region throughout, and a second
      # one would need a compositing order §2's uniform contract does
      # not describe.
      bindings.count.should eq(1)
      bindings.all.map(&.shader).should eq(["ink"])
    end
  end

  it "reports an updated_at the file actually holds" do
    # The `RETURNING`-before-trigger trap, asserted rather than
    # commented. SQLite reports a `RETURNING` row as it stood *before*
    # the AFTER triggers ran, so taking the row out of the upsert's
    # `RETURNING` -- which is what `Shaders#set_source` does -- would
    # hand back the previous `updated_at` while the table held the new
    # one. `Bindings#set` reads the row back for exactly this reason.
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      bindings.set("divider", "grain")
      # **The sleep is the assertion, not politeness.** The trigger's
      # clock is `strftime(..., 'now')` at millisecond resolution, so
      # without it the two stamps are usually the *same* millisecond
      # and the `RETURNING` shape -- which reports the pre-trigger
      # value -- answers correctly by accident. Measured by the support
      # seat on 2026-09-26: with the mutation in and no sleep, this
      # example passes in 170-185 of 200 trials once the writes are
      # fast (`synchronous=NORMAL`, `/dev/shm`, or `:memory:`), so on
      # this machine it was catching the defect roughly one run in
      # eight and would have been silent on a faster disk. Two
      # milliseconds puts the rebind in a different millisecond every
      # time.
      sleep 2.milliseconds
      rebound, _ = bindings.set("divider", "ink")
      # Compared against the file rather than against a moment: the
      # claim is that `#set` answers with what the table now holds, and
      # under `RETURNING` it is a whole write behind. `created_at` is
      # deliberately NOT asserted here -- it is equal under both
      # shapes, so it would look like a control and could never fail.
      # Its real invariant (the trigger must not touch it) is the next
      # example's.
      stored = bindings.find("divider").not_nil!
      rebound.updated_at.should eq(stored.updated_at)
    end
  end

  it "moves updated_at when a region is rebound" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      first, _ = bindings.set("divider", "grain")
      # Forced past the trigger clock's millisecond resolution, so this
      # asserts that the trigger fired rather than that two statements
      # ran quickly. Without `bindings_set_updated_at` the second row's
      # `updated_at` is still the `DEFAULT` written by the INSERT.
      sleep 2.milliseconds
      second, _ = bindings.set("divider", "ink")
      second.updated_at.should_not eq(first.updated_at)
      second.created_at.should eq(first.created_at)
    end
  end

  it "unbinds a region, and says whether there was anything to unbind" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      bindings.set("divider", "grain")
      bindings.delete("divider").should be_true
      bindings.find("divider").should be_nil
      bindings.exists?("divider").should be_false
      # AC 5 is a row disappearing rather than a flag being cleared,
      # which is why there is no `enabled` column: an unbound region and
      # a region in an undecorated file are the same state.
      bindings.delete("divider").should be_false
    end
  end

  it "stores a region name nothing draws, because an unknown name is not an error" do
    # ADR-0024 §1: "An unknown target id is ignored and draws the
    # default." A `.burl` decorated by a newer burl, naming a region
    # this build does not have, must open -- so there is no CHECK, no
    # lookup table and no refusal here. `backend/` holds no list of
    # region names at all, and §1 rules out giving it one.
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      binding, created = bindings.set("no.such.region.in.any.burl", "grain")
      created.should be_true
      binding.region.should eq("no.such.region.in.any.burl")
      bindings.find("no.such.region.in.any.burl").not_nil!.shader.should eq("grain")
    end
  end

  it "stores a binding whose shader is not in this file" do
    # The dangling binding is a legal state and schema.sql argues for
    # it at length: `Shaders#delete` leaves `notes.icon` alone for the
    # same reason, and putting the source back under the same name
    # brings both the icons and the decorations back. A foreign key
    # would make `burl_shader_delete`'s undo incomplete.
    with_test_db do |db|
      Burl::Shaders.new(db.db).create("grain", "// glsl")
      bindings = Burl::Bindings.new(db.db)
      bindings.set("divider", "grain")

      Burl::Shaders.new(db.db).delete("grain").should be_true
      still = bindings.find("divider").not_nil!
      still.shader.should eq("grain")
      Burl::Shaders.new(db.db).find("grain").should be_nil

      # And the restore is symmetrical: the decoration was never
      # touched, so putting the shader back is the whole of the undo.
      Burl::Shaders.new(db.db).create("grain", "// glsl")
      Burl::Shaders.new(db.db).exists?(bindings.find("divider").not_nil!.shader).should be_true
    end
  end

  it "lists in region order and finds every binding on one shader" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      bindings.set("footer.rule", "grain")
      bindings.set("divider", "grain")
      bindings.set("context.rule", "ink")

      bindings.all.map(&.region).should eq(["context.rule", "divider", "footer.rule"])
      bindings.count.should eq(3)
      bindings.for_shader("grain").map(&.region).should eq(["divider", "footer.rule"])
      bindings.for_shader("ink").map(&.region).should eq(["context.rule"])
      bindings.for_shader("absent").should be_empty
    end
  end

  it "is outside the merkle tree, so decorating does not move a note or the root" do
    # schema.sql argues this beside the table and it is the half of the
    # design most easily assumed the other way, because `file_settings`
    # -- the other database-level fact -- *is* in the tree as an object
    # of its own kind (ADR-0040). A binding that moved the root hash
    # would put a decoration into every drain and around ADR-0024 §5's
    # one trust decision, which is what ADR-0023 §5 forbids.
    #
    # Asserted against the live root hash rather than against a grep of
    # `merkle.cr`: a grep says nobody wrote the table's name, and this
    # says the hash does not move.
    with_test_db do |db|
      before = db.merkle.update_root!
      Burl::Bindings.new(db.db).set("divider", "grain")
      db.merkle.update_root!.should eq(before)

      # The control: something that IS in the tree moves it, in the same
      # example, so "the hash did not move" is a fact about bindings
      # rather than about this database being inert or this root being
      # cached.
      Burl::FileSettings.new(db.db, db.merkle, "dev-spec").set!("theme", "solarized-light")
      db.merkle.update_root!.should_not eq(before)
    end
  end

  # Plan 186 slice 9, burl-ff's D2: Decorate mode's Bind on a shader a
  # second writer deleted while the panel was open. The check is inside
  # the write transaction, and the control binds the same name while it
  # still exists.
  describe "#set_if_shader_exists" do
    it "binds when the shader exists (the control)" do
      with_test_db do |db|
        Burl::Shaders.new(db.db).create("grain", "#version 330")
        result = Burl::Bindings.new(db.db).set_if_shader_exists("divider", "grain")
        result.should_not be_nil
        Burl::Bindings.new(db.db).find("divider").try(&.shader).should eq("grain")
      end
    end

    it "writes nothing and answers nil when the shader is gone" do
      with_test_db do |db|
        shaders = Burl::Shaders.new(db.db)
        shaders.create("grain", "#version 330")
        shaders.delete("grain")
        Burl::Bindings.new(db.db).set_if_shader_exists("divider", "grain").should be_nil
        Burl::Bindings.new(db.db).find("divider").should be_nil
      end
    end

    it "leaves an existing binding alone when the new shader is gone" do
      with_test_db do |db|
        shaders = Burl::Shaders.new(db.db)
        shaders.create("grain", "#version 330")
        bindings = Burl::Bindings.new(db.db)
        bindings.set("divider", "grain")
        bindings.set_if_shader_exists("divider", "inkpool").should be_nil
        bindings.find("divider").try(&.shader).should eq("grain")
      end
    end
  end
end

# Per-binding reach (plan 1857 G5, mechanics ruled by burl-coordinator on
# 2026-12-02 and 2026-12-03): a binding's own reach is the portable
# `file_settings` key `decor.reach.<region>`, with no format bump, and it
# belongs to the binding it was set with. Unbinding a region, or binding
# it to a different shader, forgets it in the same transaction, so a
# person who binds another shader there sees that shader's own reach.
describe "a binding's reach" do
  it "is a portable file setting named for its region" do
    with_test_db do |db|
      key = Burl::FileSettings.reach_key("divider")
      key.should eq("decor.reach.divider")
      Burl::FileSettings.portable?(key).should be_true
      Burl::FileSettings.portable?("decor.reach.").should be_false
      Burl::FileSettings.portable?("decor.width.divider").should be_false
      settings = Burl::FileSettings.new(db.db, db.merkle)
      settings.set!(key, "32").should be_true
      settings.get(key).should eq("32")
      db.merkle.consistent?.should be_true
    end
  end

  it "reads every region's reach, skipping a value that is not a number" do
    with_test_db do |db|
      settings = Burl::FileSettings.new(db.db, db.merkle)
      settings.set!(Burl::FileSettings.reach_key("divider"), "32")
      settings.set!(Burl::FileSettings.reach_key("panel.settings"), "80")
      settings.set!(Burl::FileSettings.reach_key("footer.rule"), "tall")
      settings.set!("font_size", "14")
      Burl::FileSettings.reaches(db.db).should eq({"divider" => 32, "panel.settings" => 80})
    end
  end

  it "is forgotten when its region is unbound, in the unbind's own write" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "A note", body: "so the root has a child")
      bindings = Burl::Bindings.new(db.db)
      bindings.set("divider", "edge-fire")
      bindings.set("footer.rule", "edge-fire")
      before = db.merkle.root_hash
      settings = Burl::FileSettings.new(db.db, db.merkle)
      settings.set!(Burl::FileSettings.reach_key("divider"), "32")
      settings.set!(Burl::FileSettings.reach_key("footer.rule"), "80")

      bindings.delete("divider").should be_true
      settings.get(Burl::FileSettings.reach_key("divider")).should be_nil
      # Another region's reach is its own.
      settings.get(Burl::FileSettings.reach_key("footer.rule")).should eq("80")
      settings.unset!(Burl::FileSettings.reach_key("footer.rule"))
      # The root is republished with the row gone, so it is back where it was.
      db.merkle.root_hash.should eq(before)
      db.merkle.consistent?.should be_true
    end
  end

  it "is forgotten when its region is bound to a different shader, and kept on a rebind to the same one" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      settings = Burl::FileSettings.new(db.db, db.merkle)
      key = Burl::FileSettings.reach_key("divider")
      bindings.set("divider", "edge-fire")
      settings.set!(key, "32")

      bindings.set("divider", "edge-fire")
      settings.get(key).should eq("32")

      bindings.set("divider", "drift")
      settings.get(key).should be_nil
      db.merkle.consistent?.should be_true
    end
  end

  it "is set with its binding in one write, and a reach of nil leaves the shader's own" do
    with_test_db do |db|
      Burl::Shaders.new(db.db).create("edge-fire", "void main() {}")
      bindings = Burl::Bindings.new(db.db)
      settings = Burl::FileSettings.new(db.db, db.merkle)
      key = Burl::FileSettings.reach_key("divider")

      bindings.bind_at_reach("divider", "edge-fire", 32).should_not be_nil
      bindings.find("divider").not_nil!.shader.should eq("edge-fire")
      settings.get(key).should eq("32")

      bindings.bind_at_reach("divider", "edge-fire", nil).should_not be_nil
      settings.get(key).should be_nil
      db.merkle.consistent?.should be_true
    end
  end

  it "is not written when the shader is gone, and nor is the binding" do
    with_test_db do |db|
      bindings = Burl::Bindings.new(db.db)
      bindings.bind_at_reach("divider", "edge-fire", 32).should be_nil
      bindings.find("divider").should be_nil
      Burl::FileSettings.new(db.db, db.merkle).get(Burl::FileSettings.reach_key("divider")).should be_nil
    end
  end
end
