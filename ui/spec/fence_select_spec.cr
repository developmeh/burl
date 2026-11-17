require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, BUG FENCESELECT: a reading selection inside a fenced code
# block is made, copies, and is seen. The pixels are the render
# scenarios' (`read-selection-fence`, `read-selection-into-fence`,
# `read-keys-extend-fence`); this file holds the paint order those
# pixels depend on, which an app with no window can still ask.
class Burl::UI::App
  def fsel_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  # A reading selection from source offset `from` to `to`, through the
  # primitive a drag and Shift+arrows both go through.
  def fsel_select_source!(from : Int32, to : Int32) : Nil
    read_move_to(from, extending: false)
    read_move_to(to, extending: true)
  end

  def fsel_copied : String?
    read_selection_source
  end

  # Every fill `#draw_structured` paints, after the selection, on a row
  # the selection has a band on: the boxes that would cover it. A box
  # with an image is a picture, not a fill, and a zero-alpha box is a
  # hit target that paints nothing.
  def fsel_fills_over_selection : Array({Int32, StyledSpan})
    lines = read_caret_lines
    return [] of {Int32, StyledSpan} unless lines
    fsel_selected_rows.flat_map do |row|
      lines[row].spans
        .select { |s| s.box && s.image.nil? && !s.color.a.zero? && !under_fill?(s) }
        .map { |s| {row, s} }
    end
  end

  # The opaque boxes of any kind on the selection's rows, painted before
  # it or after: what `#fsel_fills_over_selection` chooses among.
  def fsel_fills_on_selection : Int32
    lines = read_caret_lines
    return 0 unless lines
    fsel_selected_rows.sum { |row| lines[row].spans.count { |s| s.box && s.image.nil? && !s.color.a.zero? } }
  end

  # The laid-out rows holding a character drawn from inside the
  # selection: the rows `#read_selection_rows` bands. Found by
  # `StyledSpan#src` rather than through that method, because it measures
  # the glyphs and an app with no window measures every one as 0 wide.
  def fsel_selected_rows : Array(Int32)
    lines = read_caret_lines
    range = read_selection
    return [] of Int32 unless lines && range
    (0...lines.size).select do |row|
      lines[row].spans.any? do |s|
        s.box.nil? && (src = s.src) && src.any? { |o| o >= range[0] && o < range[1] }
      end
    end
  end
end

private FSEL_BODY = "Prose here.\n\n```crystal\nputs \"hello\"\n```\n"

private def with_fsel_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Fenced", FSEL_BODY, format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.fsel_select!(note.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a reading selection in a fenced code block (plan 285, BUG FENCESELECT)" do
  it "copies the code it covers" do
    with_fsel_app do |app|
      code = FSEL_BODY.index!("puts")
      app.fsel_select_source!(code, code + "puts \"hello\"".size)
      app.fsel_copied.should eq("puts \"hello\"")
    end
  end

  it "has no fill painted over it on the code's row" do
    with_fsel_app do |app|
      code = FSEL_BODY.index!("puts")
      app.fsel_select_source!(code, code + "puts \"hello\"".size)
      # Presence first: the selection has a band, and the fence's band
      # boxes are on that row, so an empty answer below is about the
      # order they are painted in rather than about nothing being there.
      app.fsel_selected_rows.size.should eq(1)
      app.fsel_fills_on_selection.should be > 0
      app.fsel_fills_over_selection.should be_empty
    end
  end

  it "has none over either part when it runs from the prose into the code" do
    with_fsel_app do |app|
      app.fsel_select_source!(0, FSEL_BODY.index!("hello"))
      app.fsel_selected_rows.size.should eq(2)
      app.fsel_fills_over_selection.should be_empty
    end
  end
end
