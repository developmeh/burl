require "./spec_helper"
require "../src/burl_ui/*"

# BUG FOLDEDROWS (plan 285, note 2874; Paul, 2026-12-21, on v1.84.0: three
# gray squares over the CONTEXT column). A folded section draws no rows, so
# it draws no marks for them either, and neither a folded section nor a
# shortened list takes a click for a row it does not draw: such a click
# belongs to whatever is drawn there. Clicks go through
# `#handle_context_click`, at points read off the geometry the column draws
# from. Helpers are prefixed `cfr_`, since every ui spec shares one binary.
class Burl::UI::App
  def cfr_setup(id : Int64) : Nil
    @path_row_measure = ->(s : String) { s.size * 7 }
    @window_w = 1280
    @window_h = 1600
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    cfr_frame!
  end

  # What each frame reads for the column, as `#update` does.
  def cfr_frame! : Nil
    sync_body_to_selection!
    refresh_backlinks
    refresh_links_out
    refresh_guidance_marks!
  end

  def cfr_list_totals : {Int32, Int32}
    {backlinks_section.total, links_out_section.total}
  end

  # `offset` px down from the top of the section `id`.
  def cfr_click!(id : String, offset : Int32) : Nil
    handle_context_click(@panes.context.x + 20, context_section_top(id).not_nil! + offset)
  end

  def cfr_fold!(id : String) : Nil
    cfr_click!(id, ROW_HEIGHT // 2)
    cfr_folded?(id).should be_true
  end

  def cfr_folded?(id : String) : Bool
    context_sections.find! { |section| section.id == id }.collapsed?
  end

  # The middle of a section's row, 0 being its first under the header.
  def cfr_row(index : Int32) : Int32
    ROW_HEIGHT * (index + 1) + ROW_HEIGHT // 2
  end

  # A short window, its column scrolled down by one row.
  def cfr_scroll! : Nil
    @window_h = 200
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    update_context_scroll!
    @context_scroll.scroll(ROW_HEIGHT)
    context_scroll_offset.should eq(ROW_HEIGHT)
  end

  def cfr_selected : Int64
    @tree.selected_row.not_nil!.item.id
  end
end

# "Subject" under "Rules", whose guidance is accepted, and under "Drafts",
# whose guidance is not. Subject links to "Second target" and "Target", and
# `backlinks` notes link to Subject. Yields the window on Subject, and the
# ids by title.
private def cfr_app(backlinks : Int32, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        rules = notes.create(nil, "Rules", "text", format: "markdown")
        drafts = notes.create(rules.id, "Drafts", "text", format: "markdown")
        notes.create(nil, "Target", "text", format: "markdown")
        notes.create(nil, "Second target", "text", format: "markdown")
        subject = notes.create(drafts.id, "Subject", "[[Target]]\n[[Second target]]", format: "markdown")
        backlinks.times { |i| notes.create(nil, "From #{i}", "[[Subject]]", format: "markdown") }
        guidance = Burl::Guidance.new(db.db)
        guidance.set(rules.id, ["Lanes never push."])
        guidance.accept!(rules.id)
        guidance.set(drafts.id, ["Drafts stay drafts."])
        db.save
        app = Burl::UI::App.new(notes, db)
        app.cfr_setup(subject.id)
        # The fixture fired: Subject is open and both lists are read.
        app.cfr_selected.should eq(subject.id)
        app.cfr_list_totals.should eq({backlinks, 2})
        yield app, notes.all.to_h { |note| {note.title, note.id} }
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a folded GUIDANCE section (BUG FOLDEDROWS)" do
  it "draws a mark for each note above while open, and none once folded" do
    cfr_app(backlinks: 1) do |app, _ids|
      row = Burl::UI::App::ROW_HEIGHT
      top = app.context_guidance_top
      # Under the header, `[ show ]` and `from above:`.
      app.guidance_context_marks.should eq([{top + 3 * row, true}, {top + 4 * row, false}])
      app.cfr_fold!("context.guidance")
      app.guidance_context_marks.should be_empty
    end
  end

  # Paul, 2026-12-22, note 2874, choice A.
  it "leaves a mark's room before each note above, and draws no arrow there or on the label" do
    cfr_app(backlinks: 1) do |app, _ids|
      cell = app.settings.font_size
      app.guidance_context_rows.should eq([{"->[ show ]", 0}, {"from above:", 0}, {"Rules", cell}, {"Drafts", cell}])
    end
  end

  it "leaves a click on the BACKLINKS header to BACKLINKS" do
    cfr_app(backlinks: 1) do |app, _ids|
      app.cfr_fold!("context.guidance")
      app.cfr_click!("context.backlinks", 4)
      app.guidance_shown?.should be_false
      app.cfr_folded?("context.backlinks").should be_true
    end
  end

  it "leaves a click on a backlink to that backlink" do
    cfr_app(backlinks: 3) do |app, ids|
      app.cfr_fold!("context.guidance")
      app.cfr_click!("context.backlinks", app.cfr_row(1))
      app.cfr_selected.should eq(ids["From 1"])
    end
  end

  # Both read the section top, which already carries the scroll.
  it "keeps its marks and its clicks on their rows in a scrolled column" do
    cfr_app(backlinks: 1) do |app, ids|
      app.cfr_scroll!
      app.guidance_context_marks.first.should eq({app.context_guidance_top + 3 * Burl::UI::App::ROW_HEIGHT, true})
      app.cfr_click!("context.guidance", app.cfr_row(2))
      app.cfr_selected.should eq(ids["Rules"])
    end
  end

  # The controls: open, its own rows answer.
  it "still shows its box, and still opens a note above, while open" do
    cfr_app(backlinks: 1) do |app, ids|
      app.cfr_click!("context.guidance", app.cfr_row(0))
      app.guidance_shown?.should be_true
      app.cfr_click!("context.guidance", app.cfr_row(2))
      app.cfr_selected.should eq(ids["Rules"])
    end
  end
end

describe "a list section's rows that are not drawn (BUG FOLDEDROWS)" do
  # 12 backlinks, 5 drawn: the first LINKS OUT row is where the 8th
  # would be.
  it "leaves a LINKS OUT click alone when BACKLINKS shows only some of its rows" do
    cfr_app(backlinks: 12) do |app, ids|
      app.backlinks_section.shown_rows.should eq(5)
      app.cfr_click!("context.links_out", app.cfr_row(0))
      app.cfr_selected.should eq(ids["Second target"])
    end
  end

  it "leaves a LINKS OUT click alone when BACKLINKS is folded" do
    cfr_app(backlinks: 12) do |app, ids|
      app.cfr_fold!("context.backlinks")
      app.cfr_click!("context.links_out", app.cfr_row(0))
      app.cfr_selected.should eq(ids["Second target"])
    end
  end

  it "opens nothing from the space under a folded LINKS OUT" do
    cfr_app(backlinks: 1) do |app, ids|
      app.cfr_fold!("context.links_out")
      app.cfr_click!("context.links_out", app.cfr_row(1))
      app.cfr_selected.should eq(ids["Subject"])
    end
  end
end
