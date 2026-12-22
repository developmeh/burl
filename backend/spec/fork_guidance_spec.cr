require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/serve"

# Guidance that waits to be accepted no longer stops a phone's sync (note
# 2912, GUIDANCESYNC; Paul, 2026-12-22: "this shouldn't block sync"). The
# copy a served route makes carries the text last in force at home, or one
# line saying that home's guidance is missing. A fork a person makes is
# still refused, because they can tick the box off.

private SERVED = Burl::Fork::SERVED_CHOICES

# Home: Rules > Plan > Plan child. Rules and Plan carry accepted guidance.
private def with_ruled_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    rules = notes.create(nil, "Rules")
    plan = notes.create(rules.id, "Plan", body: "plan line")
    notes.create(plan.id, "Plan child", body: "child line")
    guidance = Burl::Guidance.new(home.db)
    guidance.set(rules.id, ["never push"])
    guidance.set(plan.id, ["plan rule"])
    [rules, plan].each { |n| guidance.accept!(n.id) }
    home.save
    with_scratch_path(".fork") { |path| yield home, guidance, rules, plan, path }
  end
end

private def opened(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Guidance.new(db.db), Burl::Notes.new(db.db).all.find! { |n| n.title == "Plan" }
  ensure
    db.save
    db.close
  end
end

# Edits Plan's body in the copy at `path`, with whatever else the block
# does there, and drains it home. The body says the drain ran.
private def drain_edited(home : Burl::Database, plan : Burl::Note, path : String, said : String = "edited in the copy", &) : Nil
  opened(path) do |copy, _, top|
    yield copy
    Burl::Notes.new(copy.db).set_body(top.id, "plan line, #{said}")
  end
  home.import_from!(path)
  Burl::Notes.new(home.db).find(plan.id).not_nil!.body.should eq("plan line, #{said}")
end

private def withheld_line : String
  Burl::Fork.withheld_line(Burl::Attribution.host)
end

describe "Burl::Fork for a phone, while home's guidance waits" do
  it "carries the text last in force, and a fork a person makes is still refused" do
    with_ruled_home do |home, guidance, rules, plan, path|
      guidance.set(rules.id, ["push freely"])
      expect_raises(Burl::Fork::Error, /cannot be carried/) { Burl::Fork.write!(home, plan.id, path) }
      made = Burl::Fork.write!(home, plan.id, path, SERVED)
      made.guidance.should eq("last accepted")
      opened(path) do |_, copied, top|
        copied.text(top.id).should eq("never push\n\nplan rule")
        # Nobody has accepted it on the machine that reads the copy.
        copied.cascade(top.id).complete?.should be_false
      end
    end
  end

  it "carries what it always did when nothing waits" do
    with_ruled_home do |home, guidance, _, plan, path|
      made = Burl::Fork.write!(home, plan.id, path, SERVED)
      made.guidance.should eq("current")
      opened(path) { |_, copied, top| copied.text(top.id).should eq(guidance.cascade(plan.id).text) }
    end
  end

  it "carries one line that says what is missing when a level was never accepted, and no other" do
    with_ruled_home do |home, guidance, rules, plan, path|
      guidance.unaccept!(rules.id)
      Burl::Fork.write!(home, plan.id, path, SERVED).guidance.should eq("withheld")
      opened(path) do |copy, copied, top|
        copied.text(top.id).should eq(withheld_line)
        # Every burl, old or new, reads this copy as not complete.
        cascade = copied.cascade(top.id)
        cascade.complete?.should be_false
        cascade.text.should be_nil
        child = Burl::Notes.new(copy.db).all.find! { |n| n.title == "Plan child" }
        copied.cascade(child.id).complete?.should be_false
        expect_raises(Burl::ReadOnly::FromHomeRefused) { copied.set(top.id, ["none"]) }
      end
    end
  end

  it "says it in the words that were approved" do
    Burl::Fork.withheld_line("nixos").should eq(
      "Guidance from nixos was not sent with this copy, because no accepted version of it was found there. " \
      "Accept it in burl on nixos, then sync again.")
  end

  # An older burl does not know the pin and lets the line be edited.
  it "never brings that line home, even accepted or edited in the copy" do
    with_ruled_home do |home, guidance, rules, plan, path|
      guidance.unaccept!(rules.id)
      Burl::Fork.write!(home, plan.id, path, SERVED)
      home.save
      opened(path) do |copy, copied, top|
        copied.accept!(top.id)
        copy.db.exec("UPDATE guidance_blocks SET text = text || ' Edited.' WHERE note_id = ?", top.id)
        copy.merkle.rebuild!
        Burl::Notes.new(copy.db).set_body(top.id, "plan line, edited in the copy")
      end
      home.import_from!(path)
      Burl::Notes.new(home.db).find(plan.id).not_nil!.body.should eq("plan line, edited in the copy") # the drain ran
      guidance.text(plan.id).should eq("plan rule")
      guidance.text(rules.id).should eq("never push")
      Burl::Conflicts.pending(home).should be_empty
      home.db.scalar("SELECT count(*) FROM guidance_blocks WHERE text LIKE '%was not sent%'").should eq(0)
    end
  end
end

describe "Burl::Fork for a phone, while guidance is turned off at home" do
  it "carries the text and the switch, so the copy says it is there and off" do
    with_ruled_home do |home, _, _, plan, path|
      Burl::FileSettings.new(home.db, home.merkle).set!("guidance_enable", "false")
      Burl::Fork.write!(home, plan.id, path, SERVED).guidance.should eq("off")
      opened(path) do |_, copied, top|
        copied.text(top.id).should eq("never push\n\nplan rule")
        copied.guidance_enabled?.should be_false
        copied.cascade(top.id).blocked.not_nil!.kind.disabled?.should be_true
      end
    end
  end

  it "carries the switch and the line when the text is missing too" do
    with_ruled_home do |home, guidance, rules, plan, path|
      guidance.unaccept!(rules.id)
      Burl::FileSettings.new(home.db, home.merkle).set!("guidance_enable", "false")
      Burl::Fork.write!(home, plan.id, path, SERVED).guidance.should eq("withheld")
      opened(path) do |_, copied, top|
        copied.text(top.id).should eq(withheld_line)
        copied.guidance_enabled?.should be_false
      end
    end
  end

  # The switch stays home's (burl-coordinator, 2026-12-22): a drain from a
  # fork never moves it, whichever way it differs. {what, home's switch when
  # the fork is made, what home sets it to after, what the copy sets it to}.
  {
    {"leaves home's switch off when the copy was not touched", "false", nil, nil},
    {"leaves home's switch on when home turned it on after the fork", "false", "true", nil},
    {"leaves home's switch off when home turned it off after the fork", nil, "false", nil},
    {"does not turn guidance off at home when the copy turned it off", nil, nil, "false"},
    {"does not turn guidance on at home when the copy turned it on", "false", nil, "true"},
  }.each do |(what, made, after, in_copy)|
    it what do
      with_ruled_home do |home, guidance, _, plan, path|
        settings = Burl::FileSettings.new(home.db, home.merkle)
        settings.set!("guidance_enable", made) if made
        Burl::Fork.write!(home, plan.id, path, SERVED)
        settings.set!("guidance_enable", after) if after
        before = settings.get("guidance_enable")
        home.save
        drain_edited(home, plan, path) { |copy| Burl::FileSettings.new(copy.db, copy.merkle).set!("guidance_enable", in_copy) if in_copy }
        settings.get("guidance_enable").should eq(before)
        guidance.guidance_enabled?.should eq(before != "false")
      end
    end
  end

  # Home knows the fork by the tree it wrote, so nothing done to the copy
  # makes it read as a Save As copy, at the first drain or a later one.
  it "still does not when the copy no longer says it is a fork" do
    with_ruled_home do |home, guidance, _, plan, path|
      Burl::Fork.write!(home, plan.id, path, SERVED)
      home.save
      drain_edited(home, plan, path, "first") do |copy|
        copy.db.exec("DELETE FROM file_settings WHERE key IN ('fork_of', 'guidance_from_home')")
        copy.merkle.rebuild!
        Burl::FileSettings.new(copy.db, copy.merkle).set!("guidance_enable", "false")
      end
      guidance.guidance_enabled?.should be_true
      drain_edited(home, plan, path, "second") do |copy|
        Burl::FileSettings.new(copy.db, copy.merkle).get("fork_of").should be_nil
        Burl::FileSettings.new(copy.db, copy.merkle).set!("guidance_enable", "0")
      end
      guidance.guidance_enabled?.should be_true
    end
  end

  # Paul, 2026-09-08 (ADR-0040, #525): a copy of the whole file is the file.
  it "still carries the switch home from a Save As copy" do
    with_ruled_home do |home, guidance, _, plan, path|
      home.save_copy_to(path)
      home.save
      drain_edited(home, plan, path) { |copy| Burl::FileSettings.new(copy.db, copy.merkle).set!("guidance_enable", "false") }
      guidance.guidance_enabled?.should be_false
    end
  end
end

# The security review's example: the text is home's, and one signed level
# at home still puts nothing in force in the copy.
describe "Burl::Fork for a phone, and a signature at home" do
  it "puts nothing in force in the copy, though home's one level is signed by a key that counts there" do
    key = OpenSSL::PKey::Ed25519.generate
    root = Burl::Identity::Root.new(Burl::Identity.fingerprint(key.raw_public_key), key.raw_public_key, "lenovo", "/nonexistent/lenovo")
    signer = ForkGuidanceKey.new(root, key.raw_private_key)
    with_scratch_path("") do |dir|
      Dir.mkdir_p(dir)
      store = Burl::Identity::Store.new(dir)
      store.update! { |config| config.global = root }
      saved = {Burl::Attribution.identity, Burl::Attribution.device_signer}
      Burl::Attribution.identity = store
      Burl::Attribution.device_signer = signer
      begin
        with_test_db do |home|
          Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, root) }
          plan = Burl::Notes.new(home.db, writer: nil).create(nil, "Plan", body: "plan line")
          writer = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
          Burl::Guidance.new(home.db, writer: writer).set(plan.id, ["never push"])
          Burl::Guidance.new(home.db, writer: nil).cascade(plan.id).segments.first.signed_by.should eq("lenovo")
          home.save
          with_scratch_path(".fork") do |path|
            Burl::Fork.write!(home, plan.id, path, SERVED)
            opened(path) do |copy, copied, top|
              copied.text(top.id).should eq("never push")
              # The signature and the key that made it are both here.
              copy.db.scalar("SELECT count(*) FROM guidance_writes WHERE counter > 0").should eq(1)
              Burl::GuidanceWrites.top_counter(copy.db, top.stable_id).should eq(1)
              copied.cascade(top.id).complete?.should be_false
            end
          end
        end
      ensure
        Burl::Attribution.identity, Burl::Attribution.device_signer = saved
      end
    end
  end
end

private class ForkGuidanceKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(@root, @seed : Bytes)
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

describe "Burl::Fork::Fresh while home's guidance waits" do
  it "matches the copy a served route made, for each way guidance can stand, and differs once it moves" do
    with_ruled_home do |home, guidance, rules, plan, path|
      digests = [] of String
      check = -> do
        now = Burl::Fork::Fresh.of_home(home, plan.id, SERVED).not_nil!
        File.delete?(path)
        Burl::Fork.write!(home, plan.id, path, SERVED)
        opened(path) { |copy, _, _| Burl::Fork::Fresh.of_copy(copy).should eq(now) }
        digests << now
        nil
      end
      check.call
      # A change that waits is no news for a phone.
      guidance.set(rules.id, ["push freely"])
      check.call
      digests[1].should eq(digests[0])
      guidance.accept!(rules.id)
      check.call
      guidance.unaccept!(rules.id)
      check.call
      Burl::FileSettings.new(home.db, home.merkle).set!("guidance_enable", "false")
      check.call
      digests.uniq.size.should eq(4)
    end
  end
end

describe "burl-backend fork --last-accepted=true" do
  it "carries the text last in force, says which it carried, and is refused without the flag" do
    with_scratch_path do |home_path|
      db = Burl::Database.create(home_path)
      plan = Burl::Notes.new(db.db).create(nil, "Plan", body: "plan line")
      guidance = Burl::Guidance.new(db.db)
      guidance.set(plan.id, ["never push"])
      guidance.accept!(plan.id)
      guidance.set(plan.id, ["push freely"])
      db.save
      db.close
      with_scratch_path(".fork") do |path|
        stdout, stderr = IO::Memory.new, IO::Memory.new
        Burl::CLI.run(["fork", home_path, plan.stable_id, path, "--stamp=false"], stdout, stderr).should_not eq(Burl::CLI::OK)
        stderr.to_s.should contain("cannot be carried")
        Burl::CLI.run(["fork", home_path, plan.stable_id, path, "--stamp=false", "--last-accepted=true"], stdout, stderr)
          .should eq(Burl::CLI::OK)
        JSON.parse(stdout.to_s)["guidance"].as_s.should eq("last accepted")
        opened(path) { |_, copied, top| copied.text(top.id).should eq("never push") }
      end
    end
  end
end

describe "a phone's routes while home's guidance waits" do
  {Burl::Serve::Host::FORK_ROUTE, Burl::Serve::Host::SYNC_ROUTE}.each do |route|
    it "answers #{route} with a copy, says in the log which guidance it carried, and calls that copy current" do
      with_ruled_home do |home, guidance, rules, plan, path|
        guidance.set(rules.id, ["push freely"])
        home.save
        gate, log = Burl::Serve::Gate.new, IO::Memory.new
        with_scratch_path(".spool") do |spool|
          Dir.mkdir_p(spool)
          host = Burl::Serve::Host.new(home, gate, spool: spool, log: log, forks_enabled: true)
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
            made = HTTP::Client.post("#{host.base_url}#{route}?note=#{plan.stable_id}", headers: headers)
            made.status_code.should eq(200)
            log.to_s.should contain("guidance last accepted")

            Burl::Fork.write!(home, plan.id, path, SERVED)
            have = opened(path) { |copy, _, _| Burl::Fork::Fresh.of_copy(copy) }
            HTTP::Client.get("#{host.base_url}#{Burl::Serve::Host::FRESH_ROUTE}?note=#{plan.stable_id}&have=#{have}", headers: headers)
              .status_code.should eq(204)
          ensure
            host.close
          end
        end
      end
    end
  end

  it "asks a child process for the same guidance, and builds here when the child is too old to know" do
    with_ruled_home do |home, guidance, rules, plan, path|
      guidance.set(rules.id, ["push freely"])
      home.save
      with_scratch_path(".sh") do |exe|
        File.write(exe, "#!/bin/sh\necho \"$*\" > #{path}.asked\necho 'burl-backend: unknown option \"--last-accepted=true\"' >&2\nexit 64\n")
        File.chmod(exe, 0o755)
        gate, log = Burl::Serve::Gate.new, IO::Memory.new
        with_scratch_path(".spool") do |spool|
          Dir.mkdir_p(spool)
          host = Burl::Serve::Host.new(home, gate, spool: spool, log: log, forks_enabled: true, fork_exe: exe)
          host.bind("127.0.0.1", 0)
          spawn { host.listen }
          Fiber.yield
          begin
            HTTP::Client.post("#{host.base_url}/fork?note=#{plan.stable_id}",
              headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}).status_code.should eq(200)
            File.read("#{path}.asked").should contain("--last-accepted=true")
            log.to_s.should contain("building here")
            log.to_s.should contain("guidance last accepted")
          ensure
            host.close
            File.delete?("#{path}.asked")
          end
        end
      end
    end
  end
end
