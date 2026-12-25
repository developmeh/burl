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
