require "./spec_helper"

# The drain's fourth outcome, which `import_spec.cr` names in its header
# and then does not test: `Notes#set_body` re-mints a changed line's
# `stable_id` (the identity rule in `notes.cr`, implemented by
# `Blocks#replace_all`), and the tiers in `Import::Pass#merge_blocks` are
# defined over *identity*. So when both files rewrite the same line
# through a whole-body writer -- the MCP server's `burl_note_set_body`
# without a base, the CLI, any importer -- the drain never sees "one
# block, two edits". It sees the base block gone on both sides and one
# unknown block *added* on each, and an added block has no base to
# compare against: mine's is "mine added it, theirs never saw it", theirs'
# is "theirs added it". Both survive, `Diff3` never runs, and nothing is
# queued -- `conflict_count` is 0 and the note holds both versions of the
# line.
#
# This is a documented behaviour ("a different scenario", the header
# says) with nothing asserting it, which is the shape #205 and #221 both
# warn about: a rule written down and never measured is a rule that can
# change without anybody noticing. The explainer in
# https://developmeh.com/merkle-merge-explainer.html draws this edge, and a diagram of a
# rule needs the rule pinned. The assertion that carries the mechanism
# is the last one: the two surviving blocks carry *different* stable ids
# from each other and from the base block. Without it, two lines
# surviving could be any of three things -- a re-mint, a keep-both that
# some future resolver grew, or an ordinal collision -- and the test
# could not tell them apart.
#
# Everything goes through the real verbs, as `import_spec.cr` does, and
# for the same reason: forging identities would prove nothing about the
# app. The fixture is asserted to have fired before the outcome is read
# (both sides genuinely replaced the base block; the drain genuinely
# wrote an `imports` row), because a fixture that stops firing looks
# exactly like a passing test.

private DEVICE = "import-remint-spec-device"

# One note, published. The second line is there so the example can also
# show what identity preservation looks like next to a re-mint: a line
# `set_body` finds textually unchanged at its index keeps its id on
# both sides, and arrives at the drain as one block, not three.
private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Groceries", body: "Buy bread\nPay rent")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

# `import_spec.cr`'s idiom: open the copy, mutate it, leave it at rest
# the way a second device would before handing the file back.
private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Blocks.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def blocks_of(db : Burl::Database, title : String) : Array(Burl::Blocks::Block)
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)
end

private def expect_coherent(db : Burl::Database)
  db.merkle.consistent?.should be_true
  Burl::Blocks.new(db.db).consistent?.should be_true
  dangling_object_refs(db).should be_empty
end

describe Burl::Import do
  describe "the re-mint edge" do
    it "both sides rewriting one line through set_body keeps both lines, queues nothing, and each survivor is a new identity" do
      with_fork do |home, copy_path, _|
        base_blocks = blocks_of(home, "Groceries")
        base_sid = base_blocks[0].stable_id
        kept_sid = base_blocks[1].stable_id

        # Theirs: the whole-body write, as the MCP server or the CLI
        # would make it.
        with_copy(copy_path) do |copy, notes, _|
          notes.set_body(note_titled(copy, "Groceries").id, "Buy sourdough bread\nPay rent")
          # The fixture fired on theirs' side: the first block is a new
          # identity carrying the new text, the second kept its id.
          theirs = blocks_of(copy, "Groceries")
          theirs.map(&.text).should eq(["Buy sourdough bread", "Pay rent"])
          theirs[0].stable_id.should_not eq(base_sid)
          theirs[1].stable_id.should eq(kept_sid)
        end

        # Mine: the same verb, the same line, a different rewrite.
        Burl::Notes.new(home.db).set_body(note_titled(home, "Groceries").id, "Buy rye bread\nPay rent")
        mine = blocks_of(home, "Groceries")
        mine.map(&.text).should eq(["Buy rye bread", "Pay rent"])
        mine[0].stable_id.should_not eq(base_sid)
        mine[1].stable_id.should eq(kept_sid)
        mine_sid = mine[0].stable_id
        home.save

        result = home.import_from!(copy_path)

        # The drain fired: it did something, and it recorded itself.
        result.nothing_to_do.should be_false
        home.db.scalar("SELECT COUNT(*) FROM imports WHERE import_id = :id", result.import_id)
          .should eq(1)
        result.merged_root.should eq(home.merkle.root_hash)

        # The outcome the code produces: no conflict, both lines present.
        result.conflict_count.should eq(0)
        home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
        merged = blocks_of(home, "Groceries")
        merged.map(&.text).sort.should eq(["Buy rye bread", "Buy sourdough bread", "Pay rent"])
        note_titled(home, "Groceries").body.split('\n').sort
          .should eq(["Buy rye bread", "Buy sourdough bread", "Pay rent"])

        # The mechanism: three distinct identities, none of them the
        # base's, for the two rewrites -- and the untouched line still
        # under the id it was born with.
        rye = merged.find! { |b| b.text == "Buy rye bread" }
        sourdough = merged.find! { |b| b.text == "Buy sourdough bread" }
        rent = merged.find! { |b| b.text == "Pay rent" }
        rye.stable_id.should eq(mine_sid)
        rye.stable_id.should_not eq(base_sid)
        sourdough.stable_id.should_not eq(base_sid)
        sourdough.stable_id.should_not eq(rye.stable_id)
        rent.stable_id.should eq(kept_sid)
        merged.map(&.stable_id).uniq.size.should eq(3)

        expect_coherent(home)
      end
    end

    it "the same two rewrites through set_text -- identity kept -- are one block and one queued conflict" do
      # The control: the identical texts, through the editor-shaped
      # verb that keeps a block's id. This is `import_spec.cr`'s tier 3
      # restated over this fixture, so the two examples differ in
      # exactly one thing -- which verb wrote the line -- and the
      # difference in outcome is attributable to identity alone.
      with_fork do |home, copy_path, _|
        base_sid = blocks_of(home, "Groceries")[0].stable_id
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(base_sid, "Buy sourdough bread")
        end
        Burl::Blocks.new(home.db).set_text(base_sid, "Buy rye bread")
        home.save

        result = home.import_from!(copy_path)
        result.nothing_to_do.should be_false
        result.conflict_count.should eq(1)
        note_titled(home, "Groceries").body.should eq("Buy rye bread\nPay rent")
        home.db.scalar("SELECT block_stable_id FROM merge_conflicts WHERE import_id = :id",
          result.import_id).should eq(base_sid)
        expect_coherent(home)
      end
    end
  end
end
