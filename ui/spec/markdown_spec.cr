require "./spec_helper"
require "../src/burl_ui/markdown"

# One fixture exercised from several angles, rather than a fresh string per
# example: what a real note body looks like -- a heading, a paragraph with
# both kinds of emphasis, a bulleted list, and a fenced code block -- is
# exactly the mix a renderer has to get right in one pass.
private FIXTURE = <<-MD
  # Shopping

  A **bold** claim and an *italic* one.

  - milk
  - eggs

  ```crystal
  puts "hello"
  ```
  MD

# Yields the fixture's top-level blocks.
#
# This used to carry a warning: `Cmark::Node`s were thin wrappers over
# pointers the document owned and freed when it was collected, so letting
# the document go out of scope while holding its children handed back
# dangling pointers. Ticket #37 is that hazard, and it is gone -- a
# `Markdown::Node` is an ordinary Crystal object with no pointer in it, and
# a block outliving its document is now as safe as any other value. The
# helper stays because it is convenient, not because it is load-bearing.
private def with_blocks(&)
  document = Burl::UI::Markdown.parse(FIXTURE)
  yield Burl::UI::Markdown.blocks(document)
end

describe Burl::UI::Markdown do
  it "parses a document into its top-level blocks, in source order" do
    document = Burl::UI::Markdown.parse(FIXTURE)
    Burl::UI::Markdown.document?(document).should be_true

    kinds = Burl::UI::Markdown.blocks(document).map do |node|
      case
      when Burl::UI::Markdown.heading?(node)    then :heading
      when Burl::UI::Markdown.paragraph?(node)  then :paragraph
      when Burl::UI::Markdown.list?(node)       then :list
      when Burl::UI::Markdown.code_block?(node) then :code_block
      else                                           :other
      end
    end
    kinds.should eq([:heading, :paragraph, :list, :code_block])
  end

  it "identifies a heading and its level" do
    with_blocks do |blocks|
      heading = blocks[0]
      Burl::UI::Markdown.heading?(heading).should be_true
      Burl::UI::Markdown.heading_level(heading).should eq(1)
      Burl::UI::Markdown.text(heading).should eq("Shopping")
    end
  end

  it "returns nil rather than cmark's 0 for a non-heading's level" do
    with_blocks { |blocks| Burl::UI::Markdown.heading_level(blocks[1]).should be_nil }
  end

  it "distinguishes bold (strong) from italic (emphasis) inline" do
    with_blocks do |blocks|
      inlines = Burl::UI::Markdown.blocks(blocks[1])

      strong = inlines.select { |n| Burl::UI::Markdown.strong?(n) }
      emphasis = inlines.select { |n| Burl::UI::Markdown.emphasis?(n) }
      strong.size.should eq(1)
      emphasis.size.should eq(1)
      Burl::UI::Markdown.text(strong.first).should eq("bold")
      Burl::UI::Markdown.text(emphasis.first).should eq("italic")

      # ...and neither predicate claims the other's node.
      Burl::UI::Markdown.emphasis?(strong.first).should be_false
      Burl::UI::Markdown.strong?(emphasis.first).should be_false
    end
  end

  it "flattens a whole paragraph to its plain text, markup stripped" do
    with_blocks do |blocks|
      Burl::UI::Markdown.text(blocks[1]).should eq("A bold claim and an italic one.")
    end
  end

  it "identifies a bulleted list and its items" do
    with_blocks do |blocks|
      list = blocks[2]
      Burl::UI::Markdown.list?(list).should be_true
      Burl::UI::Markdown.bullet_list?(list).should be_true
      Burl::UI::Markdown.ordered_list?(list).should be_false

      items = Burl::UI::Markdown.blocks(list)
      items.size.should eq(2)
      items.all? { |item| Burl::UI::Markdown.list_item?(item) }.should be_true
      items.map { |item| Burl::UI::Markdown.text(item) }.should eq(["milk", "eggs"])
    end
  end

  it "tells an ordered list apart from a bulleted one" do
    document = Burl::UI::Markdown.parse("1. one\n2. two\n")
    list = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.ordered_list?(list).should be_true
    Burl::UI::Markdown.bullet_list?(list).should be_false
  end

  it "identifies a fenced code block, its language, and its literal text" do
    with_blocks do |blocks|
      code = blocks[3]
      Burl::UI::Markdown.code_block?(code).should be_true
      Burl::UI::Markdown.code_language(code).should eq("crystal")
      # The body is kept verbatim, quotes and trailing newline included --
      # a code block is the one place markup must *not* be interpreted.
      Burl::UI::Markdown.text(code).should eq(%(puts "hello"\n))
    end
  end

  it "reports no language for a bare fence, and nil for a non-code-block" do
    document = Burl::UI::Markdown.parse("```\nplain\n```\n")
    bare = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.code_block?(bare).should be_true
    Burl::UI::Markdown.code_language(bare).should be_nil

    with_blocks { |blocks| Burl::UI::Markdown.code_language(blocks[0]).should be_nil }
  end

  it "keeps inline code as text but marks it as code, not a code block" do
    document = Burl::UI::Markdown.parse("Run `crystal spec` now.")
    paragraph = Burl::UI::Markdown.blocks(document).first
    inline = Burl::UI::Markdown.blocks(paragraph).find! { |n| Burl::UI::Markdown.inline_code?(n) }
    Burl::UI::Markdown.code_block?(inline).should be_false
    Burl::UI::Markdown.text(paragraph).should eq("Run crystal spec now.")
  end

  it "joins a soft-wrapped paragraph's lines with a space" do
    document = Burl::UI::Markdown.parse("one\ntwo\n")
    paragraph = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.text(paragraph).should eq("one two")
  end

  it "parses GFM extensions, not just CommonMark" do
    # A table is GFM-only: with extensions off this would come back as a
    # single paragraph, which is what makes it a real assertion that
    # `EXTENSIONS` actually reaches the parser.
    document = Burl::UI::Markdown.parse("| a | b |\n| - | - |\n| 1 | 2 |\n")
    table = Burl::UI::Markdown.blocks(document).first
    table.type.table?.should be_true
  end

  it "carries a table's column count and alignment markers off the AST" do
    # The delimiter row is *consumed* by the parser -- it is not a node,
    # not a literal, and nothing in the tree spells `:---:`. cmark keeps
    # what it meant on the table node's opaque payload, reachable only
    # through `cmark_gfm_extensions_get_table_alignments`, so a renderer
    # that wants to honour it has no source of truth but this (#84).
    document = Burl::UI::Markdown.parse(
      "| l | c | r | n |\n| :-- | :-: | --: | --- |\n| 1 | 2 | 3 | 4 |\n")
    table = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.table_columns(table).should eq 4
    Burl::UI::Markdown.table_alignments(table).should eq [
      Burl::UI::Markdown::Alignment::Left,
      Burl::UI::Markdown::Alignment::Center,
      Burl::UI::Markdown::Alignment::Right,
      # An undecorated `---` is `None`, not `Left`. GFM *renders* it
      # left, but the renderer is entitled to know the author did not
      # say so -- an in-band "left means unspecified" is exactly what
      # `.heading_level` refuses to hand a caller.
      Burl::UI::Markdown::Alignment::None,
    ]
  end

  it "tells a table's header row from its body rows" do
    # `.node_type` folds cmark's `table_header` into `TableRow` because
    # `Cmark::NodeType` has no separate member for it, so after that
    # remap the type alone can no longer answer this -- which is the
    # whole reason the flag is copied out (#84).
    document = Burl::UI::Markdown.parse("| a | b |\n| - | - |\n| 1 | 2 |\n")
    table = Burl::UI::Markdown.blocks(document).first
    rows = table.children.select { |row| Burl::UI::Markdown.table_row?(row) }
    rows.size.should eq 2
    Burl::UI::Markdown.table_header_row?(rows[0]).should be_true
    Burl::UI::Markdown.table_header_row?(rows[1]).should be_false

    # A cell holds its inlines directly -- no paragraph in between --
    # which is what lets a renderer hand one straight to its inline
    # walker.
    cells = rows[1].children.select { |cell| Burl::UI::Markdown.table_cell?(cell) }
    cells.size.should eq 2
    Burl::UI::Markdown.text(cells[1]).should eq "2"
  end

  it "reports no columns or alignments for anything that is not a table" do
    document = Burl::UI::Markdown.parse("Just a paragraph.\n")
    paragraph = Burl::UI::Markdown.blocks(document).first
    Burl::UI::Markdown.table_columns(paragraph).should eq 0
    Burl::UI::Markdown.table_alignments(paragraph).should be_empty
    Burl::UI::Markdown.table_header_row?(paragraph).should be_false
    # #213's one source position, absent for everything that is not a
    # table row -- nil rather than the 0 the field holds, on
    # `.heading_level`'s rule that 0 is not an answer.
    Burl::UI::Markdown.table_row_line(paragraph).should be_nil
  end

  it "puts a table row's source line on the node (#213)" do
    # The write-back's only anchor, and it cannot be counted by hand
    # from the table's own line: the delimiter row is consumed by the
    # parser and never appears in this tree, so the first body row is
    # two lines below the header rather than one.
    source = "# Heading\n\nprose\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |\n"
    table = Burl::UI::Markdown.tables(Burl::UI::Markdown.parse(source)).first
    rows = table.children.select { |row| Burl::UI::Markdown.table_row?(row) }
    rows.map { |row| Burl::UI::Markdown.table_row_line(row) }.should eq [5, 7, 8]
    # ...and the lines it names really are those rows (1-based).
    lines = source.split('\n')
    lines[4].should eq "| A | B |"
    lines[6].should eq "| 1 | 2 |"
  end

  it "finds tables in document order, however deeply nested" do
    # `App#append_block` recurses, so a table inside a list item or a
    # block quote is a table on screen -- and #213 identifies a cell by
    # which table it is in, so this walk and that one have to agree.
    source = <<-MD
    | first | table |
    | --- | --- |
    | a | b |

    - a list item

      | second | table |
      | --- | --- |
      | c | d |

    > | third | table |
    > | --- | --- |
    > | e | f |
    MD
    tables = Burl::UI::Markdown.tables(Burl::UI::Markdown.parse(source))
    tables.size.should eq 3
    tables.map { |t| Burl::UI::Markdown.text(t.children.first) }
      .should eq ["firsttable", "secondtable", "thirdtable"]
  end

  it "counts a table's grid columns as the wider of the two claims" do
    # The number `App#append_table` lays its grid out with and the
    # number #213 numbers cells against, which have to be one function
    # or a click focuses a cell that is not the one under the pointer.
    # cmark truncates an over-long body row, so in practice this is the
    # delimiter row's declaration -- asserted so a change in either
    # direction is visible rather than silent.
    document = Burl::UI::Markdown.parse("| A | B | C |\n| --- | --- | --- |\n| 1 |\n| 1 | 2 | 3 | 4 |\n")
    Burl::UI::Markdown.table_grid_columns(Burl::UI::Markdown.tables(document).first).should eq 3
    paragraph = Burl::UI::Markdown.blocks(Burl::UI::Markdown.parse("prose\n")).first
    Burl::UI::Markdown.table_grid_columns(paragraph).should eq 0
  end

  it "returns an empty block list for empty source" do
    document = Burl::UI::Markdown.parse("")
    Burl::UI::Markdown.blocks(document).should be_empty
  end

  # --- ticket #37: nothing here points into cmark's heap ---------------
  #
  # Both of these would have been meaningless against the old
  # `Cmark::Node`, which is the point: they assert the property that makes
  # the crash impossible, not the absence of the crash. A spec cannot
  # assert "did not segfault" -- a segfault is not a failed expectation,
  # it is a dead process -- so these assert the two things that are true
  # only because no C pointer survives `.parse`.

  it "hands back blocks that stay readable after the document is gone" do
    # The document goes out of scope inside this method, so by the time
    # the collector has run, the old code's blocks were wrappers over a
    # tree their document's finalizer had freed. These are Crystal
    # objects holding Crystal strings, so the collector has nothing to
    # take away.
    blocks = with_blocks { |bs| bs }
    5.times { GC.collect }

    blocks[0].type.heading?.should be_true
    Burl::UI::Markdown.text(blocks[0]).should eq("Shopping")
    Burl::UI::Markdown.text(blocks[1]).should eq("A bold claim and an italic one.")
    Burl::UI::Markdown.code_language(blocks[3]).should eq("crystal")
  end

  it "survives repeated parses of a large body with collections in between" do
    # The shape that crashed: a document parsed, walked, and dropped, over
    # and over, with the collector running while the previous walk's nodes
    # are still queued for finalization. `ui/bench/body_frame_bench.cr`
    # did exactly this and could not finish a single run until #37 was
    # fixed -- 24 of 24 runs died with "Invalid memory access (signal 11)"
    # inside `GC_invoke_finalizers`, or hung spinning at 100% of a core.
    source = String.build do |io|
      200.times do |i|
        io << "## Section " << i << "\n\nprose with **strong**, *emphasis* and `code`.\n\n"
        io << "- one\n- two\n\n```crystal\nputs " << i << "\n```\n\n"
      end
    end

    headings = 0
    50.times do |i|
      document = Burl::UI::Markdown.parse(source)
      Burl::UI::Markdown.blocks(document).each do |block|
        headings += 1 if Burl::UI::Markdown.heading?(block)
        Burl::UI::Markdown.text(block)
      end
      GC.collect if i % 5 == 0
    end
    headings.should eq(200 * 50)
  end
end

# Every tasklist item of `source`, in document order.
private def task_items(source : String) : Array(Burl::UI::Markdown::Node)
  found = [] of Burl::UI::Markdown::Node
  collect_task_items(Burl::UI::Markdown.parse(source), found)
  found
end

private def collect_task_items(node : Burl::UI::Markdown::Node,
                               found : Array(Burl::UI::Markdown::Node)) : Nil
  found << node if node.tasklist_item?
  node.children.each { |child| collect_task_items(child, found) }
end

# #309's two additions to the snapshot: an anchor back into the body, and
# a projection that edits the tree instead of the source.
#
# Kept beside the parser rather than left to a render scenario because
# both are pure functions of a document, and because what is worth
# pinning hardest here is a *refusal* -- a frame can only photograph what
# happened, and half of this claim is about what does not.
describe "Burl::UI::Markdown task items" do
  it "records the source line of a tasklist item and of nothing else" do
    # 1-based, the line the checkbox sits on, nested items included --
    # the same accessor and the same reading `Burl::MarkdownTasks` calls
    # a task's address, so the renderer and the scanner cannot disagree
    # about which line a box is on.
    items = task_items("intro\n\n- [ ] first\n- [x] second\n  - [ ] nested\n")
    items.map(&.tasklist_item_line).should eq [3, 4, 5]

    # An ordinary bullet is not one, and keeps the zero value.
    plain = Burl::UI::Markdown.parse("- milk\n- eggs\n")
    Burl::UI::Markdown.blocks(plain)[0].children.each do |item|
      item.tasklist_item?.should be_false
      item.tasklist_item_line.should eq 0
    end
  end

  it "drops a run from the item's first text and leaves the rest alone" do
    items = task_items("- [x] x 2026-09-03 2026-09-02 Call **Mom** today\n")
    kids = Burl::UI::Markdown.without_run(items[0], 0, "x 2026-09-03 2026-09-02 ").not_nil!
    Burl::UI::Markdown.text(kids[0]).should eq "Call Mom today"
  end

  it "drops a run that does not start at the beginning" do
    items = task_items("- [ ] (A) 2026-09-02 Call Mom\n")
    kids = Burl::UI::Markdown.without_run(items[0], 4, "2026-09-02 ").not_nil!
    Burl::UI::Markdown.text(kids[0]).should eq "(A) Call Mom"
  end

  it "refuses when the item's text does not carry the run" do
    # The refusal that makes this safe to drive from the *body line*:
    # the offset was measured against the raw line, and cmark's text is
    # a different string wherever markdown had something to say about
    # those characters. Nil means "draw the item as written", which is
    # always a correct frame -- the alternative is cutting characters
    # out of the middle of somebody's sentence.
    items = task_items("- [ ] Call Mom on 2026-09-02\n")
    Burl::UI::Markdown.without_run(items[0], 0, "2026-09-02 ").should be_nil
    Burl::UI::Markdown.without_run(items[0], 40, "Call ").should be_nil
  end

  it "refuses rather than reaching into a nested item's text" do
    # A nested list is skipped rather than descended into: its items are
    # their own tasks, on their own lines, and the offset here counts
    # characters of the *parent's* line. Finding the run down there
    # would be this projection hiding one item's date off another item's
    # authority.
    items = task_items("- [ ] parent\n  - [ ] 2026-09-02 nested\n")
    items[0].tasklist_item_line.should eq 1
    Burl::UI::Markdown.without_run(items[0], 0, "2026-09-02 ").should be_nil
  end

  it "leaves the parsed document untouched" do
    # The snapshot is immutable by construction and this is a copy: two
    # walks of one parse must not be able to see each other's work,
    # which is the property that lets the structural memo hand the same
    # array to the draw and to the hit test.
    items = task_items("- [ ] 2026-09-02 Call Mom\n")
    Burl::UI::Markdown.without_run(items[0], 0, "2026-09-02 ").not_nil!
    Burl::UI::Markdown.text(items[0]).should eq "2026-09-02 Call Mom"
  end
end

# #476's source ranges. What is pinned is the property the reading view
# leans on -- slicing the source by a text or code node's range gives the
# characters that node was parsed from -- rather than cmark's columns,
# which are an implementation detail this file converts away.
private def inline_leaves(node : Burl::UI::Markdown::Node, into = [] of Burl::UI::Markdown::Node)
  into << node if node.type.text? || node.type.code?
  node.children.each { |child| inline_leaves(child, into) }
  into
end

private def source_of(source : String) : Array({String, String})
  inline_leaves(Burl::UI::Markdown.parse(source)).map do |leaf|
    {leaf.literal, source[leaf.source_start...leaf.source_end]}
  end
end

describe "Burl::UI::Markdown source ranges" do
  it "slices each text and code node's own characters out of the source" do
    source_of("Some *emph* and **bold** text,\nsoft &amp; broken `code` [link](http://x) end\n")
      .should eq [
        {"Some ", "Some "}, {"emph", "emph"}, {" and ", " and "}, {"bold", "bold"},
        {" text,", " text,"},
        # One node across an entity: exact at the ends and NOT one
        # column per character inside, which is why the renderer aligns
        # rather than indexes.
        {"soft & broken ", "soft &amp; broken "},
        # A code span's range excludes its backticks.
        {"code", "code"}, {" ", " "}, {"link", "link"}, {" end", " end"},
      ]
  end

  it "counts characters, not bytes, after a multi-byte character" do
    source_of("é *ü* x\n").should eq [{"é ", "é "}, {"ü", "ü"}, {" x", " x"}]
  end

  it "counts characters after em dashes, CJK and emoji, and a character cmark ends inside" do
    source_of("— *漢字* 😀 `ü—` x\n").should eq [
      {"— ", "— "}, {"漢字", "漢字"}, {" 😀 ", " 😀 "}, {"ü—", "ü—"}, {" x", " x"},
    ]
  end

  # #574's complexity guard. The byte-to-character step used to be
  # `String#byte_index_to_char_index`, a walk from byte 0 per node offset,
  # so a long non-ASCII note paid (nodes x body) -- seconds on this body.
  # A table built once makes it linear. The bound is generous for a
  # loaded box and far under what the walk costs here.
  it "parses a 100 KB non-ASCII body with thousands of nodes in linear time" do
    line = "é *ü* — `漢` 😀 x\n"
    source = line * (100_000 // line.bytesize + 1)
    leaves = [] of Burl::UI::Markdown::Node
    leaves = inline_leaves(Burl::UI::Markdown.parse(source))
    leaves.size.should be > 20_000
    # Still right at the far end, where a wrong byte-to-character step
    # would have drifted furthest.
    last = leaves.last
    source[last.source_start...last.source_end].should eq last.literal
    # Its time budget moved to the perf harness (plan 281 LOADBOUNDS, plan
    # 1509): a wall-clock bound in a spec flakes under box load, and no
    # operation count is exposed to assert instead.
  end

  it "leaves every other node at -1" do
    doc = Burl::UI::Markdown.parse("# Head\n\ntext\n")
    doc.source_start.should eq -1
    Burl::UI::Markdown.blocks(doc).each { |block| block.source_start.should eq -1 }
  end
end
