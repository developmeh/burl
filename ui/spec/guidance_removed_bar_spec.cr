require "./spec_helper"
require "../src/burl_ui/*"

# Plan 2542, TRUSTFIX-T3 (Paul, REVIEW 2561): a note whose guidance was
# removed keeps its mark, and the bar and the box say so, until this
# machine accepts the removal.

class Burl::UI::App
  def grb_frame! : Nil
    refresh_from_database!
  end

  def grb_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  # A row under a collapsed parent: `select_item` leaves those alone.
  def grb_reveal!(id : Int64) : Nil
    @tree.reveal(id)
  end

  def grb_guided : Set(Int64)
    @guided_notes
  end

  def grb_unaccepted : Set(Int64)
    @unaccepted_notes
  end

  def grb_mode : Mode
    @mode
  end

  def grb_row_texts : Array(String)
    guidance_reading_rows.map(&.spans.map(&.text).join)
  end

  def grb_rows_struck? : Bool
    guidance_reading_rows.all?(&.spans.all?(&.strike))
  end
end

private GRB_SENTENCE = %( removed "Guided"'s guidance. This machine has not accepted it.)

# A notebook whose note "Guided" had guidance in force here by a press,
# then lost it, with "Under" beneath it.
private def with_grb_removed(accepted : Bool = true, lost : Bool = false, author : String? = nil, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guided = notes.create(nil, "Guided", "body", format: "markdown")
        under = notes.create(guided.id, "Under", "body", format: "markdown")
        guidance = Burl::Guidance.new(db.db)
        guidance.set(guided.id, ["Lanes never push."])
        guidance.accept!(guided.id) if accepted
        guidance.set(guided.id, [] of String)
        if author
          # An unsigned row saying who removed it, as any writer to the file can leave.
          removed = Burl::Merkle.bin(Burl::GuidanceWrites::REMOVED)
          db.db.exec("DELETE FROM guidance_writes WHERE note_stable_id = ?", guided.stable_id)
          db.db.exec(<<-SQL, guided.stable_id, removed, author) unless author.empty?
            INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host) VALUES (?, ?, ?, 'ui', 'elsewhere')
            SQL
        end
        if lost
          # The press names a text this file does not hold.
          # Signed as a press is, or it would be no press at all.
          notebook = db.db.query_one("SELECT id FROM notebook_identity", as: String)
          lost_hash, at = Bytes.new(32, 0xaa_u8), Burl::AcceptSignature.now
          counter = db.db.query_one("SELECT at_counter FROM guidance_acceptance WHERE note_stable_id = ?", guided.stable_id, as: Int64?)
          claim = Burl::Guidance.press_claim(notebook, guided.stable_id, lost_hash, counter, Burl::DeviceId.current, at)
          db.db.exec("UPDATE guidance_acceptance SET guidance_hash = ?, accepted_at = ?, signature = ? WHERE note_stable_id = ?",
            lost_hash, at, Burl::AcceptSignature.sign(claim), guided.stable_id)
        end
        db.save
        app = Burl::UI::App.new(notes, db)
        app.grb_select!(guided.id)
        2.times { app.grb_frame! }
        yield app, db, guided, under
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the bar and the box for removed guidance (plan 2542, REVIEW 2561)" do
  it "keeps the note's unaccepted mark while the removal waits" do
    with_grb_removed do |app, _db, guided, under|
      app.grb_guided.should eq(Set{guided.id})
      app.grb_unaccepted.should eq(Set{guided.id})
      app.grb_reveal!(under.id)
      2.times { app.grb_frame! }
      app.guidance_ancestors.should eq([{guided.id, "Guided", false}])
    end
  end

  it "says who removed it, and offers Show to accept before the box is open" do
    with_grb_removed do |app|
      app.guidance_offer_visible?.should be_true
      app.guidance_offer_message.should end_with(GRB_SENTENCE)
      app.guidance_offer_message.should_not start_with(" ")
      app.guidance_offer_buttons.map { |b| {b.label, b.action} }.should eq([
        {"Show to accept", "show-guidance-box"}, {"Not now", "dismiss-guidance-offer"},
      ])
    end
  end

  # An unsigned name is a claim, shown to a person as a machine's name is
  # (GUIDENAME): cut to its cap, with nothing that breaks or reorders the line.
  it "draws an unsigned remover's name cut and cleaned, as a machine's name is" do
    claimed = "Dana\u202E\nOwner " + "x" * 200
    with_grb_removed(author: claimed) do |app|
      shown = Burl::Identity::Link.display_name(claimed)
      shown.size.should eq(Burl::Identity::Link::NAME_MAX)
      app.guidance_offer_message.should eq(shown + GRB_SENTENCE)
      app.guidance_offer_message.includes?("\n").should be_false
      app.guidance_offer_message.includes?("\u202E").should be_false
    end
  end

  it "says Someone when no row records who removed it" do
    with_grb_removed(author: "") do |app|
      app.guidance_offer_message.should eq("Someone" + GRB_SENTENCE)
    end
  end

  it "shows what goes, struck through, under GUIDANCE - removed, and offers Accept removal" do
    with_grb_removed do |app|
      app.show_guidance_box!
      app.guidance_header_text.should eq("GUIDANCE - removed")
      app.grb_row_texts.should eq(["Lanes never push."])
      app.grb_rows_struck?.should be_true
      app.guidance_offer_buttons.map { |b| {b.label, b.action} }.should eq([
        {"Accept removal", "accept-guidance"}, {"Not now", "dismiss-guidance-offer"},
      ])
    end
  end

  it "opens no editor on the box while the removal waits" do
    with_grb_removed do |app, db, guided|
      app.show_guidance_box!
      app.enter_guidance_editor!
      app.grb_mode.should eq(Burl::UI::App::Mode::Tree)
      Burl::Guidance.new(db.db).removal_waiting?(guided.stable_id).should be_true
    end
  end

  it "removes the mark, the bar and the struck text on Accept removal" do
    with_grb_removed do |app, db, guided|
      app.show_guidance_box!
      app.accept_guidance!
      app.grb_guided.should be_empty
      app.grb_unaccepted.should be_empty
      app.guidance_offer_visible?.should be_false
      app.guidance_header_text.should eq("GUIDANCE")
      app.grb_row_texts.should eq(["(none of its own)"])
      app.grb_rows_struck?.should be_false
      Burl::Guidance.new(db.db).removal_waiting?(guided.stable_id).should be_false
      app.enter_guidance_editor!
      app.grb_mode.should eq(Burl::UI::App::Mode::EditGuidance)
    end
  end

  it "keeps the bar down after Not now, and the mark up" do
    with_grb_removed do |app, _db, guided|
      app.dismiss_guidance_offer!
      app.guidance_offer_visible?.should be_false
      app.grb_unaccepted.should eq(Set{guided.id})
    end
  end

  it "shows no bar, no mark and no struck text for guidance that was never in force here" do
    with_grb_removed(accepted: false) do |app|
      app.grb_guided.should be_empty
      app.guidance_offer_visible?.should be_false
      app.show_guidance_box!
      app.guidance_header_text.should eq("GUIDANCE")
      app.grb_row_texts.should eq(["(none of its own)"])
    end
  end

  it "draws the heading alone when this file no longer holds the text" do
    with_grb_removed(lost: true) do |app|
      app.show_guidance_box!
      app.guidance_header_text.should eq("GUIDANCE - removed")
      app.grb_row_texts.should be_empty
      app.guidance_offer_buttons.first.label.should eq("Accept removal")
    end
  end
end
