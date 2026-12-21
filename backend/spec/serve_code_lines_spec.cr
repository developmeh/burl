require "./spec_helper"
require "../src/burl/router"
require "../src/burl/cli"

# N4 (REVIEW 2026 item 5, Paul chose D, built B first): serve and the
# router print a code line every step only when stdout is a terminal, or
# when the person asked with --print-code. Anywhere else, a journal say,
# they print one line at the start and no codes, because a code printed
# there admits whoever can read it for the step it was printed in.

# IO::Memory is never a terminal; this one says it is, so a spec can stand
# in for a person at one.
private class TerminalOut < IO::Memory
  def tty? : Bool
    true
  end
end

private OFF_TERMINAL = "codes are not printed here; run burl-backend code to see the current one"

private def with_code_rig(&)
  dir = File.tempname("burl-code-lines")
  Dir.mkdir_p(dir)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  begin
    yield dir
  ensure
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0].not_nil!) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["BURL_ROUTER_SOCKET"] = saved[1].not_nil!) : ENV.delete("BURL_ROUTER_SOCKET")
    FileUtils.rm_rf(dir)
  end
end

private def wait_for(stdout : IO::Memory, text : String) : Nil
  deadline = Time.instant + 20.seconds
  until stdout.to_s.includes?(text)
    raise "never printed #{text.inspect}; printed:\n#{stdout}" if Time.instant > deadline
    sleep 20.milliseconds
  end
end

# A serve that never stops is left running in its fiber, as
# router_compact_spec's serve is; each listens on its own port.
private def serve(dir : String, stdout : IO::Memory, flags : Array(String) = [] of String) : Nil
  path = File.join(dir, "n#{Random.rand(1_000_000)}.burl")
  Burl::Database.create(path).close
  spawn { Burl::CLI.run(["serve", path, "--port=0"] + flags, stdout, IO::Memory.new) }
  wait_for(stdout, "host v2:")
end

private def router(dir : String, stdout : IO::Memory, print_code : Bool, &) : Nil
  path = File.join(dir, "alpha.burl")
  Burl::Database.create(path).close
  Burl::Router::Settings.new.attach(path, "alpha")
  socket = Burl::Router::SocketPath.default
  hosts = Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")), log: nil)
  service = Burl::Router::Service.new(Burl::Router::Settings.new, hosts, socket, log: nil)
  ended = Channel(Int32).new
  spawn do
    ended.send(Burl::Router::Run.serve("127.0.0.1", 0, stdout, hosts, service, log: nil,
      signals: false, print_code: print_code))
  end
  begin
    wait_for(stdout, "router on ")
    yield
  ensure
    Burl::Router::Control::Client.new(socket, 2.seconds).call("stop")
    ended.receive
  end
end

CODE_LINE = /^code \d{6}  /m

describe "burl-backend serve's code lines" do
  # Plan 2622, HK6d: the fingerprint beside the code is the key pair's,
  # the one this machine's Serve panel and its announcement show.
  it "prints the fingerprint of the key pair it serves with above them" do
    with_code_rig do |dir|
      printed = IO::Memory.new
      serve(dir, printed)
      shown = Burl::Serve::HostKeyPair.fingerprint_at.should_not be_nil
      printed.to_s.lines.should contain("host #{shown}")
      printed.to_s.should_not contain("host SHA256:")
    end
  end

  it "prints one line at start and no codes when stdout is not a terminal" do
    with_code_rig do |dir|
      printed = IO::Memory.new
      serve(dir, printed)
      wait_for(printed, OFF_TERMINAL)
      sleep 200.milliseconds
      printed.to_s.should_not match(CODE_LINE)
      printed.to_s.lines.count(OFF_TERMINAL).should eq(1)
    end
  end

  it "prints a code line at a terminal, as before, and no start line" do
    with_code_rig do |dir|
      printed = TerminalOut.new
      serve(dir, printed)
      wait_for(printed, "code ")
      printed.to_s.should match(/^code \d{6}  \(\d+s\)$/m)
      printed.to_s.should_not contain(OFF_TERMINAL)
    end
  end

  it "prints code lines anywhere with --print-code, bare or =true" do
    with_code_rig do |dir|
      {"--print-code", "--print-code=true"}.each do |flag|
        printed = IO::Memory.new
        serve(dir, printed, [flag])
        wait_for(printed, "code ")
        printed.to_s.should match(/^code \d{6}  \(\d+s\)$/m)
        printed.to_s.should_not contain(OFF_TERMINAL)
      end
    end
  end

  it "prints no codes off a terminal with --print-code=false, the default spelled out" do
    with_code_rig do |dir|
      printed = IO::Memory.new
      serve(dir, printed, ["--print-code=false"])
      wait_for(printed, OFF_TERMINAL)
      printed.to_s.should_not match(CODE_LINE)
    end
  end
end

describe "burl-backend router's code lines" do
  it "prints one line at start and no codes when stdout is not a terminal" do
    with_code_rig do |dir|
      printed = IO::Memory.new
      router(dir, printed, print_code: false) do
        wait_for(printed, OFF_TERMINAL)
        sleep 200.milliseconds
        printed.to_s.should_not match(CODE_LINE)
      end
    end
  end

  # Plan 2583, PF1: a router notebook has no code until one is shown, so
  # the terminal says so once, prints the code while it shows, and says so
  # again when it stops.
  it "prints each notebook's code at a terminal while it shows, and once that none shows" do
    with_code_rig do |dir|
      printed = TerminalOut.new
      router(dir, printed, print_code: false) do
        wait_for(printed, "alpha    no code showing")
        printed.to_s.should_not match(CODE_LINE)
        control = Burl::Router::Control::Client.new(Burl::Router::SocketPath.default, 2.seconds)
        control.call("show-code", {"name" => "alpha"})
        wait_for(printed, "shows 5 min more")
        printed.to_s.should match(/^code \d{6}  \(\d+s\)  alpha  shows 5 min more$/m)
        control.call("hide-code", {"name" => "alpha"})
        sleep 1500.milliseconds
        printed.to_s.lines.count("alpha    no code showing").should eq(2)
        printed.to_s.should_not contain(OFF_TERMINAL)
      end
    end
  end

  # The examples above hand Run.serve its print_code; this one goes
  # through the command a person types, whose default is the one that
  # keeps codes out of a journal (RESULTS 2083, cli.cr:1761).
  it "prints no codes off a terminal from `burl-backend router` run without --print-code" do
    with_code_rig do |dir|
      path = File.join(dir, "alpha.burl")
      Burl::Database.create(path).close
      Burl::Router::Settings.new.attach(path, "alpha")
      ENV.delete(Burl::SshAgent::ENV_VAR)
      printed = IO::Memory.new
      ended = Channel(Int32).new
      spawn { ended.send(Burl::CLI.run(["router", "--port=0"], printed, IO::Memory.new)) }
      begin
        wait_for(printed, "router on ")
        sleep 300.milliseconds
        printed.to_s.should contain(OFF_TERMINAL)
        printed.to_s.should_not match(CODE_LINE)
      ensure
        Burl::Router::Control::Client.new(Burl::Router::SocketPath.default, 2.seconds).call("stop")
        ended.receive.should eq(0)
        # Run.call traps INT and TERM for the router's own life; give them
        # back to the spec binary.
        Signal::INT.reset
        Signal::TERM.reset
      end
    end
  end

  it "prints each notebook's code anywhere when asked, while it shows" do
    with_code_rig do |dir|
      printed = IO::Memory.new
      router(dir, printed, print_code: true) do
        wait_for(printed, "alpha    no code showing")
        Burl::Router::Control::Client.new(Burl::Router::SocketPath.default, 2.seconds).call("show-code", {"name" => "alpha"})
        wait_for(printed, "shows 5 min more")
        printed.to_s.should match(/^code \d{6}  \(\d+s\)  alpha  shows 5 min more$/m)
      end
    end
  end
end

describe "--print-code's spelling" do
  it "is refused on serve and on the router unless bare, true or false" do
    with_code_rig do |dir|
      path = File.join(dir, "n.burl")
      Burl::Database.create(path).close
      [["serve", path, "--print-code=yes"], ["router", "--print-code=yes"]].each do |argv|
        err = IO::Memory.new
        Burl::CLI.run(argv, IO::Memory.new, err).should_not eq(0)
        err.to_s.should contain("--print-code must be true or false")
      end
    end
  end
end
