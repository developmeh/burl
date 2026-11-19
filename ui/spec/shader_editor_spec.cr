require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 186 slice 10 C4: the shader editor's state, headless. Nothing here
# compiles GLSL (no GL context in a spec): the editor's compiler is a
# seam, and each example hands it the outcome it means to test. The
# frames themselves are the render scenarios se-* (REVIEW 1506).

private alias SCL = Burl::UI::ShaderCompileLog

class Burl::UI::App
  def se_into_bind_panel!(region : String = "divider") : Nil
    @decorate_picked = region
    @mode = Mode::DecorateBind
    rebuild_bind_rows!
  end

  def se_select_row!(i : Int32) : Nil
    @bind_selected = i
  end

  def se_compiler=(proc : Proc(String, Burl::UI::ShaderCompileLog::Outcome)) : Nil
    @shader_compiler = proc
  end

  def se_type!(text : String) : Nil
    text.each_char { |c| type_char(c) }
  end

  def se_mode : Mode
    @mode
  end

  def se_seam=(seam : Proc(Symbol, Nil)) : Nil
    @authored_save_seam = seam
  end

  def se_set_source!(text : String) : Nil
    @shader_editor = RaylibWidgets::TextEditor.new(text)
  end

  def se_act(name : String) : Nil
    @actions[name].call
  end

  def se_caret : {Int32, Int32}
    {@shader_editor.cursor.row, @shader_editor.cursor.col}
  end

  def se_source_top : Int32
    @shader_source_top
  end

  def se_name_focus! : Nil
    @shader_name_focused = true
  end
end

private GRAIN = "#version 330\nvoid main() { }\n"

private def ok_outcome : SCL::Outcome
  SCL::Outcome.new(nil, [] of SCL::Error)
end

private def failed_outcome(*errors : {String, Int32?}) : SCL::Outcome
  SCL::Outcome.new(Burl::UI::ShaderFailure::Compile, errors.to_a.map { |(m, l)| SCL::Error.new(m, l) })
end

# An app over a file with one shader, `grain`, in the bind panel on
# `divider`, with settings, trust and the shader log in a scratch
# directory.
private def with_editor_app(&)
  keys = %w[BURL_UI_SETTINGS BURL_UI_SHADER_TRUST BURL_UI_SHADER_LOG]
  saved = keys.to_h { |k| {k, ENV[k]?} }
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_UI_SHADER_TRUST"] = File.join(dir, "shader_trust.json")
    ENV["BURL_UI_SHADER_LOG"] = File.join(dir, "shader-failures.log")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A note", "a line", format: "markdown")
        Burl::Shaders.new(db.db).create("grain", GRAIN)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.se_compiler = ->(_s : String) { ok_outcome }
        app.se_into_bind_panel!
        yield app, db, dir
      end
    ensure
      saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    end
  end
end

private def stored(db : Burl::Database, name : String) : String?
  Burl::Shaders.new(db.db).find(name).try(&.source)
end

describe "the shader editor (plan 186 slice 10, SE1-SE5)" do
  describe "opening it from the bind panel (SE1)" do
    it "opens Edit on the selected shader with its source, unedited" do
      with_editor_app do |app, _db, _dir|
        app.se_select_row!(1) # none, grain, then + new shader
        app.shader_edit_selected!
        app.se_mode.should eq(Burl::UI::App::Mode::ShaderEdit)
        app.shader_edit_dirty?.should be_false
        app.shader_edit_mode_line.should eq("editing grain - Ctrl+Enter compiles - Esc back to the list")
      end
    end

    it "opens nothing on \"none\"" do
      with_editor_app do |app, _db, _dir|
        app.se_select_row!(0)
        app.shader_edit_selected!
        app.se_mode.should eq(Burl::UI::App::Mode::DecorateBind)
      end
    end

    it "opens + new shader on the row after the shaders, as shader-1 (m4)" do
      with_editor_app do |app, _db, _dir|
        app.se_select_row!(2)
        app.bind_new_row_selected?.should be_true
        app.bind_selected_shader.should be_nil
        app.shader_edit_selected!
        app.se_mode.should eq(Burl::UI::App::Mode::ShaderEdit)
        app.shader_edit_mode_line.should start_with("editing shader-1 - ")
      end
    end

    it "opens + new shader on Enter, where Enter would otherwise bind" do
      with_editor_app do |app, db, _dir|
        app.se_select_row!(2)
        app.bind_commit!
        app.se_mode.should eq(Burl::UI::App::Mode::ShaderEdit)
        Burl::Bindings.new(db.db).find("divider").should be_nil
      end
    end

    it "names a new shader past any shader-N the file already has" do
      with_editor_app do |app, db, _dir|
        Burl::Shaders.new(db.db).create("shader-1", GRAIN)
        app.se_into_bind_panel!
        app.open_new_shader!
        app.shader_edit_mode_line.should start_with("editing shader-2 - ")
      end
    end
  end

  describe "saving (SE5; Paul's questions 4 and 5)" do
    it "writes an edit to the file and says it is saved" do
      with_editor_app do |app, db, _dir|
        app.open_shader_editor!("grain")
        app.se_type!("// x")
        app.save_shader_edit!
        stored(db, "grain").should eq("// x" + GRAIN)
        app.shader_edit_dirty?.should be_false
        app.shader_log_lines.first.text.should eq("Saved. Compiled and linked.")
      end
    end

    it "still saves a source that does not compile, and the log stays red" do
      with_editor_app do |app, db, _dir|
        app.se_compiler = ->(_s : String) { failed_outcome({"0:1(5): error: one", 1}, {"0:3(2): error: two", 3}) }
        app.open_shader_editor!("grain")
        app.se_type!("oops")
        app.save_shader_edit!
        stored(db, "grain").should eq("oops" + GRAIN)
        app.shader_log_lines.map(&.text).first(3).should eq(
          ["Saved. Did not compile - lines 1 and 3", "0:1(5): error: one", "0:3(2): error: two"])
      end
    end

    it "creates a new shader under the name typed for it" do
      with_editor_app do |app, db, _dir|
        app.open_new_shader!
        app.se_name_focus!
        app.se_type!("ink")
        app.save_shader_edit!
        stored(db, "ink").should eq(Burl::UI::App::SHADER_STARTER)
      end
    end

    it "refuses a new shader's name the file already has, and writes nothing (m4)" do
      with_editor_app do |app, db, _dir|
        app.open_new_shader!
        app.se_name_focus!
        app.se_type!("grain")
        app.save_shader_edit!
        stored(db, "grain").should eq(GRAIN)
        app.shader_log_lines.first.text.should eq("not saved: this file already has a shader named grain")
        app.se_mode.should eq(Burl::UI::App::Mode::ShaderEdit)
      end
    end
  end

  # burl-support2's break pass, F3: the name is checked inside the write.
  it "refuses a new shader whose name another writer took after the check, leaving theirs" do
    with_editor_app do |app, db, _dir|
      app.open_new_shader!
      app.se_name_focus!
      app.se_type!("ink")
      app.se_seam = ->(at : Symbol) { Burl::Shaders.new(db.db).create("ink", "theirs") if at == :before_window; nil }
      app.save_shader_edit!
      stored(db, "ink").should eq("theirs")
      app.shader_log_lines.first.text.should eq("not saved: this file already has a shader named ink")
    end
  end

  describe "the compile log (Paul: every error, each line marked)" do
    it "says it has not compiled until asked" do
      with_editor_app do |app, _db, _dir|
        app.open_shader_editor!("grain")
        app.shader_log_lines.first.text.should eq("Not compiled since you opened it. Ctrl+Enter compiles it;")
      end
    end

    it "names every error's line in its heading, and lists each error" do
      with_editor_app do |app, _db, _dir|
        app.se_compiler = ->(_s : String) { failed_outcome({"0:21(4): error: a", 21}, {"0:9(2): error: b", 9}, {"0:21(9): error: c", 21}) }
        app.open_shader_editor!("grain")
        app.compile_shader_edit!
        app.shader_log_lines.map(&.text).first(4).should eq(
          ["Did not compile - lines 9 and 21", "0:21(4): error: a", "0:9(2): error: b", "0:21(9): error: c"])
      end
    end

    it "says a link failure did not link, and names no line when none is given" do
      with_editor_app do |app, _db, _dir|
        app.se_compiler = ->(_s : String) do
          SCL::Outcome.new(Burl::UI::ShaderFailure::Link, [SCL::Error.new("error: fragment input mismatch", nil)])
        end
        app.open_shader_editor!("grain")
        app.compile_shader_edit!
        app.shader_log_lines.first.text.should eq("Did not link")
      end
    end

    it "writes a failure to the session's shader log, as the editor's" do
      with_editor_app do |app, _db, dir|
        app.se_compiler = ->(_s : String) { failed_outcome({"0:1(5): error: one", 1}) }
        app.open_shader_editor!("grain")
        app.compile_shader_edit!
        log = File.read(File.join(dir, "shader-failures.log"))
        log.should contain("grain")
        log.should contain("editor")
      end
    end
  end

  # burl-support2's break pass, F4: an edit moves the lines an error names.
  it "drops the marks and says so once the source is edited after a compile" do
    with_editor_app do |app, _db, _dir|
      app.se_compiler = ->(_s : String) { failed_outcome({"0:2(1): error: two", 2}) }
      app.open_shader_editor!("grain")
      app.compile_shader_edit!
      app.shader_marked_lines.should eq([2])
      app.se_set_source!("\n" + GRAIN) # a line added above the error
      app.shader_marked_lines.should be_empty
      app.shader_log_lines.first.text.should eq("Did not compile - edited since")
    end
  end

  # burl-support2's break pass, F2: the wheel over the source scrolls it.
  it "scrolls the source under the wheel, and stops at its top" do
    with_editor_app do |app, _db, _dir|
      app.open_shader_editor!("grain")
      app.se_set_source!("x\n" * 80)
      app.se_source_top.should eq(0) # the fixture fired: 81 lines, at the top
      sx, sy, _, _ = app.shader_source_rect
      app.update_shader_wheel(sx + 5, sy + 5, 1.0_f32)
      app.se_source_top.should eq(0)
      app.update_shader_wheel(sx + 5, sy + 5, -2.0_f32)
      app.se_source_top.should eq(6)
    end
  end

  # Plan 1501 slice 2c1 gates every editor-* verb on `#editor_has_keys?`;
  # the shader editor is one of the editors it answers for (merge-order
  # item, burl-coordinator, 2026-11-18).
  it "moves the source's caret on an editor motion, and not while the name field has the keys" do
    with_editor_app do |app, _db, _dir|
      app.open_new_shader!
      app.se_caret.should eq({0, 0})
      app.se_act("editor-right")
      app.se_caret.should eq({0, 1})
      app.se_name_focus!
      app.se_act("editor-right")
      app.se_caret.should eq({0, 1})
    end
  end

  # The editor's command keys are keymap rows; `shader-escape` is the
  # Escape row's action (plan 1501's pattern, agreed with burl-keys2).
  it "unwinds one layer per shader-escape: the name field, then the editor" do
    with_editor_app do |app, _db, _dir|
      app.open_new_shader!
      app.se_name_focus!
      app.se_act("shader-escape")
      app.se_mode.should eq(Burl::UI::App::Mode::ShaderEdit)
      app.se_act("shader-escape")
      app.se_mode.should eq(Burl::UI::App::Mode::DecorateBind)
    end
  end

  it "does nothing on shader-escape or shader-name-done outside the editor" do
    with_editor_app do |app, _db, _dir|
      app.se_act("shader-escape")
      app.se_act("shader-name-done")
      app.se_mode.should eq(Burl::UI::App::Mode::DecorateBind)
    end
  end

  it "goes back to the bind panel's list on Cancel, leaving the file as it was" do
    with_editor_app do |app, db, _dir|
      app.open_shader_editor!("grain")
      app.se_type!("oops")
      app.close_shader_editor!
      app.se_mode.should eq(Burl::UI::App::Mode::DecorateBind)
      stored(db, "grain").should eq(GRAIN)
    end
  end
end
