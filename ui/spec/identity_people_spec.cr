require "./spec_helper"
require "../src/burl_ui/*"
require "./support/write_causes"

# Plan 411, REVIEW 2187, slice TRUST-DIALOG: Other people in Settings >
# Identity, driven through the verbs the render scenarios use. This
# machine's key is a fresh ssh-keygen key with no passphrase in a throwaway
# HOME, so it signs from its file and no agent is needed. Helpers are
# prefixed `people_`, since every ui spec shares one binary.

class Burl::UI::App
  def people_run(step : String) : Nil
    run_script(step)
  end

  def people_state : {Bool, Bool, String?}
    {@trust_add_open, @trust_choose_open, @trust_remove_target}
  end

  def people_paste(text : String) : Nil
    @trust_paste_field.set(text)
  end
end

private def people_tool(name : String) : String
  Process.find_executable(name) || raise "#{name} is not on PATH; the people specs need OpenSSH's ssh-keygen"
end

private def with_people_app(&)
  dir = File.tempname("burl-people")
  Dir.mkdir_p(File.join(dir, ".ssh"), 0o700)
  key_path = File.join(dir, ".ssh", "burl_ed25519")
  Process.run(people_tool("ssh-keygen"), ["-q", "-t", "ed25519", "-N", "", "-C", "lenovo", "-f", key_path],
    env: {"HOME" => dir} of String => String?)
  public_key, _ = Burl::Identity::Trust.parse_key_line(File.read("#{key_path}.pub"))
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, "lenovo", key_path)
  saved = {"HOME" => ENV["HOME"]?, "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "SSH_AUTH_SOCK" => ENV["SSH_AUTH_SOCK"]?}
  saved_identity, saved_process = Burl::Attribution.identity, Burl::Attribution.process
  ENV["HOME"] = dir
  ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
  ENV.delete("SSH_AUTH_SOCK")
  store = Burl::Identity::Store.new(File.join(dir, "config"), nil)
  store.update! { |config| config.global = root }
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.people_run("identity-machines")
      yield app, db, root
    end
  ensure
    Burl::Attribution.identity, Burl::Attribution.process = saved_identity, saved_process
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    Burl::UI::PersonPairing.unforce!
    Burl::UI::TrustedShaders.unforce!
    FileUtils.rm_rf(dir)
  end
end

private def people_key_line(name : String) : String
  Burl::Identity::Trust.key_line(Burl::UI::App.scenario_person_key(name).raw_public_key, name)
end

private def people_fingerprint(name : String) : String
  Burl::Identity.fingerprint(Burl::UI::App.scenario_person_key(name).raw_public_key)
end

describe "Other people in Settings > Identity (plan 411, TRUST-DIALOG)" do
  # PAIR-PERSON turned pairing on: Add opens the P1 chooser, and its Paste
  # a key... opens the paste dialog. (The pairing screens themselves are
  # person_pair_app_spec.cr's.)
  it "opens the P1 chooser, and the paste dialog from it" do
    Burl::UI::PersonPairing::ENABLED.should be_true
    with_people_app do |app, _db, _root|
      app.people_add_label.should eq("Add a person...")
      app.people_run("identity-trust-add")
      app.people_state.should eq({false, true, nil})
      app.people_run("identity-trust-paste")
      app.people_state.should eq({true, false, nil})
    end
  end

  # T2 with nothing picked: the dialog starts on Verified.
  it "adds a pasted key at Verified when no level is picked" do
    with_people_app do |app, db, root|
      dana = people_fingerprint("dana-mbp")
      app.people_run("trust-paste:dana-mbp")
      app.trust_add_ready?.should be_true
      app.people_run("identity-trust-add-confirm")
      Burl::Identity::Trust.level_of(db.db, dana, root.fingerprint).should eq("verified")
      app.trust_people.map { |p| {p.name, p.level} }.should eq([{"dana-mbp", "verified"}])
    end
  end

  # T2 then T3: add dana-mbp as trusted (one click on Trusted), lower to
  # verified, raise again, remove. Each is one signed record, read back by
  # `Trust.level_of`.
  it "adds, lowers, raises and removes a person, each a signed record" do
    with_people_app do |app, db, root|
      dana = people_fingerprint("dana-mbp")
      app.people_run("trust-paste:dana-mbp")
      app.trust_add_name.should eq("dana-mbp")
      app.trust_add_ready?.should be_true
      app.people_run("identity-trust-level-trusted")
      app.people_run("identity-trust-add-confirm")
      app.people_state[0].should be_false
      Burl::Identity::Trust.level_of(db.db, dana, root.fingerprint).should eq("trusted")
      app.trust_people.map { |p| {p.name, p.level} }.should eq([{"dana-mbp", "trusted"}])

      app.people_run("trust-remove:0")
      app.trust_remove_person.try(&.name).should eq("dana-mbp")
      app.people_run("identity-trust-keep-verified")
      Burl::Identity::Trust.level_of(db.db, dana, root.fingerprint).should eq("verified")

      app.trust_raise!(dana)
      Burl::Identity::Trust.level_of(db.db, dana, root.fingerprint).should eq("trusted")
      app.people_run("trust-remove:0")
      app.people_run("identity-trust-remove-confirm")
      Burl::Identity::Trust.level_of(db.db, dana, root.fingerprint).should be_nil
      app.trust_people.should be_empty
    end
  end

  # T2 mark 5: the paste's refusals, as sentences, and Add stays greyed.
  it "says why a paste cannot be added, and keeps Add greyed" do
    with_people_app do |app, _db, root|
      app.people_run("identity-trust-add")
      app.people_run("identity-trust-paste")
      app.people_paste("hello")
      app.trust_paste_problem.should eq("That is not an ssh-ed25519 public key.")
      app.trust_add_ready?.should be_false
      app.people_paste(Burl::Identity::Trust.key_line(root.public_key, "lenovo"))
      app.trust_paste_problem.should eq("That key is this machine's.")
      app.trust_add_ready?.should be_false
      app.people_run("identity-trust-add-confirm")
      app.people_state[0].should be_true
    end
  end

  # T1 mark 2: an alias's box writes the alias level `guidance`, and
  # unticking writes `none`.
  it "ticks and unticks an agent's box as a signed record" do
    with_people_app do |app, db, root|
      store = Burl::Attribution.identity.not_nil!
      signer = db.db.using_connection do |conn|
        Burl::Identity::Alias.prepare!(conn, store, Burl::Attribution.file_of(conn), "burl-coordinator")
      end
      bot = signer.not_nil!.root.fingerprint
      app.people_run("alias-guidance:0")
      Burl::Identity::Trust.level_of(db.db, bot, root.fingerprint).should eq("guidance")
      app.alias_ticked?(bot).should be_true
      app.people_run("alias-guidance:0")
      Burl::Identity::Trust.level_of(db.db, bot, root.fingerprint).should be_nil
    end
  end

  # SHADER-TRUST (plan 411, REVIEW 2247) made the words true and turned
  # them on.
  it "says a trusted person's shaders run, now that SHADER-TRUST makes it so" do
    Burl::UI::TrustedShaders::ENABLED.should be_true
    with_people_app do |app, _db, _root|
      app.people_row_line("trusted").should eq("their guidance edits count as accepted; their shaders run")
    end
  end
end

# Plan 3242: what adding a person says when the record is not saved.
class Burl::UI::App
  def people_error : String?
    @identity_error
  end
end

describe "a person who cannot be written" do
  it "says the file is busy, under a held lock" do
    with_people_app do |app, db, root|
      app.people_run("trust-paste:dana-mbp")
      wc_holding_lock(db) { app.people_run("identity-trust-add-confirm") }
      app.people_error.should eq("Not saved: the file is busy. Press it again.")
      Burl::Identity::Trust.level_of(db.db, people_fingerprint("dana-mbp"), root.fingerprint).should be_nil
    end
  end

  it "says the file is busy, after a table from outside" do
    with_people_app do |app, db, root|
      app.people_run("trust-paste:dana-mbp")
      wc_add_unknown_table(db)
      app.people_run("identity-trust-add-confirm")
      app.people_error.should eq("Not saved: the file is busy. Press it again.")
      Burl::Identity::Trust.level_of(db.db, people_fingerprint("dana-mbp"), root.fingerprint).should be_nil
    end
  end
end
