require "./spec_helper"

# BUG DRAINRENAMELINKS (plan 280; SPEC note 1023, I4). When the copy
# renamed a note, the drain rebinds home's links to it the way a rename
# made at home does (Paul, 2026-10-31, on REVIEW 1024: "Rebind, like a
# local rename"). A local rename writes `::<stable id>` into every link to
# the old title while that title still resolves (`Notes#rename` ->
# `#bind_referrers!`); a drain used to land the new title and leave home's
# links naming a title nothing has any more.
#
# "Home" drains; "the copy" is the file coming home. Every example checks
# its own setup before it drains, so a fixture that never built its shape
# cannot pass.

private def dr_family(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "a")
      notes.create(nil, "Beta", body: "b")
      home.save
      home.publish_copy_to(copy_path)
      yield home, notes, copy_path
    end
  end
end

private def dr_in_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def dr_titled?(notes : Burl::Notes, title : String) : Burl::Note?
  notes.all.find { |n| n.title == title }
end

private def dr_titled(notes : Burl::Notes, title : String) : Burl::Note
  dr_titled?(notes, title) || raise "no note titled #{title.inspect}"
end

private def dr_body(notes : Burl::Notes, title : String) : String
  dr_titled(notes, title).body
end

private def dr_links_out(notes : Burl::Notes, title : String) : Array(String)
  notes.links_out(dr_titled(notes, title).id).map(&.title).sort
end

# `body` with Alpha's and Beta's stable ids written as `<alpha>` and
# `<beta>`, so bodies from two notebooks can be compared.
private def dr_shape(notes : Burl::Notes, body : String, alpha_title : String) : String
  body.gsub(dr_titled(notes, alpha_title).stable_id, "<alpha>")
    .gsub(dr_titled(notes, "Beta").stable_id, "<beta>")
end

# What a rename made at home does to `body`, which links "Alpha" and is
# written after Alpha exists: the body after `Notes#rename`, in
# `#dr_shape`. The drained body is compared with this rather than with a
# spelled-out string, so the drain is held to whatever the local rename
# does.
private def dr_local_rename_shape(body : String, new_title : String) : String
  with_test_db do |twin|
    notes = Burl::Notes.new(twin.db)
    alpha = notes.create(nil, "Alpha", body: "a")
    notes.create(nil, "Beta", body: "b")
    ref = notes.create(nil, "Ref", body: body)
    notes.rename(alpha.id, new_title)
    return dr_shape(notes, notes.find(ref.id).not_nil!.body, new_title)
  end
  raise "unreachable"
end

describe "DRAINRENAMELINKS: a rename that arrives by drain rebinds home's links" do
  # The P7 shape, red on master a889382c: Ref's text unchanged, and Ref
  # links to nothing.
  it "binds a link home wrote after the copy, exactly as a local rename does" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]]")
      home.save
      dr_links_out(notes, "Ref").should eq(["Alpha"])
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      result = home.import_from!(copy_path)
      result.conflict_count.should eq(0)
      alpha = dr_titled(notes, "Alpha Two")
      dr_body(notes, "Ref").should eq("see [[Alpha::#{alpha.stable_id}]]")
      # The rebind is inside the merged tree the import recorded, not a
      # write after it: the live root is the import's merged root.
      merged = home.db.query_one("SELECT merged_root FROM imports WHERE import_id = :id",
        result.import_id.not_nil!, as: Bytes)
      home.merkle.root_hash.should eq(Burl::Merkle.hex(merged))
      home.merkle.consistent?.should be_true
      dr_shape(notes, dr_body(notes, "Ref"), "Alpha Two")
        .should eq(dr_local_rename_shape("see [[Alpha]]", "Alpha Two"))
      dr_links_out(notes, "Ref").should eq(["Alpha Two"])
    end
  end

  # A local rename binds every resolvable link in a body it rewrites, not
  # only the renamed one, so the drain does the same.
  it "binds a referrer's other links too, as a local rename does" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]] and [[Beta]]")
      home.save
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      home.import_from!(copy_path)
      dr_shape(notes, dr_body(notes, "Ref"), "Alpha Two")
        .should eq(dr_local_rename_shape("see [[Alpha]] and [[Beta]]", "Alpha Two"))
      dr_links_out(notes, "Ref").should eq(["Alpha Two", "Beta"])
    end
  end

  # The absence control: a note linking only a note the copy did not
  # rename is byte-identical after the drain.
  it "leaves a home note that links an unrenamed note byte-identical" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]]")
      notes.create(nil, "Other ref", body: "see [[Beta]]")
      home.save
      before = dr_titled(notes, "Other ref")
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      home.import_from!(copy_path)
      dr_body(notes, "Ref").should contain("::") # the drain did bind something
      after = dr_titled(notes, "Other ref")
      after.body.should eq("see [[Beta]]")
      after.rich_spans.should eq(before.rich_spans)
      after.updated_at.should eq(before.updated_at)
    end
  end

  # The same absence control for a note the copy changed but did not
  # rename: only a title the drain writes is a rename.
  it "leaves a home note byte-identical when the copy changed only the text of the note it links" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]]")
      notes.create(nil, "Other ref", body: "see [[Beta]]")
      home.save
      dr_in_copy(copy_path) do |copy, cn|
        cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two")
        blocks = Burl::Blocks.new(copy.db)
        blocks.set_text(blocks.of(dr_titled(cn, "Beta").id).first.stable_id, "b, edited in the copy")
      end

      home.import_from!(copy_path)
      dr_body(notes, "Beta").should eq("b, edited in the copy")
      dr_body(notes, "Ref").should contain("::") # the drain did bind something
      dr_body(notes, "Other ref").should eq("see [[Beta]]")
    end
  end

  # Both sides renamed: a conflict is queued and home's title kept, so
  # home's links still resolve and the drain binds nothing. Taking the
  # copy's title goes through `Notes#rename`, which binds them then.
  it "binds nothing when both sides renamed, and binds when the copy's title is taken" do
    dr_family do |home, notes, copy_path|
      notes.rename(dr_titled(notes, "Alpha").id, "Alpha Home")
      notes.create(nil, "Ref", body: "see [[Alpha Home]]")
      home.save
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      home.import_from!(copy_path).conflict_count.should eq(1)
      dr_body(notes, "Ref").should eq("see [[Alpha Home]]")
      dr_links_out(notes, "Ref").should eq(["Alpha Home"])

      row = Burl::Conflicts.pending(home).find(&.scalar?) || raise "no scalar conflict"
      Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
      alpha = dr_titled(notes, "Alpha Two")
      dr_body(notes, "Ref").should eq("see [[Alpha Home::#{alpha.stable_id}]]")
      dr_links_out(notes, "Ref").should eq(["Alpha Two"])
    end
  end

  # The copy's own links: one it wrote before its rename was bound in the
  # copy and arrives bound once; one it wrote after names a title the copy
  # no longer had, and arrives as the copy wrote it.
  it "leaves links the copy wrote as the copy wrote them" do
    dr_family do |home, notes, copy_path|
      dr_in_copy(copy_path) do |_, cn|
        cn.create(nil, "Copy ref", body: "see [[Alpha]]")
        cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two")
        cn.create(nil, "Late ref", body: "see [[Alpha]]")
        dr_body(cn, "Copy ref").should contain("::")
        dr_body(cn, "Late ref").should eq("see [[Alpha]]")
      end

      home.import_from!(copy_path)
      alpha = dr_titled(notes, "Alpha Two")
      dr_body(notes, "Copy ref").should eq("see [[Alpha::#{alpha.stable_id}]]")
      dr_body(notes, "Late ref").should eq("see [[Alpha]]")
    end
  end

  # Reverting the import restores Ref's text as it was before the drain.
  it "restores Ref's old text when the import is reverted" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]]")
      home.save
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      import_id = home.import_from!(copy_path).import_id.not_nil!
      dr_body(notes, "Ref").should contain("::")
      snapshot = home.merkle.roots("history").find { |r| r.reason == "import #{import_id}" }
      home.revert_to!(snapshot.not_nil!.name)
      dr_body(notes, "Ref").should eq("see [[Alpha]]")
      dr_titled(notes, "Alpha").title.should eq("Alpha")
    end
  end

  # An archived referrer is left as a local rename leaves it: unbound, so
  # its link stops resolving (`Notes#bind_link_ids!`, `skips_archived?`).
  it "leaves an archived referrer unbound, as a local rename does" do
    dr_family do |home, notes, copy_path|
      ref = notes.create(nil, "Ref", body: "see [[Alpha]]")
      notes.set_archived(ref.id, true)
      home.save
      dr_titled(notes, "Ref").archived?.should be_true
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      home.import_from!(copy_path)
      dr_body(notes, "Ref").should eq("see [[Alpha]]")
      # And a local rename leaves the same body.
      with_test_db do |twin|
        tn = Burl::Notes.new(twin.db)
        alpha = tn.create(nil, "Alpha", body: "a")
        tref = tn.create(nil, "Ref", body: "see [[Alpha]]")
        tn.set_archived(tref.id, true)
        tn.rename(alpha.id, "Alpha Two")
        tn.find(tref.id).not_nil!.body.should eq("see [[Alpha]]")
      end
    end
  end

  # burl-support's F1, measured on 0d72341b: two renames in one drain.
  # Every link resolves against home's titles as they were before the
  # drain, as one local rename before the others would have bound them.
  it "binds each link to the note it named before the drain when the copy swaps two titles" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]] and [[Beta]]")
      home.save
      alpha = dr_titled(notes, "Alpha").stable_id
      beta = dr_titled(notes, "Beta").stable_id
      dr_in_copy(copy_path) do |_, cn|
        cn.rename(dr_titled(cn, "Alpha").id, "tmp")
        cn.rename(dr_titled(cn, "Beta").id, "Alpha")
        cn.rename(dr_titled(cn, "tmp").id, "Beta")
      end

      home.import_from!(copy_path).conflict_count.should eq(0)
      notes.all.find! { |n| n.stable_id == alpha }.title.should eq("Beta")
      dr_body(notes, "Ref").should eq("see [[Alpha::#{alpha}]] and [[Beta::#{beta}]]")
    end
  end

  # burl-support's F2, measured on 0d72341b: the copy's new title is one
  # home already has. Home's link to its own note stays on its own note.
  it "keeps home's link to a note whose title the renamed note now shares" do
    dr_family do |home, notes, copy_path|
      gamma = notes.create(nil, "Gamma", body: "g").stable_id
      notes.create(nil, "Ref", body: "see [[Alpha]] and [[Gamma]]")
      home.save
      alpha = dr_titled(notes, "Alpha").stable_id
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Gamma") }

      home.import_from!(copy_path)
      notes.all.count { |n| n.title == "Gamma" }.should eq(2)
      dr_body(notes, "Ref").should eq("see [[Alpha::#{alpha}]] and [[Gamma::#{gamma}]]")
    end
  end

  # burl-coordinator's ruling, 2026-11-01: only a line the drain left as
  # home had it is bound. A line of a home note the copy rewrote after its
  # own rename arrives as the copy wrote it, unbound.
  it "binds only the lines of a home note that the drain left as home had them" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", body: "a")
        ref = notes.create(nil, "Ref", body: "also")
        home.save
        home.publish_copy_to(copy_path)
        # Home's own line, written after the copy was made.
        blocks = Burl::Blocks.new(home.db)
        blocks.insert(ref.id, "see [[Alpha]]", before: blocks.of(ref.id).first.ordinal)
        home.save
        dr_in_copy(copy_path) do |copy, cn|
          cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two")
          copy_blocks = Burl::Blocks.new(copy.db)
          line = copy_blocks.of(dr_titled(cn, "Ref").id).first
          line.text.should eq("also")
          copy_blocks.set_text(line.stable_id, "also [[Alpha]], edited after the rename")
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        alpha = dr_titled(notes, "Alpha Two")
        dr_body(notes, "Ref").should eq("see [[Alpha::#{alpha.stable_id}]]\nalso [[Alpha]], edited after the rename")
      end
    end
  end
end

# A refusal after the rebind and before COMMIT: `Merkle#rebuild!` runs
# after it in `Import.apply!`, so refusing it there rolls back a rebind
# that has already been written.
module DrainRenameRefuse
  class_property rebuild_at = 0
  class_property fired = 0
end

class Burl::Merkle
  def rebuild! : String
    if DrainRenameRefuse.rebuild_at > 0
      DrainRenameRefuse.rebuild_at -= 1
      if DrainRenameRefuse.rebuild_at == 0
        DrainRenameRefuse.fired += 1
        begin
          @db.exec "SELECT * FROM drain_rename_refuse_no_such_table"
        rescue ex : SQLite3::Exception
          raise Burl::WriteRefused.new(ex)
        end
      end
    end
    previous_def
  end
end

describe "DRAINRENAMELINKS: a drain refused after the rebind" do
  it "leaves Ref as it was and the copy unconsumed, and applies on the retry" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]]")
      home.save
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      DrainRenameRefuse.fired = 0
      DrainRenameRefuse.rebuild_at = 1
      expect_raises(Burl::WriteRefused) { home.import_from!(copy_path) }
      DrainRenameRefuse.rebuild_at = 0
      DrainRenameRefuse.fired.should eq(1)
      dr_body(notes, "Ref").should eq("see [[Alpha]]")
      dr_titled?(notes, "Alpha").should_not be_nil

      result = home.import_from!(copy_path)
      result.nothing_to_do.should be_false
      dr_body(notes, "Ref").should eq("see [[Alpha::#{dr_titled(notes, "Alpha Two").stable_id}]]")
    end
  end
end

# A fork: Plan forked with Alpha under it, Ref written at home outside
# Plan after the fork, and the fork renames Alpha.
describe "DRAINRENAMELINKS: a rename that arrives from a fork" do
  it "binds home's link to the renamed note" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "p")
      notes.create(plan.id, "Alpha", body: "a")
      home.save
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan.id, fork_path)
        notes.create(nil, "Ref", body: "see [[Alpha]]")
        home.save
        dr_in_copy(fork_path) { |_, fn| fn.rename(dr_titled(fn, "Alpha").id, "Alpha Two") }

        home.import_from!(fork_path)
        alpha = dr_titled(notes, "Alpha Two")
        dr_body(notes, "Ref").should eq("see [[Alpha::#{alpha.stable_id}]]")
        dr_links_out(notes, "Ref").should eq(["Alpha Two"])
      end
    end
  end
end

describe "DRAINRENAMELINKS: the import preview names the notes a drained rename relinks (REVIEW 1074)" do
  # REVIEW 1074 (Paul, 2026-10-31): the import preview names each home
  # note a drained rename relinks, one `relinked` row per note, after the
  # `renamed` row, and counts it among the note changes. The drain's own
  # count agrees, so the footer says nothing differed (#450).
  it "names each relinked note in the preview, after the rename, and the drain counts it too" do
    dr_family do |home, notes, copy_path|
      notes.create(nil, "Ref", body: "see [[Alpha]]")
      notes.create(nil, "Reading list", body: "first [[Alpha]], then [[Beta]]")
      notes.create(nil, "Other ref", body: "see [[Beta]]")
      home.save
      dr_in_copy(copy_path) { |_, cn| cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two") }

      report = home.import_report(copy_path)
      rows = report.notes.map { |change| {change.kind, change.title} }
      rows.should eq([{"renamed", "Alpha Two"}, {"relinked", "Ref"}, {"relinked", "Reading list"}])
      # A preview writes nothing at home.
      dr_body(notes, "Ref").should eq("see [[Alpha]]")

      result = home.import_from!(copy_path)
      result.note_count.should eq(report.notes.size)
      dr_body(notes, "Ref").should contain("::")
    end
  end

  # A link the copy wrote is the copy's to bind, so a note whose only
  # link to the renamed note came from the copy is not relinked by the
  # drain, and is not named.
  it "does not name a note whose link the copy wrote" do
    dr_family do |home, notes, copy_path|
      dr_in_copy(copy_path) do |_, cn|
        cn.rename(dr_titled(cn, "Alpha").id, "Alpha Two")
        cn.create(nil, "Late ref", body: "see [[Alpha]]")
      end

      report = home.import_report(copy_path)
      report.notes.map(&.kind).should_not contain("relinked")
      home.import_from!(copy_path).note_count.should eq(report.notes.size)
    end
  end
end
