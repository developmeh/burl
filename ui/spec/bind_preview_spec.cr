require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 186 slice 9, frames DM5b and DM5c (approved by Paul, 2026-10-07; the
# rule is his, 2026-10-06: "live preview never runs an untrusted shader").
# The bind panel previews the selected shader on the picked region when the
# file is trusted, and for an untrusted file shows "not trusted - preview
# off" and compiles nothing.
#
# The witness for "compiles nothing" is `ShaderCache#attempts`, which counts
# every request for a program, with or without a GL window. A headless
# spec has no window, so no program is ever built and a trusted preview
# cannot be seen by its pixels here; what it can see is that a program was
# *asked for*, and that an untrusted file never asked. The positive control
# in each group is the trusted file's non-zero count: without it a counter
# that never moved would pass every example.
class Burl::UI::App
  # The bind panel open on `region` with `selected` chosen, as
  # `#decorate_pick!` leaves it (`bind_busy_spec.cr`'s helper, kept apart
  # because a spec file's reopened class is one namespace).
  def bp_open!(region : String, selected : String?) : Nil
    @mode = Mode::DecorateBind
    @decorate_picked = region
    @bind_rows = [nil.as(String?)] + ShaderInventory.inventory(@db).keys.sort!.map(&.as(String?))
    @bind_selected = @bind_rows.index(selected) || 0
  end

  # What `shader-feature-on` and `shader-feature-untrusted` do, without the
  # script: adopt the file's shaders, then trust them or not.
  def bp_adopt!(trusted : Bool) : Nil
    refresh_shader_trust!
    trust_shaders! if trusted
  end

  def bp_attempts : Int32
    @shader_cache.attempts
  end

  def bp_preview_for(region : String) : String?
    bind_preview_for(region)
  end
end

# An app over a file with three shaders, trust in a scratch directory.
private def with_preview_app(&)
  saved = {"BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "BURL_UI_SHADER_TRUST" => ENV["BURL_UI_SHADER_TRUST"]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_UI_SHADER_TRUST"] = File.join(dir, "shader_trust.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A note", "a line", format: "markdown")
        %w[grain inkpool wobble].each { |name| Burl::Shaders.new(db.db).create(name, "#version 330\n// #{name}\n") }
        db.save
        yield Burl::UI::App.new(notes, db)
      end
    ensure
      saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    end
  end
end

describe "the bind panel's live preview (plan 186 DM5b, DM5c)" do
  after_each { Burl::UI::ShaderFeature.unforce! }

  it "asks for a program when a trusted file's shader is selected on an edge (positive control)" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      app.bp_open!("divider", "grain")
      before = app.bp_attempts
      app.bind_preview_shader
      (app.bp_attempts - before).should be > 0
      app.bind_untrusted_hint?.should be_false
    end
  end

  it "compiles nothing for any row of an untrusted file, and says so on every shader row" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: false)
      before = app.bp_attempts
      %w[grain inkpool wobble].each do |name|
        app.bp_open!("divider", name)
        app.bind_preview_shader.should be_nil
        app.bp_preview_for("divider").should be_nil
        app.bind_untrusted_hint?.should be_true
      end
      app.bp_attempts.should eq(before)
    end
  end

  it "asks for nothing on the none row of a trusted file" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      app.bp_open!("divider", nil)
      before = app.bp_attempts
      app.bind_preview_shader.should be_nil
      app.bp_attempts.should eq(before)
    end
  end

  it "asks for nothing on a region no shader can paint yet" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      app.bp_open!("context.backlinks", "grain")
      before = app.bp_attempts
      app.bind_preview_shader.should be_nil
      app.bp_attempts.should eq(before)
    end
  end

  it "previews only the picked region, not another edge" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      app.bp_open!("divider", "grain")
      before = app.bp_attempts
      app.bp_preview_for("footer.rule").should be_nil
      app.bp_attempts.should eq(before)
    end
  end

  it "shows nothing outside the bind panel" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      app.bp_open!("divider", "grain")
      app.decorate_escape!
      before = app.bp_attempts
      app.bind_preview_shader.should be_nil
      app.bp_preview_for("divider").should be_nil
      app.bp_attempts.should eq(before)
    end
  end
end

# Plan 1857 PREVIEWCASCADE: a pick of a panel reaches that panel's border, by the nearest-first
# rule `EdgeBand.binding_for` has. A headless spec cannot build a program, so the witness is the
# one the examples above use: `ShaderCache#attempts` counts the requests for one. Each positive
# case is paired with a case that must ask for nothing.
# How many programs `bind_preview_for(edge)` asked for with `picked` open on `selected`.
private def asked(app : Burl::UI::App, picked : String, selected : String?, edge : String) : Int32
  app.bp_open!(picked, selected)
  before = app.bp_attempts
  app.bp_preview_for(edge)
  app.bp_attempts - before
end

describe "the bind panel's live preview on a panel's border (plan 1857 PREVIEWCASCADE)" do
  after_each { Burl::UI::ShaderFeature.unforce! }

  it "previews on the picked panel's border (positive control)" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      asked(app, "panel.help", "grain", "panel.help.border").should be > 0
    end
  end

  it "does not preview on another panel's border" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      asked(app, "panel.help", "grain", "panel.settings.border").should eq(0)
      asked(app, "panel.help", "grain", "panel.help_extra.border").should eq(0)
    end
  end

  it "previews every panel's border for a pick of `panel`, and no border outside panel" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      asked(app, "panel", "grain", "panel.help.border").should be > 0
      asked(app, "panel", "grain", "panel.settings.border").should be > 0
      asked(app, "panel", "grain", "body.author_card.border").should eq(0)
    end
  end

  it "asks for nothing on the none row of a trusted file" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: true)
      asked(app, "panel.help", nil, "panel.help.border").should eq(0)
    end
  end

  it "asks for nothing for an untrusted file" do
    with_preview_app do |app|
      Burl::UI::ShaderFeature.force!
      app.bp_adopt!(trusted: false)
      asked(app, "panel", "grain", "panel.help.border").should eq(0)
      asked(app, "panel.help", "grain", "panel.help.border").should eq(0)
    end
  end
end
