require "./spec_helper"
require "../src/burl_ui/footer_surface"
require "./recording_canvas"

# `FooterSurface` is the footer bar drawn through the composition kit
# (#571 slice 2). The render corpus proves the move left the pixels
# alone; these examples pin the layout arithmetic, the names and order
# of every draw and record, and the order the surface ASKS its host --
# which is part of what moved, because the menu trigger runs a verb in
# the middle of the draw and the chips read after it must see its
# effect.
private class FakeHost
  include Burl::UI::FooterSurface::Host

  getter asked = [] of String
  getter drawn : {String, String}? = nil
  getter changes_rect : RaylibCompose::Rect? = nil
  getter changes_told = 0
  property save = "saved 14:32"
  property chips = [{"nav", true}, {"src", false}]
  property details = "scenario.burl - 1 KB"
  property read_only = false
  property mode_line : String? = nil
  getter mode_args : {Int32, Int32, Int32, Int32}? = nil
  property file_error = false
  property save_error = false

  def footer_save_state : String
    @asked << "save"
    @save
  end

  def footer_chips : Array({String, Bool})
    @asked << "chips"
    @chips
  end

  def footer_read_only? : Bool
    @asked << "read_only"
    @read_only
  end

  def footer_file_details : String
    @asked << "details"
    @details
  end

  def footer_file_error? : Bool
    @asked << "file_error"
    @file_error
  end

  # The notice that a code was used, and what of it was drawn, where.
  property notice : String? = nil
  getter notice_drawn : {String, Int32}? = nil

  def footer_file_notice : String?
    @notice
  end

  def footer_notice_draw(text : String, x : Int32, y : Int32, size : Int32) : Nil
    @notice_drawn = {text, x}
  end

  def footer_save_error? : Bool
    @asked << "save_error"
    @save_error
  end

  def footer_mode_line(x : Int32, text_y : Int32, max_w : Int32, size : Int32) : String?
    @asked << "mode_line"
    @mode_args = {x, text_y, max_w, size}
    @mode_line
  end

  def footer_menu_pressed : Nil
    @asked << "menu_pressed"
  end

  def footer_drawn(file_text : String, save_text : String) : Nil
    @asked << "drawn"
    @drawn = {file_text, save_text}
  end

  def footer_changes_drawn(rect : RaylibCompose::Rect?) : Nil
    @changes_told += 1
    @changes_rect = rect
  end

  def footer_proposals_drawn(rect : RaylibCompose::Rect?) : Nil
  end

  property tail : String? = nil
  getter offer_rects : {RaylibCompose::Rect?, RaylibCompose::Rect?}? = nil

  def footer_file_tail : String?
    @tail
  end

  def footer_file_short(details : String) : String?
    nil
  end

  def footer_offer_drawn(open : RaylibCompose::Rect?, not_now : RaylibCompose::Rect?) : Nil
    @offer_rects = {open, not_now}
  end

  def footer_file_drawn(rect : RaylibCompose::Rect) : Nil
  end

  # The bell (plan 369 slice 2), drawn by the host: nil draws none, and
  # a width draws one that wide, its right edge where it was asked to be.
  property bell_w : Int32? = nil
  getter bell_args : {Int32, Int32, Int32}? = nil

  def footer_bell(right : Int32, y : Int32, h : Int32) : Int32?
    @asked << "bell"
    @bell_args = {right, y, h}
    @bell_w.try { |w| right - w }
  end

  # Plan 2052 S4: the conflicts chip, on the bell's terms.
  property conflict_w : Int32? = nil

  def footer_conflict_chip(right : Int32, y : Int32, h : Int32) : Int32?
    @asked << "conflicts"
    @conflict_w.try { |w| right - w }
  end

  # Plan 411: Sync, at the chips' left edge.
  property sync_w : Int32? = nil

  def footer_sync(right : Int32, y : Int32, h : Int32) : Int32?
    @asked << "sync"
    @sync_w.try { |w| right - w }
  end
end

# The footer at 800x450: FOOTER_H 20 under a 430px content area.
private RECT = RaylibCompose::Rect.new(0, 430, 800, 20)

private def draw(host, canvas = RecordingCanvas.new, rect = RECT)
  Burl::UI::FooterSurface.new(host, 14).draw(canvas, rect)
  canvas
end

describe Burl::UI::FooterSurface do
  it "declares the whole footer rectangle as `footer`" do
    got = [] of {String, {Int32, Int32, Int32, Int32}}
    Burl::UI::FooterSurface.new(FakeHost.new, 14).each_region(RECT) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"footer", {0, 430, 800, 20}}]
  end

  # HELDRAISE's footer line is cut to this room so the notebook's name
  # survives (note 866, item 3). The draw is the judge: a save line as
  # wide as the room leaves the file zone exactly `scenario.burl..`.
  it "leaves the file zone keep_w beside the read-only chip, by the draw's own layout" do
    seven = ->(s : String) { s.size * 7 }
    room = Burl::UI::FooterSurface.save_room_beside_read_only(800, seven.call("scenario.burl..")) { |s| seven.call(s) }
    host = FakeHost.new
    host.read_only = true
    host.save = "x" * (room // 7)
    host.details = "scenario.burl - 1 KB"
    draw(host)
    host.drawn.not_nil![0].should eq("scenario.burl..")
    host.save = "x" * (room // 7 + 1)
    draw(host)
    host.drawn.not_nil![0].should eq("scenario.bur..")
  end

  # The same with the bell beside the chip (plan 369 slice 2): the room
  # gives up the bell's width and its PAD, and the name still survives.
  it "leaves the file zone keep_w beside the read-only chip and the bell" do
    seven = ->(s : String) { s.size * 7 }
    room = Burl::UI::FooterSurface.save_room_beside_read_only(800, seven.call("scenario.burl.."), 50) { |s| seven.call(s) }
    host = FakeHost.new
    host.read_only = true
    host.bell_w = 50
    host.save = "x" * (room // 7)
    host.details = "scenario.burl - 1 KB"
    draw(host)
    host.drawn.not_nil![0].should eq("scenario.burl..")
    host.save = "x" * (room // 7 + 1)
    draw(host)
    host.drawn.not_nil![0].should eq("scenario.bur..")
  end

  it "puts the menu trigger one pixel under the rule, pinned left" do
    Burl::UI::FooterSurface.menu_rect(RECT).should eq RaylibCompose::Rect.new(0, 431, 64, 19)
  end

  # Measure is 7px a character (RecordingCanvas), text_y is 430 + 3,
  # and every band is y + 2 by h - 4.
  it "draws and records every zone in the order the old draw_footer did" do
    draw(FakeHost.new).calls.should eq [
      "hrule footer.rule 0 430 800 Rule",
      "button footer.menu {0, 431, 64, 19} \"menu\" 14",
      "text \"saved 14:32\" 715 433 14 Label",
      "record footer.save {715, 432, 77, 16}",
      "fill {645, 432, 29, 16} Highlight",
      "text \"nav\" 649 433 14 Ink",
      "text \"src\" 682 433 14 Hint",
      "record footer.chips {645, 432, 62, 16}",
      "text \"scenario.burl - 1 KB\" 72 433 14 Label",
      "record footer.file {72, 432, 140, 16}",
    ]
  end

  # Plan 185, frame R7: a refused write is said in the chrome's error ink,
  # and only while the zone is showing it -- the host decides that.
  it "draws the file zone in the Error role while the host says it is a refusal, Label otherwise" do
    host = FakeHost.new
    host.details = "remark not removed: the file is busy - nothing changed"
    host.file_error = true
    draw(host).calls.should contain("text \"remark not removed: the file is busy - nothing changed\" 72 433 14 Error")
    host.file_error = false
    draw(host).calls.should contain("text \"remark not removed: the file is busy - nothing changed\" 72 433 14 Label")
  end

  # Plan 196 S3, frame S3-3 (P2): an export's failure is said in the save
  # zone, in the error ink, and only while the host says the zone is
  # showing it.
  it "draws the save zone in the Error role while the host says it shows a failure, Label otherwise" do
    host = FakeHost.new
    host.save = "could not write x.sql: disk full"
    host.save_error = true
    draw(host).calls.any?(&.matches?(/^text "could not write x\.sql: disk full" \d+ 433 14 Error$/)).should be_true
    host.save_error = false
    draw(host).calls.any?(&.matches?(/^text "could not write x\.sql: disk full" \d+ 433 14 Label$/)).should be_true
  end

  it "asks for the save state and the chips only after the trigger has had its click" do
    host = FakeHost.new
    canvas = RecordingCanvas.new
    canvas.button_fires = true
    draw(host, canvas)
    host.asked.should eq ["menu_pressed", "save", "save_error", "read_only", "chips", "sync", "bell", "conflicts", "mode_line", "details", "file_error", "drawn"]
  end

  # Open 360 (note 257, R1c and A1): one grey chip replaces nav/src, and
  # the pair is not asked for at all. "read-only" is 9 characters, 63px,
  # plus CHIP_PAD either side: 71px, ending PAD short of the save zone.
  it "draws the one read-only chip in place of nav/src" do
    host = FakeHost.new
    host.read_only = true
    calls = draw(host).calls
    calls[4..6].should eq [
      "fill {636, 432, 71, 16} Hint",
      "text \"read-only\" 640 433 14 Background",
      "record footer.chips {636, 432, 71, 16}",
    ]
    host.asked.should_not contain "chips"
  end

  it "does not report a click the trigger did not get" do
    host = FakeHost.new
    draw(host)
    host.asked.should_not contain "menu_pressed"
  end

  it "reports what reached the framebuffer" do
    host = FakeHost.new
    draw(host)
    host.drawn.should eq({"scenario.burl - 1 KB", "saved 14:32"})
  end

  # Plan 186 slice 9, ADR-0024 §10: while Decorate mode is up the host
  # draws its mode line in the file zone, which is recorded as
  # `footer.mode` from the zone's left edge to the chips, and
  # `footer.file` is not recorded at all.
  it "records footer.mode in place of footer.file while the host draws a mode line" do
    host = FakeHost.new
    host.mode_line = "Decorate   divider - click to bind it"
    calls = draw(host).calls
    calls.last.should eq "record footer.mode {72, 432, 573, 16}"
    calls.none?(&.starts_with?("record footer.file")).should be_true
    # The host is handed the zone: x, the text baseline row, the room
    # before the chips less PAD, and the font size.
    host.mode_args.should eq({72, 433, 565, 14})
    host.drawn.should eq({"Decorate   divider - click to bind it", "saved 14:32"})
    host.asked.should_not contain "details"
  end

  it "draws the file details when the host has no mode line (the control)" do
    host = FakeHost.new
    calls = draw(host).calls
    calls.none?(&.starts_with?("record footer.mode")).should be_true
    calls.should contain "record footer.file {72, 432, 140, 16}"
  end
end

# Plan 409 slice 4 (F4a, F4b): the changes view's chip, left of the pair,
# is the one chip a click acts on, so it is recorded and reported on its
# own. "changes" is 7 characters: 49 + 2 * 4 = 57 wide, at 715 - 8 - (57
# + 29 + 29 + 2 * 4) = 584, and nav's fill is where it always was.
describe "Burl::UI::FooterSurface's changes chip" do
  it "records footer.changes over the chip, grey while off, and reports that rectangle" do
    host = FakeHost.new
    host.chips = [{"changes", false}, {"nav", true}, {"src", false}]
    calls = draw(host).calls
    calls[4..7].should eq [
      "record footer.changes {584, 432, 57, 16}",
      "text \"changes\" 588 433 14 Hint",
      "fill {645, 432, 29, 16} Highlight",
      "text \"nav\" 649 433 14 Ink",
    ]
    host.changes_rect.should eq RaylibCompose::Rect.new(584, 432, 57, 16)
  end

  it "lights the chip while the view is on, on the same band" do
    host = FakeHost.new
    host.chips = [{"changes", true}, {"nav", true}, {"src", false}]
    draw(host).calls[4..6].should eq [
      "record footer.changes {584, 432, 57, 16}",
      "fill {584, 432, 57, 16} Highlight",
      "text \"changes\" 588 433 14 Ink",
    ]
  end

  # The control: no chip, no target -- and the host is still told, so a
  # frame that drops the chip drops a click target left from the last one.
  it "records no footer.changes and reports nil when the chip is not offered" do
    host = FakeHost.new
    draw(host).calls.none?(&.includes?("footer.changes")).should be_true
    host.changes_told.should eq 1
    host.changes_rect.should be_nil
  end

  # Plan 369 slice 2 (frames U2-U3): the bell sits at the chips' left
  # edge, minus PAD, drawn by the host. The file zone gives up its room.
  it "asks the host for the bell with its right edge PAD left of the chips, and records footer.bell" do
    host = FakeHost.new
    host.bell_w = 50
    calls = draw(host).calls
    host.bell_args.should eq({637, 430, 20}) # chips at 645, less PAD
    calls.should contain "record footer.bell {587, 432, 50, 16}"
    # The file zone stops PAD short of the bell, as it did of the chips.
    host.details = "x" * 80
    draw(host)
    host.drawn.not_nil![0].size.should be <= (587 - 8 - 72) // 7
  end

  # Plan 411 (SYNCBUTTON): Sync takes the bell's place at the chips' left
  # edge, and the bell moves left of it.
  it "asks for Sync PAD left of the chips, and the bell PAD left of Sync" do
    host = FakeHost.new
    host.sync_w = 40
    host.bell_w = 50
    calls = draw(host).calls
    calls.should contain "record footer.sync {597, 432, 40, 16}" # chips at 645, less PAD
    host.bell_args.should eq({589, 430, 20})
    calls.should contain "record footer.bell {539, 432, 50, 16}"
  end

  # Plan 2052 S4 (frame cl-1a-chip): the conflicts chip PAD left of the
  # bell, recorded as footer.conflicts, and the file zone gives up its room
  # to it, so the count is never what is cut.
  it "asks for the conflicts chip PAD left of the bell, and the file zone stops short of it" do
    host = FakeHost.new
    host.bell_w = 50
    host.conflict_w = 80
    calls = draw(host).calls
    calls.should contain "record footer.conflicts {499, 432, 80, 16}" # the bell at 587, less PAD
    host.details = "x" * 80
    draw(host)
    host.drawn.not_nil![0].size.should be <= (499 - 8 - 72) // 7
  end

  # The control: no bell, no target, and the file zone keeps the chips'
  # edge as before.
  it "records no footer.bell when the host draws none" do
    host = FakeHost.new
    draw(host).calls.none?(&.includes?("footer.bell")).should be_true
    host.details = "x" * 80
    draw(host)
    host.drawn.not_nil![0].size.should be > (587 - 8 - 72) // 7
  end

  # Plan SAVEKEEPS slice 4: the two links end the line whole. A title that
  # does not fit beside them is dropped with the rest of the sentence, for a
  # short one that still says what happened.
  it "says the short form when the whole offer does not fit, links whole" do
    host = FakeHost.new
    host.tail = "  [ Open it ]  [ Not now ]"
    host.details = %(text of "#{"x" * 80}" was kept when it could not be saved) + host.tail.not_nil!
    draw(host)

    host.drawn.not_nil![0].should eq "kept text  [ Open it ]  [ Not now ]"
    open, not_now = host.offer_rects.not_nil!
    open.not_nil!.x.should be < not_now.not_nil!.x
  end

  it "says the whole offer when it fits" do
    host = FakeHost.new
    host.tail = "  [ Open it ]  [ Not now ]"
    host.details = %(text of "a" was kept when it could not be saved) + host.tail.not_nil!
    draw(host)
    host.drawn.not_nil![0].should eq host.details
  end

  it "cuts the short form only when even it does not fit, never the links" do
    host = FakeHost.new
    host.conflict_w = 340
    host.tail = "  [ Open it ]  [ Not now ]"
    host.details = %(text of "#{"x" * 80}" was kept when it could not be saved) + host.tail.not_nil!
    draw(host)

    shown = host.drawn.not_nil![0]
    shown.should start_with "kep"
    shown.should end_with "..  [ Open it ]  [ Not now ]"
  end
end
