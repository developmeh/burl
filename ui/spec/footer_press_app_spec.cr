require "./spec_helper"
require "../src/burl_ui/*"

# A press on each of the footer's targets, in each mode that takes one, by
# the route a real press takes (plan 411, SYNCBUTTON; found on a Mac on
# 2026-12-22, where Sync did nothing in nav). In nav a press is offered to
# `App#tree_press_route` first and in the editor to `PressRoute.body_gesture`,
# and each had a list of its own, so a target named only in
# `#footer_target_clicked!` was drawn and never answered. A spec that calls
# the action by its name, or a scenario that only draws the button, passes on
# such a target.
#
# The action table's guard records the verb instead of running it. Helpers
# are prefixed `fpa_`: every ui spec shares one binary.
class Burl::UI::App
  # Each target and the verb a press on it runs.
  FPA_VERBS = {
    "changes"   => "toggle-changes",
    "bell"      => "open-bell",
    "proposals" => "open-proposals",
    "conflicts" => "open-conflicts",
    "sync"      => "sync",
    "recipe"    => "open-running-recipe",
    # These two are no actions: a press is told by what it does (`#fpa_kept!`).
    "keptopen"   => "kept-open",
    "keptnotnow" => "kept-not-now",
  }

  getter fpa_ran = [] of String
  @fpa_notes = 0

  def fpa_setup(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
    @actions.guard do |name, verb|
      FPA_VERBS.has_value?(name) ? (@fpa_ran << name) : verb.call
      nil
    end
  end

  # The Conflicts view is entered by its method: its verb is one of the
  # recorded ones, and the Tasks view is off (`TasksFeature`).
  def fpa_enter!(action : String) : Nil
    action == "open-conflicts" ? open_conflicts_view! : @actions[action].call
  end

  # Every target on the footer at once. The bell, the conflicts chip and Sync
  # are laid out by the app; the other two keep the rectangle their last frame
  # drew, and a headless app draws none, so they are given one between the
  # panes, where nothing but the footer answers.
  def fpa_show_targets! : Nil
    footer = footer_rect
    footer_proposals_drawn(RaylibCompose::Rect.new(@panes.body.x + 40, footer.y + 2, 60, footer.h - 4))
    footer_changes_drawn(RaylibCompose::Rect.new(@panes.body.x + 140, footer.y + 2, 60, footer.h - 4))
    @bell = Burl::Bell::Summary.new(true, 1, 1, 0, [] of Burl::Bell::Update, [] of Burl::Bell::Asking)
    @queued_write_conflicts = 1
    pin_sync!("ready")
    @recipe_ran = {"Ran Active", @tree.items.first.id}
    say_status!("Ran Active")
    footer_file_drawn(RaylibCompose::Rect.new(@panes.body.x + 240, footer.y + 2, 60, footer.h - 4))
  end

  # A kept text on offer, with its two links where nothing else answers.
  def fpa_offer! : Nil
    script_kept_copy!("kept by the spec")
    footer = footer_rect
    footer_offer_drawn(RaylibCompose::Rect.new(@panes.body.x + 340, footer.y + 2, 60, footer.h - 4),
      RaylibCompose::Rect.new(@panes.body.x + 440, footer.y + 2, 60, footer.h - 4))
    @fpa_notes = @notes.all.size
  end

  # "Open it" made one note and took the offer; "Not now" took the offer alone.
  def fpa_kept! : Nil
    return unless kept_offers.empty?
    case @notes.all.size - @fpa_notes
    when 1 then @fpa_ran << "kept-open"
    when 0 then @fpa_ran << "kept-not-now"
    end
  end

  def fpa_point(target : String) : {Int32, Int32}
    bounds = case target
             when "changes"    then @footer_changes_bounds
             when "bell"       then footer_bell_bounds
             when "proposals"  then @proposal_link
             when "conflicts"  then footer_conflict_chip_bounds
             when "sync"       then footer_sync_bounds
             when "recipe"     then @recipe_line
             when "keptopen"   then @footer_open_rect.try { |r| {r.x, r.y, r.w, r.h} }
             when "keptnotnow" then @footer_not_now_rect.try { |r| {r.x, r.y, r.w, r.h} }
             end
    x, y, w, h = bounds || raise "#{target} is not on the footer"
    {x + w // 2, y + h // 2}
  end

  def fpa_database : Burl::Database
    @db
  end

  # What was written past the app, read as a frame would read it.
  def fpa_reload! : Nil
    reload_from_disk!
  end

  def fpa_mode : Mode
    @mode
  end

  # `#update_edit_guidance` asks this for a real press; every other mode here
  # shares its route with `#scripted_click`.
  def fpa_press!(px : Int32, py : Int32) : Nil
    @mode == Mode::EditGuidance ? guidance_editor_press?(px, py) : scripted_click(px, py)
  end
end

private def fpa_app(&)
  previous = ENV["BURL_UI_RECOVERED_DIR"]?
  with_test_dir do |dir|
    ENV["BURL_UI_RECOVERED_DIR"] = File.join(dir, "recovered")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Active", "text")
        app = Burl::UI::App.new(notes, db)
        app.fpa_setup(note.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_RECOVERED_DIR"] = previous) : ENV.delete("BURL_UI_RECOVERED_DIR")
    end
  end
end

# The action that enters each mode, nil for nav.
private FPA_MODES = {
  Burl::UI::App::Mode::Tree         => nil,
  Burl::UI::App::Mode::EditBody     => "edit-body",
  Burl::UI::App::Mode::EditGuidance => "edit-guidance",
  Burl::UI::App::Mode::Find         => "find",
  Burl::UI::App::Mode::Search       => "search",
  Burl::UI::App::Mode::Tasks        => "open-conflicts",
  Burl::UI::App::Mode::Dictionary   => "dictionary",
}

describe "a press on the footer's targets" do
  it "is held here for every target the footer has" do
    Burl::UI::App::FooterTarget.names.map(&.downcase).sort!.should eq Burl::UI::App::FPA_VERBS.keys.sort!
  end

  FPA_MODES.each do |mode, action|
    Burl::UI::App::FPA_VERBS.each do |target, verb|
      it "runs #{verb} once from #{mode}" do
        fpa_app do |app|
          action.try { |name| app.fpa_enter!(name) }
          app.fpa_mode.should eq mode # the fixture fired
          app.fpa_show_targets!
          app.fpa_offer! if target.starts_with?("kept")
          app.fpa_press!(*app.fpa_point(target))
          app.fpa_kept! if target.starts_with?("kept")
          app.fpa_ran.should eq [verb]
        end
      end
    end

    it "runs nothing for a press beside them from #{mode}" do
      fpa_app do |app|
        action.try { |name| app.fpa_enter!(name) }
        app.fpa_show_targets!
        x, y = app.fpa_point("proposals")
        app.fpa_press!(x + 50, y)
        app.fpa_ran.should be_empty
      end
    end
  end
end

# FOOTER-PRESS (plan 3279): a view that fills the panes leaves the footer in
# sight, so a press on it acts from there. Each press goes through
# `#scripted_click`, which hands it to the method the view's update hands a
# real press to.
class Burl::UI::App
  def fpa_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def fpa_name!(index : Int32, text : String) : Nil
    proposal_select!(index)
    proposal_name_start!
    proposal_name_field.set(text, select_all: false)
  end

  def fpa_naming : {Int32, Bool, String}
    {@proposal_index, proposal_naming?, proposal_name_field.text}
  end

  def fpa_line_conflicts : Int32
    Burl::WriteConflicts.pending_for_block(@db, @notes.blocks.of(@tree.items.first.id).first.stable_id).size
  end
end

# The targets that show nothing under the view, which stays open for them.
private FPA_KEEPS_VIEW = {"sync", "keptnotnow"}

# Two arrivals waiting, each from a copy of its own.
private def fpa_proposals_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    fpa_app do |app|
      home = app.fpa_database
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo")
      {0, 1}.each do |line|
        home.save
        path = File.join(dir, "copy#{line}.burl")
        home.publish_copy_to(path)
        copy = Burl::Database.open(path)
        there = Burl::Blocks.new(copy.db)
        there.set_text(there.of(alpha.id)[line].stable_id, "the copy's #{line}")
        copy.save
        copy.close
        notes.blocks.set_text(notes.blocks.of(alpha.id)[line].stable_id, "home's #{line}")
        home.save
        app.preview_copy!(path)
        app.apply_merge_preview!
      end
      app.open_proposals!
      yield app
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

# A second writer's version of "Active"'s line waiting, with its card open
# from nav, or from the editor with `typed` not yet written.
private def fpa_line_conflict_app(typed : String? = nil, &)
  fpa_app do |app|
    notes = Burl::Notes.new(app.fpa_database.db)
    note = notes.all.find!(&.title.== "Active")
    editor, base = Burl::UI::BodyBlocks.load(notes, note.id, note.body)
    editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, editor.line(0).size))
    editor.insert_text(" here")
    notes.blocks.set_text(base[0].stable_id, "text there")
    Burl::UI::BodyBlocks.flush!(notes, note.id, editor, base).conflicts.should eq 1
    app.fpa_reload!
    if typed
      app.fpa_enter!("edit-body")
      app.fpa_type!(typed)
    end
    app.open_line_conflict!(base[0].stable_id)
    app.fpa_mode.should eq Burl::UI::App::Mode::LineConflict
    yield app, notes, note
  end
end

describe "a press on the footer's targets with Proposals open" do
  (Burl::UI::App::FPA_VERBS.keys - ["proposals"]).each do |target|
    verb = Burl::UI::App::FPA_VERBS[target]
    it "runs #{verb} once" do
      fpa_proposals_app do |app|
        app.fpa_show_targets!
        app.fpa_offer! if target.starts_with?("kept")
        app.fpa_press!(*app.fpa_point(target))
        app.fpa_kept! if target.starts_with?("kept")
        app.fpa_ran.should eq [verb]
        expected = FPA_KEEPS_VIEW.includes?(target) ? Burl::UI::App::Mode::Proposals : Burl::UI::App::Mode::Tree
        app.fpa_mode.should eq expected unless target == "keptopen"
      end
    end
  end

  it "keeps the view, its selection and a half-typed name for a press on its own link" do
    fpa_proposals_app do |app|
      app.fpa_name!(1, "the other ma")
      app.fpa_show_targets!
      app.fpa_press!(*app.fpa_point("proposals"))
      app.fpa_ran.should be_empty
      app.fpa_mode.should eq Burl::UI::App::Mode::Proposals
      app.fpa_naming.should eq({1, true, "the other ma"})
    end
  end

  it "keeps a half-typed name on its sender over a press that leaves the view" do
    fpa_proposals_app do |app|
      app.fpa_name!(1, "the other ma")
      app.fpa_show_targets!
      app.fpa_press!(*app.fpa_point("changes"))
      app.fpa_mode.should eq Burl::UI::App::Mode::Tree
      app.open_proposals!
      app.fpa_naming.should eq({1, true, "the other ma"})
    end
  end

  it "opens the menu from its button" do
    fpa_proposals_app do |app|
      app.footer_menu_pressed
      app.fpa_mode.should eq Burl::UI::App::Mode::FileMenu
    end
  end
end

describe "a press on the footer's targets with a line's conflict open" do
  Burl::UI::App::FPA_VERBS.each do |target, verb|
    it "closes the card, runs #{verb} once and leaves the conflict waiting" do
      fpa_line_conflict_app do |app, _notes, _note|
        app.fpa_show_targets!
        app.fpa_offer! if target.starts_with?("kept")
        app.fpa_press!(*app.fpa_point(target))
        app.fpa_kept! if target.starts_with?("kept")
        app.fpa_ran.should eq [verb]
        app.fpa_mode.should_not eq Burl::UI::App::Mode::LineConflict
        app.fpa_line_conflicts.should eq 1 unless target == "keptopen"
      end
    end
  end

  it "writes what was typed before the card opened" do
    fpa_line_conflict_app(typed: " and typed") do |app, notes, note|
      app.fpa_show_targets!
      app.fpa_press!(*app.fpa_point("sync"))
      app.fpa_ran.should eq ["sync"]
      notes.all.find!(&.id.== note.id).body.should contain "and typed"
    end
  end
end
