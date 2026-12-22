require "./spec_helper"
require "./support/app_helpers"
require "../src/burl_ui/*"
require "./support/unnamed_callers"

# Plan 2622, CH7 and CH8: what the Serve panel says at an `https://` address
# as soon as it is typed, and what an import link leaves on the screen.
# Helpers are prefixed `swc_`: every UI spec compiles into one binary.
class Burl::UI::App
  def swc_fields!(url : String, code : String) : Nil
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  # The pull an import link starts, from the address on, waited for. The
  # link's own first step turns this computer's address away.
  def swc_link_pull!(url : String, bearer : Burl::Serve::Client::Bearer, destination : String) : Nil
    @mode = Mode::Serve
    @pull_stage = "fetching"
    @pull_via_link = true
    @pull_done = false
    @pull_destination = destination
    link_pull!(url, bearer, destination)
    deadline = Time.instant + 20.seconds
    until @pull_done
      raise "the pull never finished" if Time.instant > deadline
      sleep 5.milliseconds
    end
  end

  def swc_handoff! : Nil
    pull_handoff?
  end

  def swc_said : {String?, String?, String?}
    {@pull_failed, @pull_verdict, @browse_notice}
  end
end

private SWC_NEVER_MET = "The web server at burl.example.com can read and change what passes, the code included. " \
                        "burl cannot check the computer behind it."
private SWC_KEPT = "The web server at burl.example.com can read and change what passes, the code included."

private def swc_app(& : Burl::UI::App, Burl::Database, String ->)
  saved = {"XDG_CONFIG_HOME" => ENV["XDG_CONFIG_HOME"]?, "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?}
  with_test_dir do |dir|
    ENV["XDG_CONFIG_HOME"] = dir
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Welcome", body: "Start here.")
        db.save
        yield Burl::UI::App.new(notes, db).spec_without_queue!, db, dir
      end
    ensure
      saved.each { |name, value| value ? (ENV[name] = value) : ENV.delete(name) }
    end
  end
end

describe "the Serve panel at an https address (plan 2622, CH8)" do
  it "warns as soon as the address is typed, with the code field empty or not, and at no other address" do
    swc_app do |app, _, _|
      {"", "482913"}.each do |code|
        app.swc_fields!("https://burl.example.com", code)
        app.web_server_warning.should eq(SWC_NEVER_MET)
      end
      {"", "https:/", "http://burl.example.com", "burl.example.com"}.each do |other|
        app.swc_fields!(other, "482913")
        app.web_server_warning.should be_nil
      end
    end
  end

  it "says less where the computer's key is kept" do
    swc_app do |app, _, _|
      Burl::Serve::KnownHosts.pin!("burl.example.com", Burl::Serve::HostKeyPair.generate.fingerprint)
      app.swc_fields!("https://burl.example.com", "482913")
      app.web_server_warning.should eq(SWC_KEPT)
      # A key alone is no pairing: a code is what is typed next.
      app.swc_fields!("https://burl.example.com", "")
      app.web_server_warning.should eq(SWC_KEPT)
      app.pair_signs_at?("https://burl.example.com").should be_false
    end
  end
end

# Seven pixels a character, so 60 of them are a full line in the panel.
private def swc_lines(url : String, width : Int32 = 420) : Array(String)
  warning = Burl::Serve::Client.web_server_warning(url, code: true).not_nil!
  Burl::UI::App.web_server_lines(warning, url, width) { |s| s.size * 7 }
end

describe "the warning at an https address, as drawn (plan 2622, CH8)" do
  it "says every word, on as many lines as that takes" do
    swc_app do |_, _, _|
      {420, 368, 200}.each do |width|
        lines = swc_lines("https://burl.example.com", width)
        lines.join(' ').should eq(SWC_NEVER_MET)
        lines.all? { |line| line.size * 7 <= width }.should be_true
      end
    end
  end

  it "shortens the middle of a name that is wider than a line, and no word" do
    swc_app do |_, _, _|
      name = "a-workstation-#{"in-the-back-office-" * 8}.example.internal"
      lines = swc_lines("https://#{name}:8443/notes")
      lines.all? { |line| line.size * 7 <= 420 }.should be_true
      said = lines.join(' ')
      said.should match(/\AThe web server at a-workstation-in\S+\.\.\S+\.example\.internal can read and change what passes, /)
      said.should end_with("the code included. burl cannot check the computer behind it.")
      # One line holds the name, as full as it goes.
      lines.max_of(&.size).should eq(60)
    end
  end
end

# Every other request says which computer was identified before it.
describe "a code sent to a computer that was not identified (plan 2622, CH7)" do
  it "is the first question of adding a person, and nothing else in the window" do
    unnamed_callers(File.join(__DIR__, "..", "src")).should eq(["burl_ui/app_person_pair.cr: person_home"])
  end
end

describe "an import link at a computer known by an old key (plan 2622, CH7)" do
  it "says that the computer has a new key where the import arrives" do
    swc_app do |app, db, dir|
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, log: nil)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        Burl::Serve::KnownHosts.pin!("127.0.0.1", Burl::Serve::HostKey.generate.fingerprint)
        link = Burl::Serve::Client::Bearer.new(host.import_tokens.mint, host.host_key.pair.public_key.hexstring)
        said = Burl::Serve::Client.new_key_line(Burl::Attribution.host)
        app.swc_link_pull!(host.base_url, link, File.join(dir, "pulled.burl"))
        failed, verdict, _ = app.swc_said
        failed.should be_nil
        verdict.should eq(said)
        # It is this notebook's own copy, so there is nothing to preview, and
        # the line that says so begins with the key's.
        app.swc_handoff!
        app.swc_said[2].to_s.should start_with("#{said} ")
      ensure
        host.close
      end
    end
  end
end
