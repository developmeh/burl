require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "burl-backend/burl/mcp/tools"

# Plan 1857 DECOR-STARTERS: installing one of burl's own starter shaders
# (`StarterShaders::ALL`) from the bind panel. Paul ruled the trust question
# on 2026-11-26 (1857, "item 1, follow-up"): no new grant. An install into a
# file with no shaders leaves it untrusted and the Enable banner shows; an
# install into a trusted file carries the trust, as an editor save does
# (ADR-0024 section 3, ruling m1).

class Burl::UI::App
  def si_trust_store : Burl::UI::ShaderTrust::Store
    @shader_trust
  end

  def si_seam=(seam : Proc(Symbol, Nil)) : Nil
    @authored_save_seam = seam
  end

  # The bind panel open on `region`, as `#decorate_pick_named!` leaves it.
  def si_open_bind!(region : String) : Nil
    @mode = Mode::Decorate
    decorate_pick_named!(region)
  end

  def si_mode : Mode
    @mode
  end

  def si_rows : Array(String?)
    @bind_rows
  end

  def si_starters : Array(String)
    @bind_starters
  end

  def si_selected : Int32
    @bind_selected
  end

  def si_select!(index : Int32) : Nil
    @bind_selected = index
  end

  # The y of a panel row slot's middle, for a click.
  def si_slot_y(slot : Int32) : Int32
    _, y, _, _ = bind_panel_bounds
    y + 56 + slot * BIND_ROW_H + BIND_ROW_H // 2
  end

  def si_panel_x : Int32
    x, _, _, _ = bind_panel_bounds
    x + 40
  end
end

private PEER = "#version 330\n// a peer's shader\n"

private def digest_of(*sources : String) : String
  Burl::UI::ShaderTrust.digest(sources.to_a.sort!).not_nil!
end

# An app over a file carrying `existing` shaders (name => source), the
# trust store and settings in a scratch directory. `trusted_at` seeds the
# store as a past "Enable shaders" would have; nil means never trusted.
private def with_starter_app(existing : Hash(String, String), trusted_at : String?, &)
  saved = {"BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "BURL_UI_SHADER_TRUST" => ENV["BURL_UI_SHADER_TRUST"]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    trust_path = File.join(dir, "shader_trust.json")
    ENV["BURL_UI_SHADER_TRUST"] = trust_path
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A note", "a line", format: "markdown")
        existing.each { |name, source| Burl::Shaders.new(db.db).create(name, source) }
        db.save
        key = Burl::UI::ShaderTrust.file_key(db.path)
        if digest = trusted_at
          store = Burl::UI::ShaderTrust::Store.new
          store.trust!(key, digest)
          store.save(trust_path)
        end
        yield Burl::UI::App.new(notes, db), db, notes, key, trust_path
      end
    ensure
      saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    end
  end
end

private DRIFT = Burl::UI::StarterShaders::ALL["drift"]

describe "installing a starter shader (plan 1857 DECOR-STARTERS)" do
  describe "common" do
    it "copies the starter into a file with no shaders, under its own name" do
      with_starter_app({} of String => String, nil) do |app, db, _notes, _key, _trust_path|
        app.install_starter!("drift").should be_true
        Burl::Shaders.new(db.db).find("drift").not_nil!.source.should eq(DRIFT)
      end
    end

    it "refuses a name that is not a starter, and writes nothing" do
      with_starter_app({} of String => String, nil) do |app, db, _notes, _key, _trust_path|
        app.install_starter!("not-a-starter").should be_false
        Burl::Shaders.new(db.db).count.should eq(0)
      end
    end

    it "leaves the file's own shader alone when the name is already taken" do
      with_starter_app({"drift" => PEER}, nil) do |app, db, _notes, _key, _trust_path|
        app.install_starter!("drift").should be_false
        Burl::Shaders.new(db.db).find("drift").not_nil!.source.should eq(PEER)
      end
    end

    it "carries the file's trust when the file was already trusted" do
      with_starter_app({"grain" => PEER}, digest_of(PEER)) do |app, _db, _notes, key, _trust_path|
        app.install_starter!("drift").should be_true
        app.si_trust_store.trusted?(key, digest_of(PEER, DRIFT)).should be_true
      end
    end

    it "does not trust a file whose existing shaders were never trusted (ruling m1)" do
      with_starter_app({"grain" => PEER}, nil) do |app, _db, _notes, key, _trust_path|
        app.install_starter!("drift").should be_true
        app.si_trust_store.trusted?(key, digest_of(PEER, DRIFT)).should be_false
      end
    end

    it "does not launder a peer's unanswered write into trust" do
      with_starter_app({"grain" => PEER}, digest_of(PEER)) do |app, db, notes, key, _trust_path|
        app.si_seam = ->(at : Symbol) {
          if at == :before_window
            args = JSON.parse({"name" => "inkpool", "source" => PEER + "// second\n"}.to_json)
            Burl::MCP::Tools.new(notes, db).call("burl_shader_set", args)
          end
          nil
        }
        app.install_starter!("drift")
        app.si_trust_store.trusted?(key, digest_of(PEER, PEER + "// second\n", DRIFT)).should be_false
      end
    end
  end

  # An install into a file with no shaders grants nothing (Paul, 2026-11-26).
  describe "an install into a file with no shaders grants nothing" do
    it "leaves the file untrusted, so the Enable banner shows" do
      with_starter_app({} of String => String, nil) do |app, _db, _notes, key, trust_path|
        app.install_starter!("drift").should be_true
        app.si_trust_store.trusted?(key, digest_of(DRIFT)).should be_false
        File.exists?(trust_path).should be_false
      end
    end
  end

  describe "the bind panel's starter rows" do
    it "offers drift in a file with no shaders, under the starters, after none" do
      with_starter_app({} of String => String, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("divider")
        app.si_mode.should eq(Burl::UI::App::Mode::DecorateBind)
        app.si_rows.should eq([nil] of String?)
        app.si_starters.should eq(["drift"])
        app.bind_has_shaders?.should be_false
        # The panel opens on the starter, as the approved frame draws it.
        app.bind_selected_starter.should eq("drift")
      end
    end

    it "offers no starter in a file that already has shaders, drift included" do
      with_starter_app({"drift" => PEER}, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("divider")
        app.si_starters.should be_empty
      end
    end

    it "selects a starter by a click on its row, and nothing by a click on the label" do
      with_starter_app({} of String => String, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("divider")
        x = app.si_panel_x
        # Slot 0 is none, slot 1 the label, slot 2 drift; it opens on drift.
        app.si_selected.should eq(1)
        app.handle_bind_click(x, app.si_slot_y(0))
        app.si_selected.should eq(0)
        app.handle_bind_click(x, app.si_slot_y(1))
        app.si_selected.should eq(0)
        app.handle_bind_click(x, app.si_slot_y(2))
        app.si_selected.should eq(1)
        app.bind_selected_starter.should eq("drift")
        # Past the list: nothing changes.
        app.handle_bind_click(x, app.si_slot_y(3))
        app.si_selected.should eq(1)
      end
    end

    it "offers no starter beside the shaders of a file that has some" do
      with_starter_app({"grain" => PEER}, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("divider")
        app.si_starters.should be_empty
        # none, grain, then '+ new shader' as before.
        app.si_select!(2)
        app.bind_new_row_selected?.should be_true
      end
    end

    it "copies the starter into the file and binds it on Bind, leaving the file untrusted" do
      with_starter_app({} of String => String, nil) do |app, db, _notes, key, _trust_path|
        app.si_open_bind!("divider")
        app.si_select!(1)
        app.bind_commit!
        Burl::Shaders.new(db.db).find("drift").not_nil!.source.should eq(DRIFT)
        Burl::Bindings.new(db.db).find("divider").not_nil!.shader.should eq("drift")
        app.si_mode.should eq(Burl::UI::App::Mode::Decorate)
        app.si_trust_store.trusted?(key, digest_of(DRIFT)).should be_false
        # Once it is in the file it is an ordinary shader and no starter.
        app.si_open_bind!("divider")
        app.si_starters.should be_empty
        app.si_rows.should eq([nil, "drift"] of String?)
      end
    end

    it "binds nothing when none is chosen, installs nothing, and the panel stays" do
      with_starter_app({} of String => String, nil) do |app, db, _notes, _key, _trust_path|
        app.si_open_bind!("divider")
        app.si_select!(0)
        app.bind_commit!
        app.si_mode.should eq(Burl::UI::App::Mode::DecorateBind)
        Burl::Shaders.new(db.db).count.should eq(0)
        Burl::Bindings.new(db.db).find("divider").should be_nil
      end
    end
  end

  # Plan 1857 G2b (Paul, REVIEW 2047 item 6): dusk-wash and cloud-meadow ship
  # beside drift, and each picker lists only the starters made for it.
  describe "the ground starters" do
    it "says each ground starter is for ground and nothing else" do
      {"dusk-wash", "cloud-meadow"}.each do |name|
        Burl::UI::ShaderPragmas.uses(Burl::UI::StarterShaders::ALL[name]).should eq(["ground"])
      end
    end

    it "offers a pane the two grounds and not drift, opening on dusk-wash" do
      with_starter_app({} of String => String, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("tree")
        app.si_starters.should eq(["dusk-wash", "cloud-meadow"])
        app.bind_selected_starter.should eq("dusk-wash")
      end
    end

    it "still offers an edge drift alone" do
      with_starter_app({} of String => String, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("divider")
        app.si_starters.should eq(["drift"])
      end
    end

    it "offers a floating panel all three, since it paints a border and a background" do
      with_starter_app({} of String => String, nil) do |app, _db, _notes, _key, _trust_path|
        app.si_open_bind!("panel.help")
        app.si_starters.should eq(["drift", "dusk-wash", "cloud-meadow"])
      end
    end

    it "copies cloud-meadow into the file and binds the tree on Bind, leaving the file untrusted" do
      with_starter_app({} of String => String, nil) do |app, db, _notes, key, _trust_path|
        meadow = Burl::UI::StarterShaders::ALL["cloud-meadow"]
        app.si_open_bind!("tree")
        # none, then dusk-wash, then cloud-meadow.
        app.si_select!(2)
        app.bind_selected_starter.should eq("cloud-meadow")
        app.bind_commit!
        Burl::Shaders.new(db.db).find("cloud-meadow").not_nil!.source.should eq(meadow)
        Burl::Bindings.new(db.db).find("tree").not_nil!.shader.should eq("cloud-meadow")
        app.si_trust_store.trusted?(key, digest_of(meadow)).should be_false
      end
    end
  end
end
