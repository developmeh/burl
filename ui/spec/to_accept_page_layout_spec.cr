require "./spec_helper"
require "../src/burl_ui/*"

# REVIEW 3101: where the To accept page puts its words in a pane of a given
# size. A spec has no font, so the widths here come from a measure of its
# own: nine twentieths of the size in pixels for each character, half in bold.
# The panes are those of a window 1280, 1000 and 800 wide with the tree at
# its usual width. Names are prefixed `tpl`, since every ui spec shares
# one binary.

private alias TplLayout = Burl::UI::ToAcceptPageLayout
private alias TplFace = Burl::UI::ToAcceptPageFace
private alias TplKind = Burl::UI::ToAcceptPageFace::Kind

private TPL_MEASURE = ->(text : String, px : Int32, bold : Bool) { (text.size * px * (bold ? 10 : 9)) // 20 }

# x, right, top and bottom of the main pane.
private TPL_WIDE   = {416, 1024, 4, 780}
private TPL_MIDDLE = {416, 744, 4, 680}
private TPL_SMALL  = {416, 544, 4, 430}
private TPL_PANES  = [TPL_WIDE, TPL_MIDDLE, TPL_SMALL]

private TPL_BANNER = "burl does not know who wrote 2 of these 3 texts."
private TPL_MARK   = Burl::ToAccept::PageRead::HIDDEN
private TPL_LONG   = "A note whose name is long enough that no pane here has room for it beside the rest"
private TPL_META   = "schedule \u{00B7} 3 lines and 1 verb note \u{00B7} not signed"

private def tpl_items : Array(TplLayout::Item)
  verb = TplLayout::Verb.new("A VERB NOTE IT USES:  Archive both \u{00B7} 6 lines \u{00B7} not signed", ["Verb: Archive both {a: note} and {b: note}", "  Rename a to \"Done\""])
  [
    TplLayout::Item.new("Work", "2 lines \u{00B7} not signed", true),
    TplLayout::Item.new(TPL_LONG, TPL_META, false),
    TplLayout::Item.new("Tidy", TPL_META, false, true,
      ["Recipe: Tidy", "  Archive [[Inbox]] and then say so   #{TPL_MARK}"], true, [verb]),
  ]
end

private def tpl_input(pane : {Int32, Int32, Int32, Int32}, banner : String? = TPL_BANNER,
                      items : Array(TplLayout::Item) = tpl_items,
                      put_off : {String, String}? = nil, also : String? = nil) : TplLayout::Input
  x, right, top, bottom = pane
  TplLayout::Input.new(x, right, top, bottom, TplFace::INTRO.to_a, TplLayout::Tone::Plain, banner, items,
    put_off, also, TplFace.accepts(items.size, [] of String), TplFace.button(items.size))
end

private def tpl_build(input : TplLayout::Input) : TplLayout::Layout
  TplLayout.build(input, TPL_MEASURE)
end

# The texts of the lines of `kind`, joined as a reader joins them.
private def tpl_said(lines : Array(TplFace::Line), *kinds : TplKind) : String
  lines.select { |line| kinds.includes?(line.kind) }.map(&.text.strip).join(" ")
end

private def tpl_px(line : TplFace::Line) : {Int32, Bool}
  case line.kind
  when .title?                then {TplLayout::TITLE_PX, true}
  when .band?                 then {TplLayout::WORD_PX, true}
  when .verb_head?, .heading? then {TplLayout::VERB_PX, false}
  when .text?, .reads?, .row_meta?
    {TplLayout::TEXT_PX, false}
  else
    {TplLayout::WORD_PX, false}
  end
end

# How much of the pane's width a line of `kind` may take.
private def tpl_room(input : TplLayout::Input, line : TplFace::Line) : Int32
  room = input.right - input.x
  case line.kind
  when .band?, .band_more?           then room - 8
  when .row?, .row_more?, .row_meta? then room - TplLayout::ROW_X
  when .text?, .reads?               then TplLayout.text_room(input, line.indent)
  when .verb_head?                   then room - TplLayout::TEXT_X - 8
  else                                    room
  end
end

describe "REVIEW 3101: the To accept page laid out for a pane" do
  it "puts everything where the frames draw it when nothing has to wrap" do
    input = tpl_input(TPL_WIDE, items: [TplLayout::Item.new("Work", "2 lines \u{00B7} not signed", true)])
    page = tpl_build(input)
    page.head_fixed.should be_true
    page.head.select(&.kind.title?).map(&.text).should eq([TplFace::TITLE])
    page.head.select(&.kind.intro?).map(&.text).should eq(TplFace::INTRO.to_a)
    page.head.count(&.kind.band?).should eq(1)
    page.head.select(&.kind.band_more?).map(&.text).should eq([TplFace::BANNER_READ])
    page.list_top.should eq(4 + 142)
    page.list.map(&.kind).should eq([TplKind::Heading, TplKind::Row])
    page.list[1].meta.should eq("2 lines \u{00B7} not signed")
    page.lines.should eq(page.list)
    page.foot.top.should eq(780 - 84)
    page.list_bottom.should eq(780 - 84 - 6)
    page.foot.button.should eq({1024 - 160, 780 - 42, 160, 26})
    page.foot.words.should eq([TplLayout::Placed.new("Accepts this text as it reads here now.", 416, 780 - 22)])
    tpl_build(tpl_input(TPL_WIDE, banner: nil)).list_top.should eq(4 + 88)
  end

  it "keeps every sentence whole at 1280, 1000 and 800, each piece inside the pane" do
    TPL_PANES.each do |pane|
      input = tpl_input(pane, put_off: {TplFace.put_off(2), TplFace.show(2)}, also: TplFace.also(1, 3))
      page = tpl_build(input)
      all = page.head + page.list
      tpl_said(all, TplKind::Title).should eq(TplFace::TITLE)
      tpl_said(all, TplKind::Intro).should eq(TplFace::INTRO.join(" "))
      tpl_said(all, TplKind::Band).should eq(TPL_BANNER)
      tpl_said(all, TplKind::BandMore).should eq(TplFace::BANNER_READ)
      input.items.each_with_index do |item, i|
        own = all.select { |line| line.entry == i }
        tpl_said(own, TplKind::Row, TplKind::RowMore).should eq(item.title)
        beside = own.find(&.kind.row?).try(&.meta) || ""
        (beside.empty? ? tpl_said(own, TplKind::RowMeta) : beside).should eq(item.meta)
      end
      tpl_said(all, TplKind::Text).should contain(TPL_MARK)
      tpl_said(all, TplKind::Reads).should eq(TplFace::READS)
      tpl_said(all, TplKind::Heading).should eq("#{Burl::UI::ToAcceptFace::GUIDANCE} #{Burl::UI::ToAcceptFace::RECIPES}")
      tpl_said(all, TplKind::VerbHead).squeeze(' ').should eq(input.items[2].verbs[0].head.squeeze(' '))
      all.each do |line|
        px, bold = tpl_px(line)
        TPL_MEASURE.call(line.text, px, bold).should be <= tpl_room(input, line)
      end
      said = page.foot.words.map(&.text).join(" ")
      said.should contain(TplFace.put_off(2))
      said.should contain(TplFace.also(1, 3).not_nil!)
      said.should contain(TplFace.accepts(3, [] of String))
      page.foot.words.each { |piece| (piece.x + TPL_MEASURE.call(piece.text, TplLayout::META_PX, false)).should be <= input.right }
    end
  end

  it "breaks a name with no space in it where it stops fitting, and loses no character" do
    name = "x" * 90
    page = tpl_build(tpl_input(TPL_SMALL, items: [TplLayout::Item.new(name, "2 lines", true)]))
    rows = page.list.select { |line| line.kind.row? || line.kind.row_more? }
    rows.size.should be > 1
    rows.map(&.text).join.should eq(name)
  end

  # A word far wider than the pane is walked once: what is measured to
  # break it stays a small multiple of its length, however long it is.
  it "breaks a very long word into the same pieces at a cost that grows with its length" do
    measured = 0_i64
    counting = ->(text : String, px : Int32, bold : Bool) do
      measured += text.size
      TPL_MEASURE.call(text, px, bold)
    end
    room = 600
    fit = (room * 20) // (13 * 9)
    [1, fit, fit + 1, 5 * fit + 3, 20_000, 200_000].each do |size|
      word = String.build { |io| size.times { |i| io << ('a' + i % 26) } }
      measured = 0_i64
      pieces = TplLayout.wrap("  " + word, room, 13, counting)
      pieces.map(&.[2..]).join.should eq(word)
      pieces.all?(&.starts_with?("  ")).should be_true
      # Every piece but the last is as long as the room lets it be.
      per = ((room - TPL_MEASURE.call("  ", 13, false)) * 20) // (13 * 9)
      pieces[0...-1].map(&.size).uniq!.should eq(size > per ? [per + 2] : [] of Int32)
      measured.should be < 40_i64 * (size + 2)
    end
  end

  it "does not keep an indent that leaves less than half the room, so a line is never a character wide" do
    deep = " " * 90 + "Rename a to b"
    TplLayout.wrap(deep, 600, 13, TPL_MEASURE).should eq(["Rename a to b"])
    half = " " * 40 + "Rename a to b"
    TplLayout.wrap(half, 600, 13, TPL_MEASURE).should eq([half])
  end

  it "keeps the button in the pane at every size, under the list and clear of the Show link" do
    TPL_PANES.each do |pane|
      input = tpl_input(pane, put_off: {TplFace.put_off(2), TplFace.show(2)}, also: TplFace.also(1, 3))
      page = tpl_build(input)
      x, y, w, h = page.foot.button.not_nil!
      x.should be >= input.x
      (x + w).should eq(input.right)
      (y + h).should be <= input.bottom
      y.should be > page.list_bottom
      page.list_bottom.should be > page.list_top
      TPL_MEASURE.call(TplFace.button(3), TplLayout::WORD_PX, true).should be <= w
      sx, sy, sw, sh = page.foot.show_rect.not_nil!
      sx.should be >= input.x
      (sx + sw).should eq(input.right)
      (sy + sh).should be <= y
      sy.should be >= page.foot.top
      page.foot.words.each { |piece| piece.baseline.should be > page.foot.top }
    end
  end

  it "lets the head scroll with the list in a pane too small for both, and keeps it above the list otherwise" do
    middle = tpl_build(tpl_input(TPL_MIDDLE))
    middle.head_fixed.should be_true
    middle.head.count(&.kind.band_more?).should be > 1 # the fixture: the band wrapped
    middle.list_top.should eq(4 + TplFace.height(middle.head))
    middle.lines.should eq(middle.list)
    (middle.list_bottom - middle.list_top).should be >= TplLayout::LIST_MIN
    small = tpl_build(tpl_input(TPL_SMALL))
    small.head_fixed.should be_false
    small.list_top.should eq(4)
    small.lines.should eq(small.head + small.list)
    (small.list_bottom - small.list_top).should be >= TplLayout::LIST_MIN
  end

  it "counts the yellow band as shown by the pieces of it in the pane, all of them under a head that stays" do
    small = tpl_build(tpl_input(TPL_SMALL))
    band = TplLayout.band(small)
    band.size.should be > 2 # the fixture: it wrapped
    band.join(" ").should eq("#{TPL_BANNER} #{TplFace::BANNER_READ}")
    TplLayout.band_shown(small, 0).size.should be < band.size
    seen = Set(String).new
    small.lines.size.times { |scroll| seen.concat(TplLayout.band_shown(small, scroll)) }
    band.all? { |piece| seen.includes?(piece) }.should be_true
    TplLayout.band_shown(small, small.lines.size).should be_empty
    middle = tpl_build(tpl_input(TPL_MIDDLE))
    TplLayout.band_shown(middle, 0).should eq(TplLayout.band(middle))
    TplLayout.band_shown(middle, 5).should eq(TplLayout.band(middle))
    TplLayout.band(tpl_build(tpl_input(TPL_WIDE, banner: nil))).should be_empty
  end

  it "puts what a row's right side says under its name only when the two do not fit one line" do
    page = tpl_build(tpl_input(TPL_WIDE))
    work = page.list.select { |line| line.entry == 0 }
    work.map(&.kind).should eq([TplKind::Row])
    work[0].meta.should eq("2 lines \u{00B7} not signed")
    long = page.list.select { |line| line.entry == 1 }
    long.map(&.kind).uniq!.should eq([TplKind::Row, TplKind::RowMeta])
    long[0].meta.should eq("")
    long.all?(&.of_row?).should be_true
  end

  it "says what the button accepts beside it, or over it when there is no room beside" do
    wide = tpl_build(tpl_input(TPL_WIDE)).foot
    _, y, _, _ = wide.button.not_nil!
    wide.words.map(&.baseline).should eq([y + 20])
    small = tpl_build(tpl_input(TPL_SMALL)).foot
    _, low, _, _ = small.button.not_nil!
    small.words.size.should be > 1
    small.words.each { |piece| piece.baseline.should be < low }
  end

  it "draws no button and keeps the foot's height when nothing can be accepted" do
    x, right, top, bottom = TPL_WIDE
    input = TplLayout::Input.new(x, right, top, bottom, [Burl::UI::ToAcceptFace::EMPTY], TplLayout::Tone::Plain, nil, [] of TplLayout::Item)
    page = tpl_build(input)
    page.foot.button.should be_nil
    page.foot.top.should eq(780 - 84)
    page.list.should be_empty
  end
end
