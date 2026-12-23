require "./spec_helper"

# Plan 1009, slice 17, BOARD-MOVE-MERGE: both copies rearranged one
# headings board while apart. Each example is one of the cases measured
# for review 1100 (HC1 to HC6), written with `Blocks#reorder` and
# `Blocks#set_text`, the editor-shaped writes that keep a line's
# identity. Before this slice the import kept one line order per note,
# so when both copies moved lines the copy's moves were set aside.

private BMM_BODY = <<-MD
  ## Release v1.69 {board}

  ### Todo {swimlane}
  - [ ] cut the v1.69 notes
  - [ ] tables: burl-md reads rows

  ### Doing {swimlane}
  - [ ] boards: draw the lanes
  - [ ] record the goldens

  ### Done {swimlane}
  - [x] fork guidance read-only

  ## Notes

  After the board.
  MD

private BMM_TITLE  = "Board"
private BMM_DEVICE = "laptop-copy"

private CUT    = "- [ ] cut the v1.69 notes"
private TABLES = "- [ ] tables: burl-md reads rows"
private DRAW   = "- [ ] boards: draw the lanes"
private RECORD = "- [ ] record the goldens"
private FORK   = "- [x] fork guidance read-only"

private def bmm_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, BMM_TITLE, body: BMM_BODY)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def bmm_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Blocks.new(copy.db, device_id: BMM_DEVICE)
  ensure
    copy.save
    copy.close
  end
end

private def bmm_id(db : Burl::Database) : Int64
  (Burl::Notes.new(db.db).all.find { |n| n.title == BMM_TITLE } || raise "no note").id
end

private def bmm_body(db : Burl::Database) : String
  Burl::Notes.new(db.db).find(bmm_id(db)).not_nil!.body
end

# Moves the lines whose text is in *texts*, in that order, to just after
# the line whose text is *after*.
private def bmm_move(db : Burl::Database, blocks : Burl::Blocks, texts : Array(String), after : String)
  id = bmm_id(db)
  lines = blocks.of(id)
  moving = texts.map { |t| lines.find! { |b| b.text == t } }
  anchor = lines.find! { |b| b.text == after }
  rest = lines.reject { |b| moving.any? { |m| m.stable_id == b.stable_id } }
  at = rest.index! { |b| b.stable_id == anchor.stable_id }
  prev = anchor.ordinal
  stop = rest[at + 1]?.try(&.ordinal)
  moving.each do |m|
    blocks.reorder(m.stable_id, after: prev, before: stop)
    prev = blocks.of(id).find! { |b| b.stable_id == m.stable_id }.ordinal
  end
end

# Column drag: the Doing lane's four lines (heading, two cards, blank)
# to just after the blank under the board's heading.
private def bmm_doing_first(db : Burl::Database, blocks : Burl::Blocks)
  id = bmm_id(db)
  lines = blocks.of(id)
  lines[6].text.should eq("### Doing {swimlane}")
  prev = lines[1].ordinal
  stop = lines[2].ordinal
  lines[6, 4].each do |m|
    blocks.reorder(m.stable_id, after: prev, before: stop)
    prev = blocks.of(id).find! { |b| b.stable_id == m.stable_id }.ordinal
  end
end

# Adds *texts* under the line whose text is *under*, or right above the
# first lane when it is nil.
private def bmm_insert(db : Burl::Database, blocks : Burl::Blocks, under : String?, *texts : String)
  id = bmm_id(db)
  lines = blocks.of(id)
  at = under ? lines.index! { |b| b.text == under } : lines.index!(&.text.starts_with?("### ")) - 1
  prev = lines[at].ordinal
  stop = lines[at + 1]?.try(&.ordinal)
  texts.each do |text|
    blocks.insert(id, text, after: prev, before: stop)
    prev = blocks.of(id).find! { |b| b.text == text }.ordinal
  end
end

private def bmm_edit(db : Burl::Database, from : String, to : String)
  blocks = Burl::Blocks.new(db.db)
  line = blocks.of(bmm_id(db)).find! { |b| b.text == from }
  blocks.set_text(line.stable_id, to)
end

describe "a headings board rearranged on two copies (plan 1009, BOARD-MOVE-MERGE)" do
  it "HC4: keeps a card moved on each copy, and asks nothing" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_move(c, b, [CUT], RECORD) }
      bmm_move(home, Burl::Blocks.new(home.db), [RECORD], FORK)
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(0)
      bmm_body(home).should eq(<<-MD)
        ## Release v1.69 {board}

        ### Todo {swimlane}
        - [ ] tables: burl-md reads rows

        ### Doing {swimlane}
        - [ ] boards: draw the lanes
        - [ ] cut the v1.69 notes

        ### Done {swimlane}
        - [x] fork guidance read-only
        - [ ] record the goldens

        ## Notes

        After the board.
        MD
    end
  end

  it "HC1: keeps a lane dragged on the copy and a card moved at home" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_doing_first(c, b) }
      bmm_move(home, Burl::Blocks.new(home.db), [CUT], FORK)
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(0)
      bmm_body(home).should eq(<<-MD)
        ## Release v1.69 {board}

        ### Doing {swimlane}
        - [ ] boards: draw the lanes
        - [ ] record the goldens

        ### Todo {swimlane}
        - [ ] tables: burl-md reads rows

        ### Done {swimlane}
        - [x] fork guidance read-only
        - [ ] cut the v1.69 notes

        ## Notes

        After the board.
        MD
    end
  end

  it "HC5: asks once, and keeps home's lane, when both copies moved one card to different lanes" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_move(c, b, [CUT], RECORD) }
      bmm_move(home, Burl::Blocks.new(home.db), [CUT], FORK)
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(1)
      bmm_body(home).should eq(<<-MD)
        ## Release v1.69 {board}

        ### Todo {swimlane}
        - [ ] tables: burl-md reads rows

        ### Doing {swimlane}
        - [ ] boards: draw the lanes
        - [ ] record the goldens

        ### Done {swimlane}
        - [x] fork guidance read-only
        - [ ] cut the v1.69 notes

        ## Notes

        After the board.
        MD
    end
  end

  it "asks nothing when both copies moved one card to the same lane" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_move(c, b, [CUT], RECORD) }
      bmm_move(home, Burl::Blocks.new(home.db), [CUT], RECORD)
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
    end
  end

  it "HC2: keeps a lane dragged on the copy and a card edited at home" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_doing_first(c, b) }
      bmm_edit(home, TABLES, "- [ ] tables: burl-md reads and writes rows")
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      bmm_body(home).should contain("- [ ] tables: burl-md reads and writes rows")
      bmm_body(home).index("### Doing").not_nil!.should be < bmm_body(home).index("### Todo").not_nil!
    end
  end

  it "HC3: keeps a card added under Todo at home beside a lane dragged on the copy" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_doing_first(c, b) }
      blocks = Burl::Blocks.new(home.db)
      lines = blocks.of(bmm_id(home))
      at = lines.index! { |x| x.text == TABLES }
      blocks.insert(bmm_id(home), "- [ ] hotfix", after: lines[at].ordinal, before: lines[at + 1].ordinal)
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      bmm_body(home).should contain("#{TABLES}\n- [ ] hotfix\n")
    end
  end

  it "HC6: keeps a card moved on the copy and a card edited at home" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_move(c, b, [CUT], RECORD) }
      bmm_edit(home, TABLES, "- [ ] tables: burl-md reads and writes rows")
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      bmm_body(home).should contain("#{RECORD}\n#{CUT}\n")
      bmm_body(home).should contain("- [ ] tables: burl-md reads and writes rows")
    end
  end

  it "keeps a card added under Todo on the copy when home moved the card above it to Done" do
    bmm_fork do |home, cp|
      bmm_copy(cp) do |c, b|
        id = bmm_id(c)
        lines = b.of(id)
        at = lines.index! { |x| x.text == TABLES }
        b.insert(id, "- [ ] hotfix", after: lines[at].ordinal, before: lines[at + 1].ordinal)
      end
      bmm_move(home, Burl::Blocks.new(home.db), [TABLES], FORK)
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      body = bmm_body(home)
      body.index("- [ ] hotfix").not_nil!.should be < body.index("### Doing").not_nil!
    end
  end

  # The same add, with a lane dragged on the copy too, so both copies
  # rearranged and the board tier places the copy's new card. The line
  # above it on the copy is now in Done, so the card goes after the
  # nearest line above it that is still in its own lane.
  it "keeps a card added under Todo on the copy, which also dragged a lane, when home moved the card above it to Done" do
    bmm_fork do |home, cp|
      bmm_copy(cp) do |c, b|
        bmm_doing_first(c, b)
        id = bmm_id(c)
        lines = b.of(id)
        at = lines.index! { |x| x.text == TABLES }
        b.insert(id, "- [ ] hotfix", after: lines[at].ordinal, before: lines[at + 1].ordinal)
      end
      bmm_move(home, Burl::Blocks.new(home.db), [TABLES], FORK)
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      body = bmm_body(home)
      # The fixture fired: the copy's lane drag is kept.
      body.index("### Doing").not_nil!.should be < body.index("### Todo").not_nil!
      body.should contain("#{CUT}\n- [ ] hotfix\n")
      body.should contain("#{FORK}\n#{TABLES}\n")
    end
  end
end

# The HC5 conflict through the resolver. The row is on the card's line
# with its three sides equal, and Conflicts reads the lanes from the
# import's trees.
private def bmm_hc5(&)
  bmm_fork do |home, cp|
    bmm_copy(cp) { |c, b| bmm_move(c, b, [CUT], RECORD) }
    bmm_move(home, Burl::Blocks.new(home.db), [CUT], FORK)
    home.save
    home.import_from!(cp).conflict_count.should eq(1)
    yield home
  end
end

describe "a card moved to two lanes, in the resolver (plan 1009, BOARD-MOVE-MERGE)" do
  it "names the lane at the fork, at home and on the copy" do
    bmm_hc5 do |home|
      row = Burl::Conflicts.pending(home).first
      row.lane.should_not be_nil
      lane = row.lane.not_nil!
      lane.base.should eq("Todo")
      lane.mine.should eq("Done")
      lane.theirs.should eq("Doing")
      row.mine_text.should eq(CUT)
      row.theirs_text.should eq(CUT)
    end
  end

  it "keeps the card in home's lane when home's is kept" do
    bmm_hc5 do |home|
      before = bmm_body(home)
      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Mine)
      bmm_body(home).should eq(before)
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  it "puts the card at the end of the copy's lane, with its identity, when the copy's is chosen" do
    bmm_hc5 do |home|
      id = Burl::Blocks.new(home.db).of(bmm_id(home)).find! { |b| b.text == CUT }.stable_id
      Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id, Burl::Conflicts::Resolution::Theirs)
      bmm_body(home).should contain("#{RECORD}\n#{CUT}\n")
      bmm_body(home).should_not contain("#{FORK}\n#{CUT}")
      Burl::Blocks.new(home.db).of(bmm_id(home)).find! { |b| b.text == CUT }.stable_id.should eq(id)
      Burl::Conflicts.pending(home).should be_empty
    end
  end

  it "refuses the copy's lane, and changes nothing, when home has moved the card since the import" do
    bmm_hc5 do |home|
      bmm_move(home, Burl::Blocks.new(home.db), [CUT], DRAW)
      before = bmm_body(home)
      id = Burl::Conflicts.pending(home).first.id
      # `Refused`, not `Error`: the resolver puts a refusal on the dialog, under the row, and shows an `Error` as a toast.
      ex = expect_raises(Burl::Conflicts::Refused) do
        Burl::Conflicts.resolve!(home, id, Burl::Conflicts::Resolution::Theirs)
      end
      ex.reason.should eq("This card is now in Doing, not Done as the import left it: home has moved it since. " \
                          "Move it by hand, then keep home's to retire this conflict.")
      bmm_body(home).should eq(before)
      Burl::Conflicts.pending(home).size.should eq(1)
    end
  end

  it "does not offer typing a card's lane" do
    bmm_hc5 do |home|
      expect_raises(Burl::Conflicts::Error, /lane conflict/) do
        Burl::Conflicts.resolve!(home, Burl::Conflicts.pending(home).first.id,
          Burl::Conflicts::Resolution::Edited, "- [ ] cut")
      end
    end
  end

  it "reads an equal-sided row on a line that is no card as an ordinary conflict" do
    bmm_hc5 do |home|
      prose = Burl::Blocks.new(home.db).of(bmm_id(home)).find! { |b| b.text == "After the board." }
      home.db.exec "UPDATE merge_conflicts SET block_stable_id = ?", prose.stable_id
      Burl::Conflicts.pending(home).first.lane.should be_nil
    end
  end
end

# The lane whose heading reads *heading*, with *count* lines counting the
# heading, put just under the board's heading.
private def bmm_lane_first(db : Burl::Database, blocks : Burl::Blocks, heading : String, count : Int32)
  id = bmm_id(db)
  lines = blocks.of(id)
  from = lines.index! { |b| b.text == heading }
  prev = lines[1].ordinal
  stop = lines[2].ordinal
  lines[from, count].each do |m|
    blocks.reorder(m.stable_id, after: prev, before: stop)
    prev = blocks.of(id).find! { |b| b.stable_id == m.stable_id }.ordinal
  end
end

describe "what the board tier leaves to the note's line order (plan 1009, BOARD-MOVE-MERGE)" do
  it "keeps a card reordered within its lane on the copy and a card moved at home" do
    bmm_fork do |home, cp|
      bmm_copy(cp) { |c, b| bmm_move(c, b, [RECORD], "### Doing {swimlane}") }
      bmm_move(home, Burl::Blocks.new(home.db), [TABLES], FORK)
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(0)
      body = bmm_body(home)
      body.should contain("### Doing {swimlane}\n#{RECORD}\n#{DRAW}\n")
      body.should contain("#{FORK}\n#{TABLES}\n")
    end
  end

  it "keeps home's lane order, and reports the note, when both copies dragged lanes differently" do
    bmm_fork do |home, cp|
      bmm_copy(cp) do |c, b|
        bmm_doing_first(c, b)
        bmm_move(c, b, [CUT], RECORD)
      end
      bmm_lane_first(home, Burl::Blocks.new(home.db), "### Done {swimlane}", 2)
      home.save
      result = home.import_from!(cp)
      result.conflict_count.should eq(0)
      result.reorders_declined.should eq(1)
      body = bmm_body(home)
      body.index("### Done").not_nil!.should be < body.index("### Todo").not_nil!
      body.index("### Todo").not_nil!.should be < body.index("### Doing").not_nil!
      body.should contain("#{RECORD}\n#{CUT}\n")
    end
  end

  it "stands aside, keeping today's rule, when the copy also moved a line outside the board" do
    bmm_fork do |home, cp|
      bmm_copy(cp) do |c, b|
        bmm_move(c, b, [CUT], RECORD)
        bmm_move(c, b, ["After the board."], "### Done {swimlane}")
      end
      bmm_move(home, Burl::Blocks.new(home.db), [RECORD], FORK)
      home.save
      result = home.import_from!(cp)
      result.reorders_declined.should eq(1)
      bmm_body(home).should contain("### Todo {swimlane}\n#{CUT}\n")
    end
  end

  # The copy adds a lane and drags one card, and home changes any other
  # line. The merge raised here (`NotFoundError`, since v1.80.0), so such a
  # note could never be synced again.
  it "takes a lane the copy added and a card it dragged when home changed another line" do
    {TABLES => "- [ ] tables: done by hand", "After the board." => "After the board, at home."}.each do |from, to|
      bmm_fork do |home, cp|
        bmm_copy(cp) do |c, b|
          bmm_insert(c, b, FORK, "### New {swimlane}", "- [ ] first of the new lane")
          bmm_move(c, b, [CUT], RECORD)
        end
        bmm_edit(home, from, to)
        home.save
        result = home.import_from!(cp)
        result.conflict_count.should eq(0)
        result.reorders_declined.should eq(0)
        body = bmm_body(home)
        body.should contain(to)
        body.should contain("#{RECORD}\n#{CUT}\n")
        body.should contain("#{FORK}\n### New {swimlane}\n- [ ] first of the new lane\n\n## Notes")
      end
    end
  end

  it "puts a lane the copy added under the card home dragged into the lane above it" do
    bmm_fork do |home, cp|
      bmm_copy(cp) do |c, b|
        bmm_insert(c, b, RECORD, "### Review {swimlane}", "- [ ] first of the new lane")
        bmm_move(c, b, [CUT], FORK)
      end
      bmm_move(home, Burl::Blocks.new(home.db), [TABLES], RECORD)
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      body = bmm_body(home)
      body.should contain("#{RECORD}\n#{TABLES}\n### Review {swimlane}\n- [ ] first of the new lane\n")
      body.should contain("#{FORK}\n#{CUT}\n")
    end
  end

  it "keeps a lane the copy put above every other lane there" do
    bmm_fork do |home, cp|
      bmm_copy(cp) do |c, b|
        bmm_insert(c, b, nil, "### Ideas {swimlane}", "- [ ] first of the new lane")
        bmm_move(c, b, [CUT], RECORD)
      end
      bmm_edit(home, TABLES, "- [ ] tables: done by hand")
      home.save
      home.import_from!(cp).conflict_count.should eq(0)
      body = bmm_body(home)
      body.should contain("### Ideas {swimlane}\n- [ ] first of the new lane\n### Todo {swimlane}\n")
      body.should contain("#{RECORD}\n#{CUT}\n")
    end
  end
end
