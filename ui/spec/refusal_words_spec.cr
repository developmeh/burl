require "./spec_helper"
require "../src/burl_ui/*"

# Plan 2542, WORDS: what Pair and Pull show when a host answers no -- the
# host's own sentence alone, with no "the host answered N:" before it, a
# plain line for a wrong code and for an answer with no sentence, and the
# status number in a log line only.
#
# Helpers prefixed `rfw_`: every UI spec compiles into one binary.
class Burl::UI::App
  def rfw_fields!(url : String, code : String) : Nil
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  def rfw_log!(io : IO) : Nil
    @refusal_log = io
  end

  def rfw_pull_error : String?
    @pull_error
  end
end

private def rfw_refused(detail : String, status : Int32 = 409, refusal : String? = nil,
                        said_nothing : Bool = false, not_showing : Bool = false) : Burl::Serve::Client::Refused
  Burl::Serve::Client::Refused.new("the host answered #{status}: #{detail}", status, detail, refusal,
    said_nothing: said_nothing, not_showing: not_showing)
end

private def rfw_text(ex : Burl::Serve::Client::Refused, stopped : String = Burl::UI::RefusalWords::PAIRING) : String
  Burl::UI::RefusalWords.text(ex, "http://192.168.1.50:8765", stopped)
end

private def rfw_not_showing : String
  "nixos is not showing a code. Press Show a code on the router, then type the code it shows."
end

# An app over a scratch notebook, with KnownHosts in a scratch config.
private def with_rfw_app(&)
  base = File.tempname("burl-refusal-words")
  Dir.mkdir_p(base)
  saved = {"HOME" => ENV["HOME"]?, "XDG_CONFIG_HOME" => ENV["XDG_CONFIG_HOME"]?}
  ENV["HOME"] = base
  ENV["XDG_CONFIG_HOME"] = File.join(base, "xdg")
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      db.save
      app = Burl::UI::App.new(notes, db)
      log = IO::Memory.new
      app.rfw_log!(log)
      yield app, log
    end
  ensure
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    FileUtils.rm_rf(base)
  end
end

private def with_rfw_host(gate : Burl::Serve::Gate, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Home note", body: "on home")
    db.save
    host = Burl::Serve::Host.new(db, gate, log: nil, router: gate.on_demand?)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host
    ensure
      host.close
    end
  end
end

# Answers every request with 502 and no body.
private def with_rfw_bare_server(&)
  server = StandIn.on_channel { |context| context.response.status_code = 502 }
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}", "127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

describe "What Pair and Pull say when a host answers no (plan 2542, WORDS)" do
  it "shows a router notebook's not-showing sentence as the host wrote it" do
    rfw_text(rfw_refused(rfw_not_showing, 401, not_showing: true)).should eq(rfw_not_showing)
  end

  it "shows a plain line for any other 401 that names no kind" do
    rfw_text(rfw_refused("pairing needs today's code in X-Burl-Code", 401)).should eq(
      "That code is not the one 192.168.1.50:8765 shows. Type the code it shows now.")
  end

  it "keeps the sentence of a 401 that names its kind" do
    rfw_text(rfw_refused("not linked", 401, Burl::Serve::Host::REFUSED_UNLINKED)).should eq("Not linked.")
  end

  it "shows a host's other sentence alone, capitalized and ended with a period" do
    rfw_text(rfw_refused("too many attempts for this code; wait for it to change", 429)).should eq(
      "Too many attempts for this code; wait for it to change.")
    rfw_text(rfw_refused("This one is whole.")).should eq("This one is whole.")
  end

  it "says the host gave no reason when it sent no sentence, in Pair's and Pull's words" do
    bare = rfw_refused("Bad Gateway", 502, said_nothing: true)
    rfw_text(bare).should eq("Pairing stopped. 192.168.1.50:8765 gave no reason.")
    rfw_text(bare, Burl::UI::RefusalWords::PULL).should eq("Pull stopped. 192.168.1.50:8765 gave no reason.")
  end

  it "draws no line break, control character or direction mark the host sent" do
    said = rfw_text(rfw_refused("one\ntwo\r\n\tthree\e[31m four\u202Efive\u0000"))
    said.should eq("One two three[31m fourfive.")
  end

  it "says no reason when the host's sentence is only characters it does not draw" do
    rfw_text(rfw_refused("\n\t\u0007 ")).should eq("Pairing stopped. 192.168.1.50:8765 gave no reason.")
  end

  it "cuts a long sentence at a word, with three periods" do
    said = rfw_text(rfw_refused(("word " * 200).strip))
    said.size.should be <= Burl::UI::RefusalWords::MAX_CHARS + 3
    said.should start_with("Word word")
    said.should end_with("word...")
  end

  it "shows Pull's check the not-showing sentence alone, with the status in the log line only" do
    with_rfw_app do |app, log|
      with_rfw_host(Burl::Serve::Gate.new(on_demand: true)) do |host|
        app.rfw_fields!(host.base_url, "123456")
        app.pull_check!
        app.rfw_pull_error.should eq(host.not_showing_sentence)
        log.to_s.should contain("401")
      end
    end
  end

  it "shows Pull's check the plain line for a wrong code" do
    with_rfw_app do |app, _log|
      gate = Burl::Serve::Gate.new
      with_rfw_host(gate) do |host|
        app.rfw_fields!(host.base_url, gate.code == "000000" ? "111111" : "000000")
        app.pull_check!
        app.rfw_pull_error.should eq(
          "That code is not the one #{host.base_url.sub("http://", "")} shows. Type the code it shows now.")
      end
    end
  end

  it "shows Pull's check the no-reason line for an answer with no sentence" do
    with_rfw_app do |app, log|
      with_rfw_bare_server do |url, host_port|
        app.rfw_fields!(url, "123456")
        app.pull_check!
        app.rfw_pull_error.should eq("Pull stopped. #{host_port} gave no reason.")
        app.rfw_pull_error.not_nil!.should_not contain("502")
        log.to_s.should contain("502")
      end
    end
  end
end
