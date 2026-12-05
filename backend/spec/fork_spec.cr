require "./spec_helper"

# Plan 412, slice F1: `Burl::Fork.write!`. What the fork file holds, what
# it never holds, and home's record of it. `fork_base_spec.cr` proves the
# base this record pins; the last example here drains a fork written by
# the real writer against it.

private DEVICE = "fork-spec-device"

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def note_titled?(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |note| note.title == title }
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

# Home: Plan, with a child and a grandchild, links to Roadmap; Handoffs
# links to Plan. Roadmap lives under Product, which the fork leaves out.
# Every left-out note carries a word found nowhere else, so the fork's
# bytes can be searched for it.
private def seed(home : Burl::Database) : Nil
  notes = Burl::Notes.new(home.db)
  plan = notes.create(nil, "Plan", body: "plan line\nsee [[Roadmap]]")
  child = notes.create(plan.id, "Plan child", body: "child line")
  notes.create(child.id, "Plan grandchild", body: "grandchild line")
  product = notes.create(nil, "Product", body: "product LEFTOUTPRODUCT")
  notes.create(product.id, "Roadmap", body: "roadmap line")
  notes.create(nil, "Handoffs", body: "LEFTOUTHANDOFFS see [[Plan]]")
  secret = notes.create(nil, "Secret", body: "first LEFTOUTSECRET")
  Burl::Blocks.new(home.db).set_text(
    Burl::Blocks.new(home.db).of(secret.id)[0].stable_id, "second LEFTOUTSECRETTWO")
  home.save
end

private def with_home(&)
  with_test_db do |home|
    seed(home)
    with_scratch_path do |fork_path|
      yield home, fork_path
    end
  end
end

private def reading(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

private def tree(db : Burl::Database) : Array({String, String?})
  notes = Burl::Notes.new(db.db).all
  by_id = notes.index_by(&.id)
  notes.map { |n| {n.title, n.parent_id.try { |p| by_id[p].title }} }.sort_by { |(t, _)| t }
end

describe Burl::Fork do
  describe ".choose" do
    it "starts with the note, its children and the notes it links to" do
      with_home do |home, _|
        selection = Burl::Fork.choose(home, note_titled(home, "Plan").id)
        selection.top.map(&.title).should eq(["Plan", "Plan child", "Plan grandchild"])
        selection.linked.map(&.title).should eq(["Roadmap"])
        selection.count.should eq(4)
      end
    end

    it "changes with the boxes" do
      with_home do |home, _|
        plan = note_titled(home, "Plan").id
        only = Burl::Fork.choose(home, plan, Burl::Fork::Choices.new(children: false, links_out: false))
        only.notes.map(&.title).should eq(["Plan"])
        back = Burl::Fork.choose(home, plan, Burl::Fork::Choices.new(backlinks: true))
        back.linked.map(&.title).sort.should eq(["Handoffs", "Roadmap"])
      end
    end
  end

  describe ".write!" do
    it "writes exactly the carried notes, the linked one inside the folder" do
      with_home do |home, fork_path|
        result = Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        result.note_count.should eq(4)
        reading(fork_path) do |fork|
          tree(fork).should eq([
            {"Linked from home", nil},
            {"Plan", nil},
            {"Plan child", "Plan"},
            {"Plan grandchild", "Plan child"},
            {"Roadmap", "Linked from home"},
          ])
          note_titled(fork, "Plan").stable_id.should eq(note_titled(home, "Plan").stable_id)
          block_sid(fork, "Plan", 0).should eq(block_sid(home, "Plan", 0))
          note_titled(fork, "Plan").body.should eq(note_titled(home, "Plan").body)
          fork.merkle.consistent?.should be_true
          # ADR-0067: a copy starts with an empty log, the linked folder's
          # `create` row included (HV1).
          fork.db.scalar("SELECT count(*) FROM note_log").should eq(0)
        end
      end
    end

    # FIX F6 (desk test 1639): a fork keeps each note's own times. It
    # stamped every note with the moment of the fork, so a phone that
    # compares `updated_at` across syncs said "242 notes changed" when none
    # had. Home's times are set to fixed old ones first, so a fork that
    # stamped "now" cannot match them by luck. Four notes are carried: Plan
    # and its two below, and Roadmap, which Plan links to and the fork
    # brings in beside them (`Selection#linked`), so both of
    # `keep_times`' kinds are compared. The left-out ones are not in the
    # fork at all.
    it "keeps each carried note's created_at and updated_at as home has them" do
      with_home do |home, fork_path|
        home.db.exec("UPDATE notes SET created_at = '2026-10-17T15:00:26.337Z', " \
                     "updated_at = '2026-10-18T09:30:00.000Z' WHERE title != 'Plan grandchild'")
        home.db.exec("UPDATE notes SET created_at = '2026-01-02T03:04:05.006Z', " \
                     "updated_at = '2026-02-03T04:05:06.007Z' WHERE title = 'Plan grandchild'")
        home.save
        Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        at_home = Burl::Notes.new(home.db).all.to_h { |n| {n.stable_id, {n.created_at, n.updated_at}} }
        reading(fork_path) do |fork|
          carried = Burl::Notes.new(fork.db).all.select { |n| at_home.has_key?(n.stable_id) }
          carried.map(&.title).sort.should eq(["Plan", "Plan child", "Plan grandchild", "Roadmap"])
          carried.each do |n|
            {n.title, n.created_at, n.updated_at}.should eq({n.title, at_home[n.stable_id][0], at_home[n.stable_id][1]})
          end
        end
      end
    end

    # The file's bytes, not its rows: the object store, history and free
    # pages would all hold a left-out note's text if anything wrote it.
    it "holds no trace of a left-out note anywhere in the file" do
      with_home do |home, fork_path|
        Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        bytes = File.read(fork_path)
        {"LEFTOUTPRODUCT", "LEFTOUTHANDOFFS", "LEFTOUTSECRET", "LEFTOUTSECRETTWO"}.each do |word|
          bytes.includes?(word).should be_false
        end
        # The control: home's own file holds them, so the search can see.
        Burl::Database.open(home.path).close
        File.read(home.path).includes?("LEFTOUTSECRET").should be_true
      end
    end

    it "leaves home's tree alone and records the fork, surviving reopen and compaction" do
      with_home do |home, fork_path|
        before = home.merkle.root_hash
        result = Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        home.merkle.root_hash.should eq(before)
        home.save
        path = home.path
        home.close
        reading(path) do |again|
          again.compact!
          again.merkle.root_hash_named("fork:#{result.copy_id}").should eq(result.root)
          again.db.scalar("SELECT count(*) FROM published_copies WHERE copy_id = :id AND is_copy = 0",
            result.copy_id).should eq(1)
          again.merkle.root_children(result.root).size.should eq(2)
        end
        reading(fork_path) do |fork|
          fork.merkle.root_hash_named("fork:#{result.copy_id}").should eq(result.root)
          fork.db.scalar("SELECT is_copy FROM published_copies WHERE copy_id = :id",
            result.copy_id).should eq(1)
        end
      end
    end

    it "refuses an existing destination and writes nothing at home" do
      with_home do |home, fork_path|
        File.write(fork_path, "occupied")
        expect_raises(Burl::Fork::Error, /already exists/) do
          Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        end
        File.read(fork_path).should eq("occupied")
        home.db.scalar("SELECT count(*) FROM published_copies").should eq(0)
      end
    end

    it "with no linked notes, writes no folder" do
      with_home do |home, fork_path|
        Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path,
          Burl::Fork::Choices.new(links_out: false))
        reading(fork_path) { |fork| note_titled?(fork, "Linked from home").should be_nil }
      end
    end

    # F2 builds the import surface; this is only the engine underneath
    # it, run on a fork the real writer wrote.
    it "drains back an edited fork without touching a note it did not carry" do
      with_home do |home, fork_path|
        Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
        fork = Burl::Database.open(fork_path)
        begin
          Burl::Blocks.new(fork.db).set_text(block_sid(fork, "Plan child", 0), "child, edited in the fork")
        ensure
          fork.save
          fork.close
        end
        # The preview *Import from a copy...* shows first: it reads the fork
        # against the same base, and lists no deletion of a note it never
        # carried.
        preview = Burl::Import.report(home, fork_path, DEVICE)
        preview.nothing_to_do.should be_false
        preview.notes.none? { |change| change.kind == "deleted" }.should be_true
        preview.conflict_count.should eq(0)
        Burl::Import.apply!(home, fork_path, DEVICE)
        note_titled(home, "Plan child").body.should eq("child, edited in the fork")
        tree(home).map(&.[0]).should eq(
          ["Handoffs", "Plan", "Plan child", "Plan grandchild", "Product", "Roadmap", "Secret"])
        note_titled(home, "Roadmap").parent_id.should eq(note_titled(home, "Product").id)
      end
    end
  end
end

# Home: Rules > Plan > Plan child, each with guidance of its own, every
# level accepted on this machine.
private def with_governed_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    guidance = Burl::Guidance.new(home.db)
    rules = notes.create(nil, "Rules")
    plan = notes.create(rules.id, "Plan", body: "plan line")
    child = notes.create(plan.id, "Plan child", body: "child line")
    guidance.set(rules.id, ["never push"])
    guidance.set(plan.id, ["plan rule"])
    guidance.set(child.id, ["child rule"])
    [rules, plan, child].each { |n| guidance.accept!(n.id) }
    home.save
    with_scratch_path do |fork_path|
      yield home, fork_path, plan
    end
  end
end

describe "Burl::Fork and home's guidance" do
  it "carries the cascade flattened onto the forked note, refuses an edit to it, and keeps children's own" do
    with_governed_home do |home, fork_path, plan|
      expected = Burl::Guidance.new(home.db).cascade(plan.id).text.not_nil!
      expected.should contain("never push")
      Burl::Fork.write!(home, plan.id, fork_path)
      reading(fork_path) do |fork|
        guidance = Burl::Guidance.new(fork.db)
        top = note_titled(fork, "Plan")
        guidance.text(top.id).should eq(expected)
        guidance.text(note_titled(fork, "Plan child").id).should eq("child rule")
        Burl::FileSettings.new(fork.db, fork.merkle).get("guidance_from_home").should eq(top.stable_id)
        expect_raises(Burl::ReadOnly::FromHomeRefused, /from home, read-only/) do
          guidance.set(top.id, ["rewritten in the fork"])
        end
        guidance.text(top.id).should eq(expected)
        # The control: the same verb on a note the pin does not name.
        guidance.set(note_titled(fork, "Plan child").id, ["edited in the fork"])
        guidance.text(note_titled(fork, "Plan child").id).should eq("edited in the fork")
      end
    end
  end

  it "with the box unticked, carries no guidance at all" do
    with_governed_home do |home, fork_path, plan|
      Burl::Fork.write!(home, plan.id, fork_path, Burl::Fork::Choices.new(guidance: false))
      reading(fork_path) do |fork|
        fork.db.scalar("SELECT count(*) FROM guidance_blocks").should eq(0)
        fork.db.scalar("SELECT count(*) FROM file_settings WHERE key = 'guidance_from_home'").should eq(0)
        # Guidance or not, the fork names the note it was forked from.
        Burl::FileSettings.new(fork.db, fork.merkle).get("fork_of").should eq(plan.stable_id)
      end
    end
  end

  it "refuses to carry a cascade home cannot read whole, and writes nothing" do
    with_governed_home do |home, fork_path, plan|
      Burl::Guidance.new(home.db).unaccept!(note_titled(home, "Rules").id)
      expect_raises(Burl::Fork::Error, /cannot be carried/) do
        Burl::Fork.write!(home, plan.id, fork_path)
      end
      File.exists?(fork_path).should be_false
      home.db.scalar("SELECT count(*) FROM published_copies").should eq(0)
    end
  end
end

describe "Burl::Fork, what the dialog shows" do
  it "counts each box's notes whether or not it is ticked, without counting a child twice" do
    with_home do |home, _|
      notes = Burl::Notes.new(home.db)
      plan = note_titled(home, "Plan")
      # A link from Plan to its own child: already carried as a child.
      Burl::Blocks.new(home.db).set_text(block_sid(home, "Plan", 0), "plan line [[Plan child]]")
      notes.sync_links!(plan.id, note_titled(home, "Plan").body)
      notes.links_out(plan.id).size.should eq(2) # the fixture fired
      counts = Burl::Fork.candidates(home, plan.id)
      counts.children.should eq(2)
      counts.links_out.should eq(1)
      counts.backlinks.should eq(1)
      counts.guidance_levels.should eq(0)
      counts.guidance_blocked.should be_nil
    end
  end

  it "names the notes the fork's links point at but leaves out" do
    with_home do |home, _|
      plan = note_titled(home, "Plan").id
      Burl::Fork.left_out_links(home, Burl::Fork.choose(home, plan)).should eq([] of String)
      no_links = Burl::Fork.choose(home, plan, Burl::Fork::Choices.new(links_out: false))
      Burl::Fork.left_out_links(home, no_links).should eq(["Roadmap"])
    end
  end

  it "refuses to fork a notebook that has never been saved" do
    with_scratch_path do |fork_path|
      home = Burl::Database.in_memory("/nowhere/unsaved.burl")
      begin
        note = Burl::Notes.new(home.db).create(nil, "Plan")
        expect_raises(Burl::Fork::Error, /not been saved/) do
          Burl::Fork.write!(home, note.id, fork_path)
        end
        File.exists?(fork_path).should be_false
      ensure
        home.close
      end
    end
  end
end

describe "Burl::Fork and attachments (Paul, F1 review item 3: \"Yes, always\")" do
  it "an image in a carried note opens in the fork" do
    with_home do |home, fork_path|
      plan = note_titled(home, "Plan")
      png = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]
      Burl::Attachments.new(home.db).add(plan.id, "diagram.png", png, "image/png")
      Burl::Blocks.new(home.db).set_text(block_sid(home, "Plan", 0), "plan line ![the diagram](diagram.png)")
      home.save
      Burl::Fork.write!(home, plan.id, fork_path)
      reading(fork_path) do |fork|
        forked = note_titled(fork, "Plan")
        forked.body.should contain("![the diagram](diagram.png)")
        image = Burl::Attachments.new(fork.db).list(forked.id).find! { |a| a.filename == "diagram.png" }
        image.mime.should eq("image/png")
        Burl::Attachments.new(fork.db).open_bytes(image).should eq(png)
      end
    end
  end

  it "carries each carried note's embedded attachments, chunked too, even on an archived note, and never a shortcut" do
    with_home do |home, fork_path|
      atts = Burl::Attachments.new(home.db)
      child = note_titled(home, "Plan child")
      atts.add(note_titled(home, "Plan").id, "picture.png", "PNG bytes".to_slice, "image/png")
      atts.add_chunked(child.id, "big.bin", Bytes.new(3000) { |i| (i % 251).to_u8 })
      atts.add_shortcut(child.id, "/nowhere/on/that/machine.pdf")
      atts.add(note_titled(home, "Secret").id, "secret.txt", "LEFTOUTATTACHMENT".to_slice)
      grandchild = note_titled(home, "Plan grandchild")
      atts.add(grandchild.id, "kept.txt", "archived but carried".to_slice)
      Burl::Notes.new(home.db).set_archived(grandchild.id, true)
      home.save

      Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
      reading(fork_path) do |fork|
        got = Burl::Attachments.new(fork.db)
        plan = got.list(note_titled(fork, "Plan").id)
        plan.map(&.filename).should eq(["picture.png"])
        String.new(got.open_bytes(plan.first)).should eq("PNG bytes")
        plan.first.mime.should eq("image/png")
        kid = got.list(note_titled(fork, "Plan child").id)
        kid.map(&.filename).should eq(["big.bin"])
        got.open_bytes(kid.first).should eq(Bytes.new(3000) { |i| (i % 251).to_u8 })
        grand = note_titled(fork, "Plan grandchild")
        grand.archived?.should be_true
        String.new(got.open_bytes(got.list(grand.id).first)).should eq("archived but carried")
        fork.db.scalar("SELECT count(*) FROM shortcuts").should eq(0)
        fork.merkle.consistent?.should be_true
      end
      File.read(fork_path).includes?("LEFTOUTATTACHMENT").should be_false
      # The control: home's own file holds it uncompressed, so the search can see it.
      Burl::Database.open(home.path).close
      File.read(home.path).includes?("LEFTOUTATTACHMENT").should be_true
    end
  end
end

describe "Burl::Fork, from burl-support's break pass" do
  # K1: the two guidance writers Guidance#set did not cover.
  it "refuses a one-line edit to the guidance from home" do
    with_governed_home do |home, fork_path, plan|
      Burl::Fork.write!(home, plan.id, fork_path)
      reading(fork_path) do |fork|
        top = note_titled(fork, "Plan")
        guidance = Burl::Guidance.new(fork.db)
        line = guidance.of(top.id).first
        expect_raises(Burl::ReadOnly::FromHomeRefused) { guidance.set_line(line.stable_id, "loosened") }
        expect_raises(Burl::ReadOnly::FromHomeRefused) { guidance.set_line(line.stable_id, "loosened", nil) }
        guidance.of(top.id).first.text.should eq(line.text)
      end
    end
  end

  # K1: a drain INTO the fork, from a copy whose guidance changed (an
  # older burl ignores the pin, which is how such a copy is made).
  it "keeps the guidance from home through a drain into the fork, and queues nothing about it" do
    with_governed_home do |home, fork_path, plan|
      Burl::Fork.write!(home, plan.id, fork_path)
      with_scratch_path do |copy_path|
        fork = Burl::Database.open(fork_path)
        begin
          fork.save_copy_to(copy_path)
        ensure
          fork.close
        end
        copy = Burl::Database.open(copy_path)
        begin
          top = note_titled(copy, "Plan")
          copy.db.exec("UPDATE guidance_blocks SET text = 'loosened in a copy' WHERE note_id = :id", top.id)
          copy.merkle.rebuild!
        ensure
          copy.save
          copy.close
        end
        fork = Burl::Database.open(fork_path)
        begin
          before = Burl::Guidance.new(fork.db).text(note_titled(fork, "Plan").id)
          fork.import_from!(copy_path)
          Burl::Guidance.new(fork.db).text(note_titled(fork, "Plan").id).should eq(before)
          Burl::Conflicts.pending(fork).should be_empty
        ensure
          fork.close
        end
      end
    end
  end

  # K2: a name that is taken, though nothing a plain exists? sees.
  it "refuses a dangling symlink at the destination and leaves it alone" do
    with_home do |home, fork_path|
      File.symlink("/nowhere/at/all", fork_path)
      expect_raises(Burl::Fork::Error, /already exists/) do
        Burl::Fork.write!(home, note_titled(home, "Plan").id, fork_path)
      end
      File.symlink?(fork_path).should be_true
      File.readlink(fork_path).should eq("/nowhere/at/all")
      home.db.scalar("SELECT count(*) FROM published_copies").should eq(0)
    end
  end

  # K4: a remark somebody removed stays home.
  it "carries live remarks and leaves removed ones behind" do
    with_home do |home, fork_path|
      plan = note_titled(home, "Plan")
      line = block_sid(home, "Plan", 0)
      remarks = Burl::Annotations.new(home.db)
      remarks.annotate(plan.id, line, "LIVE REMARK")
      gone = remarks.annotate(plan.id, line, "REMOVEDREMARK")
      remarks.remove(gone.stable_id)
      home.save
      Burl::Fork.write!(home, plan.id, fork_path)
      reading(fork_path) do |fork|
        Burl::Annotations.new(fork.db).of(note_titled(fork, "Plan").id, include_removed: true)
          .map(&.text).should eq(["LIVE REMARK"])
      end
      File.read(fork_path).includes?("REMOVEDREMARK").should be_false
    end
  end
end

# burl-support's re-break (N1): a filesystem with no hard links, which is
# where a fork is often written (a FAT or exFAT stick, an SMB share).
describe "Burl::Fork.place, with no hard links" do
  no_links = ->(from : String, to : String) {
    raise File::Error.from_os_error("Error creating link", Errno::EPERM, file: from, other: to)
    nil
  }

  it "renames the file into place when the name is free" do
    with_scratch_path do |destination|
      temp = "#{destination}.forking-test"
      File.write(temp, "the fork")
      Burl::Fork.place(temp, destination, no_links)
      File.read(destination).should eq("the fork")
      File.exists?(temp).should be_false
    end
  end

  it "still refuses a name that is taken, and leaves it alone" do
    with_scratch_path do |destination|
      temp = "#{destination}.forking-test"
      File.write(temp, "the fork")
      File.write(destination, "occupied")
      expect_raises(Burl::Fork::Error, /already exists/) do
        Burl::Fork.place(temp, destination, no_links)
      end
      File.read(destination).should eq("occupied")
    end
  end

  it "passes any other failure through" do
    with_scratch_path do |destination|
      temp = "#{destination}.forking-test"
      File.write(temp, "the fork")
      full = ->(from : String, to : String) {
        raise File::Error.from_os_error("Error creating link", Errno::ENOSPC, file: from, other: to)
        nil
      }
      expect_raises(File::Error) { Burl::Fork.place(temp, destination, full) }
      File.exists?(destination).should be_false
      File.delete(temp)
    end
  end
end
