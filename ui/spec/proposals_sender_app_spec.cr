require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 280, MR-TRUST 2b (note 1067): naming a sender, trusting it and
# picking its policy in the proposal pane, to the frames Paul approved in
# REVIEW 2367, and a trusted sender's arrival as REVIEW 1045's
# trusted-policy frame shows it. Helpers are prefixed `psa_`, since every
# ui spec shares one binary.
class Burl::UI::App
  def psa_mode : Mode
    @mode
  end

  def psa_step(step : String) : Nil
    run_script_step(step)
  end

  def psa_press(key : Keys::Key) : Nil
    @key_input = KmStubInput.new([key], Keys::Mods::None)
    update_proposals
  end
end

private def psa_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  note = Burl::Notes.new(db.db).all.find! { |n| n.title == title }
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(note.id)[index].stable_id, text)
end

# Home with Alpha, a published copy that edits Alpha's first line, which
# home edited too, and the copy applied through the preview. When
# `policy` is given, home trusts the copy's sender with it first.
private def psa_arrived(policy : String? = nil, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo")
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      token = copy.db.query_one("SELECT copy_id FROM published_copies WHERE is_copy = 1", as: String)
      psa_set(copy, "Alpha", 0, "one, the copy's")
      copy.save
      copy.close
      psa_set(home, "Alpha", 0, "one, home's")
      if policy
        Burl::WriteTransaction.open(home.db) do |conn|
          Burl::Senders.record!(conn, token)
          Burl::Senders.trust!(conn, token)
          Burl::Senders.set_policy!(conn, token, policy)
        end
      end
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      yield app, home, token
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "Naming and trusting a sender in the proposal pane (MR-TRUST 2b, REVIEW 2367)" do
  it "tags a sender's first arrival as new and not trusted" do
    psa_arrived do |app, _home, token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      app.proposal_sender(entry).should eq("copy #{token[0, 4]}")
      app.proposal_trust_tag(entry).should eq("new sender · not trusted")
      app.proposal_list_sub(entry).should eq("not trusted · 1 waiting")
    end
  end

  it "names the sender with Name... and Enter, and the name shows in the pane and the footer" do
    psa_arrived do |app, home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-name")
      app.proposal_naming?.should be_true
      app.psa_step("type:my laptop")
      app.psa_press(Burl::UI::Keys::Key.parse("Enter"))
      app.proposal_naming?.should be_false
      app.proposal_sender(app.selected_proposal.not_nil!).should eq("my laptop")
      Burl::Senders.alias_of(home.db, token).should eq("my laptop")
      app.footer_file_details.should contain("my laptop: 0 changes applied, 1 waits for you")
    end
  end

  it "steps out of the name box, then out of the settings, before Escape closes the pane" do
    psa_arrived do |app, home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-name")
      app.psa_step("type:not kept")
      app.psa_press(Burl::UI::Keys::Key.parse("Escape"))
      app.proposal_naming?.should be_false
      app.psa_mode.should eq(Burl::UI::App::Mode::Proposals)
      Burl::Senders.alias_of(home.db, token).should be_nil
      app.psa_step("proposal-trust")
      app.psa_press(Burl::UI::Keys::Key.parse("Escape"))
      app.proposal_settings.should be_nil
      app.psa_mode.should eq(Burl::UI::App::Mode::Proposals)
      app.psa_press(Burl::UI::Keys::Key.parse("Escape"))
      app.psa_mode.should eq(Burl::UI::App::Mode::Tree)
    end
  end

  it "offers only Guarded until the sender is trusted, and saves trust and Sender wins" do
    psa_arrived do |app, home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      app.psa_step("proposal-settings-sender-wins")
      app.psa_step("proposal-settings-mark-primary")
      app.proposal_settings.should eq({token, false, "guarded", false})
      app.psa_step("proposal-settings-trust")
      app.psa_step("proposal-settings-sender-wins")
      app.proposal_settings.should eq({token, true, "sender_wins", false})
      app.psa_step("proposal-settings-save")
      app.proposal_settings.should be_nil
      sender = Burl::Senders.find(home.db, token[0, 8])
      {sender.trusted, sender.policy, sender.primary}.should eq({true, "sender_wins", false})
      entry = app.selected_proposal.not_nil!
      app.proposal_trust_tag(entry).should eq("trusted · policy: sender wins")
      # Saved from the next arrival on: the item already waiting waits.
      app.proposal_list_sub(entry).should eq("trusted · 1 waiting")
    end
  end

  it "takes trust back by unticking it, which puts the policy back to Guarded" do
    psa_arrived("home_wins") do |app, home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      app.proposal_settings.should eq({token, true, "home_wins", false})
      app.psa_step("proposal-settings-trust")
      app.proposal_settings.should eq({token, false, "guarded", false})
      app.psa_step("proposal-settings-save")
      sender = Burl::Senders.find(home.db, token[0, 8])
      {sender.trusted, sender.policy}.should eq({false, "guarded"})
    end
  end
end

describe "A trusted sender's arrival in the pane (MR-TRUST 2b, REVIEW 1045's trusted-policy frame)" do
  it "lists what the policy decided under DECIDED BY YOUR POLICY, with what it took" do
    psa_arrived("sender_wins") do |app, _home, _token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      entry.state.should eq("accepted")
      app.proposal_trust_tag(entry).should eq("trusted · policy: sender wins")
      app.proposal_decided_heading.should eq("DECIDED BY YOUR POLICY")
      app.proposal_decided.map { |d| app.proposal_decided_line(d) }.should eq(["took theirs (sender wins): one, the copy's"])
      app.proposal_policy_finished?(entry).should be_true
    end
  end

  it "says DECIDED, and shows the clean-changes box, once a person has answered too" do
    psa_arrived do |app, home, token|
      Burl::WriteTransaction.open(home.db) do |conn|
        Burl::Senders.trust!(conn, token)
        Burl::Senders.set_policy!(conn, token, "sender_wins")
      end
      app.psa_step("open-proposals")
      app.proposal_answer!(app.proposal_waiting.first.id, Burl::Conflicts::Resolution::Mine)
      entry = app.selected_proposal.not_nil!
      app.proposal_decided_heading.should eq("DECIDED")
      app.proposal_policy_finished?(entry).should be_false
    end
  end
end
