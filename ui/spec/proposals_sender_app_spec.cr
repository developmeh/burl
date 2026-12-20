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

# The Mac: an ssh-agent of its own holding one root key, as a machine with
# identity on has. It signs the copy, so the copy's sender is its key.
private class PsaMachine
  getter agent : IdentityAppSpecAgent
  getter root : Burl::Identity::Root
  getter store : Burl::Identity::Store

  def initialize
    @agent = IdentityAppSpecAgent.new
    path = File.join(@agent.dir, ".ssh", "mac_ed25519")
    @agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "pauls-mbp", "-f", path])
    @agent.ssh("ssh-add", [path])
    @root = Burl::Identity::Root.from_pub("#{path}.pub", "pauls-mbp").not_nil!
    @store = Burl::Identity::Store.new(File.join(@agent.dir, "config"), @agent.socket)
    root = @root
    @store.update! { |config| config.global = root }
  end

  # Signs `copy`'s live root as the Mac.
  def sign(copy : Burl::Database) : Nil
    saved = Burl::Attribution.identity
    saved_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
    Burl::Attribution.identity = @store
    ENV[Burl::Attribution::HOST_ENV_VAR] = "pauls-mbp"
    begin
      Burl::Identity::RootSign.sign_live!(copy).should be_true
    ensure
      Burl::Attribution.identity = saved
      saved_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = saved_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
    end
  end

  def close : Nil
    @agent.close
  end
end

# Home with Alpha, a published copy that edits Alpha's first line, which
# home edited too, and the copy applied through the preview. With
# `signed`, the Mac signs the copy, so its sender is the Mac's key; else
# the sender is the copy's id. When `policy` is given, home trusts a
# signed sender with it first; for a copy, `policy` is written into its
# row as a file made before a copy could only be Guarded holds it.
private def psa_arrived(policy : String? = nil, signed : Bool = false, again : Bool = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  mac = signed ? PsaMachine.new : nil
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
      if mac
        mac.sign(copy)
        copy.save
        token = mac.root.fingerprint
      end
      copy.close
      psa_set(home, "Alpha", 0, "one, home's")
      if policy && mac
        Burl::WriteTransaction.open(home.db) do |conn|
          Burl::Senders.record!(conn, token)
          Burl::Senders.trust!(conn, token)
          Burl::Senders.set_policy!(conn, token, policy)
        end
      elsif policy
        home.db.exec "INSERT INTO senders (token, trusted, policy, is_primary) VALUES (?, 1, ?, ?)",
          token, policy, policy == "primary" ? 1 : 0
      end
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      # `again`: a second copy arrives the same way, signed by the Mac too.
      if again
        second_path = File.join(dir, "second.burl")
        home.publish_copy_to(second_path)
        second = Burl::Database.open(second_path)
        psa_set(second, "Alpha", 1, "two, the copy's")
        second.save
        mac.try(&.sign(second))
        second.save
        second.close
        psa_set(home, "Alpha", 1, "two, home's")
        home.save
        app.preview_copy!(second_path)
        app.apply_merge_preview!
      end
      yield app, home, token
    end
  ensure
    mac.try(&.close)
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
    psa_arrived(signed: true) do |app, home, token|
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
    psa_arrived("home_wins", signed: true) do |app, home, token|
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
    psa_arrived("sender_wins", signed: true) do |app, _home, _token|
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
    psa_arrived(signed: true) do |app, home, token|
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

describe "A sender named by a copy's id in the pane (REVIEW 2566)" do
  it "grays Trust this sender, the deciding policies and the primary mark, and Save keeps it Guarded" do
    psa_arrived do |app, home, token|
      app.psa_step("open-proposals")
      app.proposal_key_named?(token).should be_false
      app.psa_step("proposal-trust")
      app.proposal_settings.should eq({token, false, "guarded", false})
      app.psa_step("proposal-settings-trust")
      app.psa_step("proposal-settings-sender-wins")
      app.psa_step("proposal-settings-mark-primary")
      app.proposal_settings.should eq({token, false, "guarded", false})
      app.psa_step("proposal-settings-save")
      app.proposal_notice.should be_nil
      sender = Burl::Senders.find(home.db, token[0, 8])
      {sender.trusted, sender.policy, sender.primary}.should eq({false, "guarded", false})
      app.proposal_stale_policy(token).should be_nil
    end
  end

  it "reads a copy whose row holds Sender wins as not trusted and guarded, and its item waits" do
    psa_arrived("sender_wins") do |app, _home, token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      entry.state.should_not eq("accepted")
      app.proposal_waiting.size.should eq(1)
      app.proposal_trusted?(entry).should be_false
      app.proposal_trust_tag(entry).should eq("not trusted · policy: guarded")
      app.proposal_list_sub(entry).should eq("not trusted · 1 waiting")
      app.proposal_stale_policy(token).should eq("Sender wins")
      app.psa_step("proposal-trust")
      app.proposal_settings.should eq({token, false, "guarded", false})
    end
  end

  it "keeps a key-named sender's trust and policy as its row holds them" do
    psa_arrived(signed: true) do |app, _home, token|
      app.psa_step("open-proposals")
      app.proposal_key_named?(token).should be_true
      app.proposal_stale_policy(token).should be_nil
    end
  end
end

# Plan 2542, SENDERNAME (REVIEW 2708, DESIGN 2715): a sender named by a
# machine's key shows its own name with a mark until a person names it,
# and its key's five words, in the header, the settings and the footer.
# The list row shows the name alone.
describe "A key-named sender's name and words in the proposal pane (SENDERNAME, REVIEW 2708)" do
  it "marks the key's own name in the title, and says its words where the short fingerprint was" do
    psa_arrived(signed: true) do |app, _home, token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      words = Burl::Identity::Words.for(token).not_nil!
      app.proposal_sender(entry).should eq("pauls-mbp")
      app.proposal_sender_title(entry).should eq("pauls-mbp (name not checked)")
      app.proposal_header_sub(entry).should start_with("its words: #{words} · arrived ")
      app.proposal_header_sub(entry).should contain(" · was copy ")
      app.proposal_header_sub(entry).should_not contain("signed by")
      app.proposal_list_sub(entry).should eq("not trusted · 1 waiting")
    end
  end

  it "marks the name and says the words in the sender's settings, with the line about checking them" do
    psa_arrived(signed: true) do |app, _home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      entry = app.selected_proposal.not_nil!
      words = Burl::Identity::Words.for(token).not_nil!
      app.proposal_settings_sub(entry).should eq("its words: #{words} · not named · 1 arrival")
      app.proposal_trust_notes(token).should eq(["Its policy can then settle contested items when its copies arrive.",
                                                 "Check its words on that computer's screen before you trust it."])
    end
  end

  it "marks the name in the footer" do
    psa_arrived(signed: true) do |app, _home, _token|
      app.footer_file_details.should contain("pauls-mbp (name not checked): 0 changes applied, 1 waits for you")
    end
  end

  it "drops the mark once a person names the sender, and keeps the words" do
    psa_arrived(signed: true) do |app, home, token|
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.name!(conn, token, "studio laptop") }
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      entry = app.selected_proposal.not_nil!
      words = Burl::Identity::Words.for(token).not_nil!
      app.proposal_sender_title(entry).should eq("studio laptop")
      app.proposal_header_sub(entry).should start_with("its words: #{words} · ")
      app.proposal_settings_sub(entry).should eq("its words: #{words} · named by you · 1 arrival")
    end
  end

  it "keeps the mark on a sender a person trusts and has not named" do
    psa_arrived(policy: "sender_wins", signed: true) do |app, _home, _token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      app.proposal_sender_title(entry).should eq("pauls-mbp (name not checked)")
      app.proposal_trust_tag(entry).should start_with("trusted · policy: ")
    end
  end

  it "shows a copy's id as today: no mark, no words, and the line that only a key can be trusted" do
    psa_arrived do |app, _home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      entry = app.selected_proposal.not_nil!
      app.proposal_sender_title(entry).should eq("copy #{token[0, 4]}")
      app.proposal_header_sub(entry).should_not contain("its words")
      app.proposal_settings_sub(entry).should eq("not named · 1 arrival")
      app.proposal_trust_notes(token).should eq(["Only a sender named by a machine's key can be trusted."])
    end
  end

  it "counts a key's arrivals in the settings: two copies it signed read 2 arrivals" do
    psa_arrived(signed: true, again: true) do |app, _home, token|
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      words = Burl::Identity::Words.for(token).not_nil!
      app.proposal_settings_sub(app.selected_proposal.not_nil!).should eq("its words: #{words} · not named · 2 arrivals")
    end
  end

  it "says a named copy's id under its name in the settings" do
    psa_arrived do |app, home, token|
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.name!(conn, token, "trip laptop") }
      app.psa_step("open-proposals")
      app.psa_step("proposal-trust")
      app.proposal_settings_sub(app.selected_proposal.not_nil!).should eq("copy #{token[0, 4]} · 1 arrival")
    end
  end
end

# Text as wide as its characters, six pixels each: the examples below read
# where the header puts its tag, and no font is loaded in a spec.
private def psa_measure(text : String) : Int32
  text.size * 6
end

# Whether two rectangles, each {x, y, w, h}, share any pixel.
private def psa_meet?(a : Tuple(Int32, Int32, Int32, Int32), b : Tuple(Int32, Int32, Int32, Int32)) : Bool
  a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]
end

# The detail column of a 1000 pixel window, as `draw_proposals` hands it
# to the header: left edge, top, width.
PSA_HEADER = {576, 31, 414}

describe "The header's tag beside a title of any length (SENDERNAME, REVIEW 2708)" do
  it "draws the tag on a line of its own, under the words, when the title leaves it no room before Name..." do
    psa_arrived(signed: true) do |app, _home, _token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      x, y, w = PSA_HEADER
      place = app.proposal_tag_place(entry, x, y, w, false) { |text, _, _| psa_measure(text) }
      tag = {place.x, place.y, place.w, Burl::UI::App::PROPOSAL_SMALL}
      name, trust = app.proposal_sender_button_bounds(x, y, w)
      psa_meet?(tag, name).should be_false
      psa_meet?(tag, trust).should be_false
      {place.x, place.y}.should eq({x, y + 35})
      # The rows under the header start one line lower.
      place.bottom.should eq(y + 54)
    end
  end

  it "keeps the tag on the title's line, and the rows under it where they were, when the title is short" do
    psa_arrived(signed: true) do |app, home, token|
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.name!(conn, token, "studio laptop") }
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      x, y, w = PSA_HEADER
      place = app.proposal_tag_place(entry, x, y, w, false) { |text, _, _| psa_measure(text) }
      tag = {place.x, place.y, place.w, Burl::UI::App::PROPOSAL_SMALL}
      name, trust = app.proposal_sender_button_bounds(x, y, w)
      psa_meet?(tag, name).should be_false
      psa_meet?(tag, trust).should be_false
      place.x.should eq(x + psa_measure("From studio laptop") + 14)
      place.y.should eq(y + 2)
      place.bottom.should eq(y + 38)
    end
  end

  it "gives a closed arrival's tag the whole line, since it draws no buttons" do
    psa_arrived(signed: true) do |app, _home, _token|
      app.psa_step("open-proposals")
      entry = app.selected_proposal.not_nil!
      x, y, w = PSA_HEADER
      place = app.proposal_tag_place(entry, x, y, w, true) { |text, _, _| psa_measure(text) }
      place.y.should eq(y + 2)
      place.bottom.should eq(y + 38)
    end
  end
end
