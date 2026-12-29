require "./spec_helper"
require "../src/burl_ui/*"

# REVIEW 3132: while guidance waits for a press, the box shows the text as
# written, all of it, and formatted after the press. The press accepts the
# text the box holds, by its hash. A line at the box's foot says how much
# of a waiting text is below.

class Burl::UI::App
  def gbw_frame! : Nil
    refresh_from_database!
  end

  def gbw_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def gbw_mode : Mode
    @mode
  end

  def gbw_rows : Array(String)
    guidance_reading_rows.skip(guidance_notice_rows.size).map(&.spans.map(&.text).join)
  end

  def gbw_status : String?
    @link_status
  end

  # A 1280x800 window: with no window the pane has no height and the box
  # no cap.
  def gbw_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def gbw_scroll_to!(row : Int32) : Nil
    sync_guidance_scroll!(guidance_row_count)
    @guidance_scroll.scroll_to(row)
  end

  def gbw_offset : Int32
    sync_guidance_scroll!(guidance_row_count)
    @guidance_scroll.offset
  end

  def gbw_scroll_max : Int32
    sync_guidance_scroll!(guidance_row_count)
    @guidance_scroll.max_offset
  end

  def gbw_type!(text : String) : Nil
    @guidance_editor.insert_text(text)
  end

  def gbw_step!(step : String) : Nil
    run_script_step(step)
  end
end

private GBW_MARK = Burl::UI::ShownLine::HIDDEN

# Every kind of text the formatted box leaves out, one marker word each.
private GBW_TABLE = [
  "PLAIN apple: an ordinary line.",
  "",
  "<!-- BLOCKCOMMENT banana -->",
  "",
  "Inline comment: before <!-- INLINECOMMENT cherry --> after.",
  "Inline tag: <span title=\"TAGATTR mango\">tagged</span> end.",
  "",
  "Link: [linklabel](https://example.invalid/LINKADDR-damson \"LINKTITLE elder\")",
  "Image: ![imagelabel](https://example.invalid/IMGADDR-kiwi \"IMGTITLE lime\")",
  "",
  "[refdef]: https://example.invalid/DEFADDR-fig \"DEFTITLE grape\"",
  "",
  "```text FENCEWORDS-huckleberry",
  "code inside the fence",
  "```",
  "",
  "## A heading with its marks",
  "- a list item with its dash",
]

private GBW_WORDS = %w[apple BLOCKCOMMENT INLINECOMMENT TAGATTR LINKADDR-damson LINKTITLE IMGADDR-kiwi IMGTITLE
  DEFADDR-fig DEFTITLE FENCEWORDS-huckleberry]

# A notebook with "Guided", whose guidance is `lines`, not accepted unless
# `accepted`; the window opens on it with the box hidden.
private def with_gbw(lines : Array(String), accepted : Bool = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guided = notes.create(nil, "Guided", "body", format: "markdown")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(guided.id, lines)
        guidance.accept!(guided.id) if accepted
        db.save
        app = Burl::UI::App.new(notes, db)
        app.gbw_select!(guided.id)
        2.times { app.gbw_frame! }
        yield app, db, guided
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A second connection to the same file writes guidance: an assistant, or
# another window, as far as this one can tell.
private def gbw_outside(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    yield Burl::Guidance.new(other.db)
  ensure
    other.close
  end
end

private def gbw_presses(db : Burl::Database) : Int64
  db.db.query_one("SELECT COUNT(*) FROM guidance_acceptance", as: Int64)
end

describe "the guidance box while its text waits for a press (REVIEW 3132)" do
  it "draws every line as written: comments, tags, addresses, titles, definitions and fence words" do
    with_gbw(GBW_TABLE) do |app|
      app.show_guidance_box!
      app.guidance_waiting?.should be_true
      app.gbw_rows.should eq(GBW_TABLE)
      drawn = app.gbw_rows.join("\n")
      GBW_WORDS.each { |word| drawn.should contain(word) }
      app.guidance_header_text.should eq("GUIDANCE - waiting, shown as written")
    end
  end

  # Control: the same text formatted leaves the words out, so the example
  # above is about the waiting box and not about the fixture.
  it "draws the same text formatted once it is accepted, as before" do
    with_gbw(GBW_TABLE, accepted: true) do |app|
      app.show_guidance_box!
      app.guidance_waiting?.should be_false
      drawn = app.gbw_rows.join("\n")
      drawn.should contain("apple")
      drawn.should_not contain("BLOCKCOMMENT")
      drawn.should_not contain("LINKADDR-damson")
      drawn.should_not contain("## A heading")
      app.guidance_header_text.should eq("GUIDANCE")
    end
  end

  it "is formatted after the press" do
    with_gbw(GBW_TABLE) do |app, db, guided|
      app.show_guidance_box!
      app.gbw_rows.should eq(GBW_TABLE)
      app.accept_guidance!
      2.times { app.gbw_frame! }
      Burl::Guidance.new(db.db).cascade(guided.id).complete?.should be_true
      app.guidance_waiting?.should be_false
      app.gbw_rows.join("\n").should_not contain("BLOCKCOMMENT")
      app.guidance_header_text.should eq("GUIDANCE")
    end
  end

  it "shows a change to accepted guidance as written again, and it waits" do
    with_gbw(["Lanes never push."], accepted: true) do |app, db, guided|
      app.show_guidance_box!
      app.guidance_waiting?.should be_false
      gbw_outside(db, &.set(guided.id, ["Lanes never push.", "<!-- a comment -->"]))
      2.times { app.gbw_frame! }
      app.guidance_waiting?.should be_true
      app.gbw_rows.should eq(["Lanes never push.", "<!-- a comment -->"])
      app.guidance_offer_visible?.should be_true
    end
  end

  it "marks a line with a character burl cannot draw, at the line's end, and draws a question mark for it" do
    lines = ["Keep it under\u{200B}ten lines.", "End with \u{0434}\u{0430}.", "A plain line?"]
    with_gbw(lines) do |app|
      app.show_guidance_box!
      app.gbw_rows.should eq([
        "Keep it under?ten lines.   #{GBW_MARK}",
        "End with ??.   #{GBW_MARK}",
        "A plain line?",
      ])
    end
  end

  # Whatever a note holds of a line with a null character in it, the box
  # draws that, and the press puts that in force.
  it "draws a line written with a null character as the text the press puts in force" do
    with_gbw(["a\u{0000}b after the null", "Second line."]) do |app, db, guided|
      app.show_guidance_box!
      rows = app.gbw_rows
      rows.last.should eq("Second line.")
      app.accept_guidance!
      given = Burl::Guidance.new(db.db).cascade(guided.id).text.not_nil!.split('\n')
      rows.should eq(given.map { |line| Burl::UI::ShownLine.marked?(line) ? "#{Burl::UI::ShownLine.drawn(line)}   #{GBW_MARK}" : line })
    end
  end

  it "draws the editor on the note's lines while the text waits, under the plain heading" do
    with_gbw(["<!-- kept -->", "Rule."]) do |app|
      app.enter_guidance_editor!
      app.gbw_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.guidance_header_text.should eq("GUIDANCE")
      app.guidance_below_row?.should be_false
    end
  end
end

describe "the press on waiting guidance accepts the text the box holds (REVIEW 3132)" do
  it "accepts nothing and shows the new text when the text changed after the box drew it" do
    with_gbw(["Lanes never push."]) do |app, db, guided|
      app.show_guidance_box!
      app.gbw_rows.should eq(["Lanes never push."])
      # Written between the frame and the press.
      gbw_outside(db, &.set(guided.id, ["Lanes never push.", "<!-- another comment -->"]))
      app.accept_guidance!
      gbw_presses(db).should eq(0)
      Burl::Guidance.new(db.db).cascade(guided.id).complete?.should be_false
      app.gbw_status.should eq("The guidance changed. Read it again.")
      app.gbw_rows.should eq(["Lanes never push.", "<!-- another comment -->"])
      app.guidance_offer_visible?.should be_true
      # The next press is for the text now drawn.
      app.accept_guidance!
      gbw_presses(db).should eq(1)
      Burl::Guidance.new(db.db).cascade(guided.id).text.should eq("Lanes never push.\n<!-- another comment -->")
    end
  end

  it "holds for the action by name, as a script or a key would reach it" do
    with_gbw(["Lanes never push."]) do |app, db, guided|
      app.show_guidance_box!
      gbw_outside(db, &.set(guided.id, ["Lanes may push."]))
      app.gbw_step!("accept-guidance")
      gbw_presses(db).should eq(0)
      app.gbw_status.should eq("The guidance changed. Read it again.")
    end
  end

  it "opens the box and accepts nothing while the box is hidden" do
    with_gbw(["Lanes never push."]) do |app, db, guided|
      app.guidance_shown?.should be_false
      app.accept_guidance!
      app.guidance_shown?.should be_true
      gbw_presses(db).should eq(0)
      app.gbw_status.should be_nil
      app.accept_guidance!
      gbw_presses(db).should eq(1)
      Burl::Guidance.new(db.db).cascade(guided.id).complete?.should be_true
    end
  end

  it "leaves the editor and accepts nothing while the box is the editor" do
    with_gbw(["Lanes never push."]) do |app, db, _guided|
      app.enter_guidance_editor!
      app.accept_guidance!
      app.gbw_mode.should eq(Burl::UI::App::Mode::Tree)
      gbw_presses(db).should eq(0)
      app.gbw_rows.should eq(["Lanes never push."])
    end
  end

  it "takes one press for guidance a person typed here and left the editor on" do
    with_gbw(["Lanes never push."], accepted: true) do |app, db, guided|
      app.enter_guidance_editor!
      app.gbw_type!("Ask first. ")
      app.leave_guidance_editor!
      app.gbw_mode.should eq(Burl::UI::App::Mode::Tree)
      typed = app.gbw_rows
      typed.join.should contain("Ask first.")
      app.guidance_waiting?.should be_true
      app.accept_guidance!
      cascade = Burl::Guidance.new(db.db).cascade(guided.id)
      cascade.complete?.should be_true
      cascade.text.should eq(typed.join("\n"))
      app.gbw_status.should_not eq("The guidance changed. Read it again.")
    end
  end

  it "accepts nothing when another removal waits than the one the box showed" do
    with_gbw(["Lanes never push."], accepted: true) do |app, db, guided|
      guidance = Burl::Guidance.new(db.db)
      gbw_outside(db, &.set(guided.id, [] of String))
      2.times { app.gbw_frame! }
      app.show_guidance_box!
      app.guidance_header_text.should eq("GUIDANCE - removed")
      # A text pressed and removed again after the frame.
      gbw_outside(db) do |other|
        other.set(guided.id, ["Lanes may push."])
        other.accept!(guided.id)
        other.set(guided.id, [] of String)
      end
      before = db.db.query_one("SELECT hex(guidance_hash) FROM guidance_acceptance", as: String)
      app.accept_guidance!
      db.db.query_one("SELECT hex(guidance_hash) FROM guidance_acceptance", as: String).should eq(before)
      guidance.removal_waiting?(guided.stable_id).should be_true
      app.gbw_status.should eq("The guidance changed. Read it again.")
      # The removal now shown is the one the next press accepts.
      app.accept_guidance!
      guidance.removal_waiting?(guided.stable_id).should be_false
    end
  end
end

private GBW_LONG = (1..40).map { |i| i == 30 ? "rule 30 \u{200B}" : (i % 7 == 0 ? "" : "rule #{i}") }

describe "the line that says how much of a waiting text is below (REVIEW 3132)" do
  it "is not there, and takes no row, when the whole text fits" do
    with_gbw(["one", "two", "three"]) do |app|
      app.show_guidance_box!
      app.gbw_window!
      app.guidance_below_row?.should be_false
      app.guidance_below.should be_nil
      app.guidance_visible_rows.should eq(3)
    end
  end

  it "counts the written lines under the box's last row, blank ones too, and the marked ones among them" do
    with_gbw(GBW_LONG) do |app|
      app.show_guidance_box!
      app.gbw_window!
      app.guidance_below_row?.should be_true
      shown = app.guidance_visible_rows
      # Setup control: the box is capped, and at more than one row.
      shown.should be > 1
      shown.should be < 29
      app.guidance_below.should eq({40 - shown, 1})
      app.guidance_below_text.should eq("#{40 - shown} more lines below, 1 with characters burl cannot draw")
    end
  end

  it "keeps its row and the box's height while the box scrolls, and says nothing at the end" do
    with_gbw(GBW_LONG) do |app|
      app.show_guidance_box!
      app.gbw_window!
      height = app.guidance_section_h
      shown = app.guidance_visible_rows
      app.gbw_scroll_to!(25)
      app.guidance_section_h.should eq(height)
      app.guidance_visible_rows.should eq(shown)
      # Line 30 is the marked one: counted only while it is under the foot.
      app.guidance_below.should eq({40 - 25 - shown, 25 + shown <= 29 ? 1 : 0})
      app.gbw_scroll_to!(app.gbw_scroll_max)
      app.gbw_scroll_max.should eq(40 - shown)
      app.guidance_below.should be_nil
      app.guidance_below_text.should eq("")
      app.guidance_below_row?.should be_true
    end
  end

  it "counts again when the waiting text changes" do
    with_gbw(GBW_LONG) do |app, db, guided|
      app.show_guidance_box!
      app.gbw_window!
      shown = app.guidance_visible_rows
      gbw_outside(db, &.set(guided.id, GBW_LONG + ["rule 41 \u{202E}", "rule 42"]))
      2.times { app.gbw_frame! }
      app.guidance_below.should eq({42 - shown, 2})
    end
  end

  it "starts a new waiting text at its top" do
    with_gbw(GBW_LONG) do |app, db, guided|
      app.show_guidance_box!
      app.gbw_window!
      app.gbw_scroll_to!(10)
      app.gbw_offset.should eq(10)
      gbw_outside(db, &.set(guided.id, GBW_LONG + ["rule 41"]))
      2.times { app.gbw_frame! }
      app.gbw_offset.should eq(0)
    end
  end

  it "is gone after the press, and the box holds as many rows as before the line" do
    with_gbw(GBW_LONG) do |app|
      app.show_guidance_box!
      app.gbw_window!
      shown = app.guidance_visible_rows
      app.accept_guidance!
      2.times { app.gbw_frame! }
      app.guidance_below_row?.should be_false
      app.guidance_visible_rows.should eq(shown + 1)
    end
  end

  it "says one line in the singular" do
    Burl::UI::App.guidance_below_words(1, 0, 400) { |s| s.size * 7 }.should eq("1 more line below")
  end

  it "uses the short words where the long ones do not fit one row" do
    measure = ->(s : String) { s.size * 7 }
    Burl::UI::App.guidance_below_words(12, 1, 400, &measure).should eq("12 more lines below, 1 with characters burl cannot draw")
    Burl::UI::App.guidance_below_words(12, 1, 200, &measure).should eq("12 more below, 1 marked")
    Burl::UI::App.guidance_below_words(12, 0, 148, &measure).should eq("12 more lines below")
    Burl::UI::App.guidance_below_words(12, 0, 100, &measure).should eq("12 more below")
  end
end
