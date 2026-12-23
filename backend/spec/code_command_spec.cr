require "./spec_helper"
require "../src/burl/router"
require "../src/burl/cli"
require "./support/router_pair_rig"

# N4 part D (REVIEW 2037, items 1-4 ruled A by burl-coordinator, item 5's
# words with Paul): `burl-backend code` asks the running router and every
# running serve for the current code over sockets only this user can open,
# so a serve or router whose output is a journal can still be paired from.
#
# A spec cannot become another user, so the refusal is proven the other
# way round: the socket is told to expect a different user id, and the
# spec's own connection is the one turned away.

private def with_code_dir(&)
  dir = File.tempname("burl-code")
  Dir.mkdir_p(dir, 0o700)
  saved = {ENV["XDG_RUNTIME_DIR"]?, ENV["BURL_ROUTER_SOCKET"]?, ENV["XDG_CONFIG_HOME"]?}
  ENV["XDG_RUNTIME_DIR"] = dir
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "burl-router.sock")
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  begin
    yield dir
  ensure
    {"XDG_RUNTIME_DIR", "BURL_ROUTER_SOCKET", "XDG_CONFIG_HOME"}.each_with_index do |name, i|
      saved[i] ? (ENV[name] = saved[i].not_nil!) : ENV.delete(name)
    end
    FileUtils.rm_rf(dir)
  end
end

private def code_cli : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  status = Burl::CLI.run(["code"], stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def serve_socket(dir : String, port : Int32, notebook : String, &)
  socket = Burl::Serve::CodeSocket.new(Burl::Serve::Gate.new, notebook, port, dir).start
  begin
    yield socket
  ensure
    socket.close
  end
end

private def with_router(dir : String, expected_uid : UInt32? = nil, &)
  path = File.join(dir, "alpha.burl")
  Burl::Database.create(path).close
  Burl::Router::Settings.new.attach(path, "alpha")
  socket = Burl::Router::SocketPath.default
  hosts = Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")), log: nil)
  service = Burl::Router::Service.new(Burl::Router::Settings.new, hosts, socket, log: nil)
  expected_uid.try { |uid| service.expected_uid = uid }
  ended = Channel(Int32).new
  spawn { ended.send(Burl::Router::Run.serve("127.0.0.1", 0, IO::Memory.new, hosts, service, log: nil, signals: false)) }
  deadline = Time.instant + 10.seconds
  until File.exists?(socket) && hosts.state("alpha") == "serving"
    raise "the router was not serving in 10 s" if Time.instant > deadline
    sleep 10.milliseconds
  end
  begin
    yield hosts
  ensure
    service.expected_uid = Burl::PeerUid.own
    Burl::Router::Control::Client.new(socket, 2.seconds).call("stop")
    ended.receive
  end
end

describe "burl-backend code" do
  it "says nothing is running, on stderr with status 1, when nothing is" do
    with_code_dir do |_|
      status, printed, said = code_cli
      status.should eq(1)
      printed.should eq("")
      said.should eq("no burl serve or router is running as you\n")
    end
  end

  it "prints a running serve's code, its seconds left and its notebook's full path" do
    with_code_dir do |dir|
      serve_socket(dir, 7373, "/home/me/notes.burl") do
        status, printed, _ = code_cli
        status.should eq(0)
        printed.should match(/\Acode \d{6}  \(\d+s\)  \/home\/me\/notes\.burl\n\z/)
      end
    end
  end

  it "prints the router's notebooks first, then each serve in port order" do
    with_code_dir do |dir|
      with_router(dir) do |hosts|
        # A router notebook has a code only while one shows (plan 2583, PF1).
        hosts.show_code("alpha")
        serve_socket(dir, 9000, "/n/late.burl") do
          serve_socket(dir, 7373, "/n/early.burl") do
            status, printed, _ = code_cli
            status.should eq(0)
            # The router's notebook, the line saying how to show one, then
            # each serve's own line, unchanged (plan 2583, PF2).
            lines = printed.lines
            lines.size.should eq(4)
            lines[0].should match(/\Acode \d{6}  \(\d+s\)  alpha  shows 5 min more\z/)
            lines[1].should eq("burl-backend code <notebook> shows one for 5 minutes")
            lines[2].should match(/\Acode \d{6}  \(\d+s\)  \/n\/early\.burl\z/)
            lines[3].should match(/\Acode \d{6}  \(\d+s\)  \/n\/late\.burl\z/)
          end
        end
      end
    end
  end

  it "is refused by a serve that runs as another user, and says so" do
    with_code_dir do |dir|
      serve_socket(dir, 7373, "/home/me/notes.burl") do |socket|
        socket.expected_uid = Burl::PeerUid.own + 1
        status, printed, said = code_cli
        status.should eq(1)
        printed.should eq("")
        said.should eq("refused: this serve runs as another user\n")
      end
    end
  end

  it "is refused by a router that runs as another user, and says so" do
    with_code_dir do |dir|
      with_router(dir, Burl::PeerUid.own + 1) do
        status, printed, said = code_cli
        status.should eq(1)
        printed.should eq("")
        said.should eq("refused: this router runs as another user\n")
      end
    end
  end

  it "takes one notebook name at most, and --hide only with a name" do
    with_code_dir do |_|
      Burl::CLI.run(["code", "a", "b"], IO::Memory.new, IO::Memory.new).should_not eq(0)
      Burl::CLI.run(["code", "--hide"], IO::Memory.new, IO::Memory.new).should_not eq(0)
    end
  end
end

# Plan 2583, PF2 (REVIEW 2558 items 1a and 1b, frame
# f1-terminal-code-today-and-proposed): with no name the command lists the
# router's notebooks and starts nothing; with a name it shows that one
# notebook's code for 5 minutes, with the router's words under it; --hide
# ends it.
private def code_cli(args : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  status = Burl::CLI.run(["code"] + args, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def with_shown_router(&)
  with_code_dir do |_|
    with_pair_rig(["recipes", "dev-guide"]) do |rig|
      deadline = Time.instant + 10.seconds
      until rig.hosts.state("recipes") == "serving" && rig.hosts.state("dev-guide") == "serving"
        raise "the router was not serving in 10 s" if Time.instant > deadline
        sleep 10.milliseconds
      end
      yield rig
    end
  end
end

private def showing?(rig : PairRig, name : String) : Bool
  rig.hosts.code_state(name).showing
end

describe "burl-backend code, a router notebook's code by name" do
  it "lists each notebook as showing no code, says how to show one, and starts none" do
    with_shown_router do |rig|
      status, printed, said = code_cli([] of String)
      status.should eq(0)
      said.should eq("")
      printed.should eq("recipes    no code showing\n" \
                        "dev-guide  no code showing\n" \
                        "burl-backend code <notebook> shows one for 5 minutes\n")
      showing?(rig, "recipes").should be_false
      showing?(rig, "dev-guide").should be_false
    end
  end

  it "shows a named notebook's code for 5 minutes, with the router's words under it" do
    with_shown_router do |rig|
      status, printed, said = code_cli(["recipes"])
      status.should eq(0)
      said.should eq("")
      lines = printed.lines
      lines.size.should eq(2)
      lines[0].should match(/\Acode \d{6}  \(\d+s\)  recipes  shows 5 min more\z/)
      lines[1].should eq("words  #{Burl::Identity::Words.for(rig.home.fingerprint)}")
      showing?(rig, "recipes").should be_true
      # The control: naming one shows that one only.
      showing?(rig, "dev-guide").should be_false
    end
  end

  it "lists a notebook that shows its code with the minutes it shows for" do
    with_shown_router do |rig|
      rig.hosts.show_code("dev-guide")
      _, printed, _ = code_cli([] of String)
      printed.lines[0].should eq("recipes    no code showing")
      printed.lines[1].should match(/\Acode \d{6}  \(\d+s\)  dev-guide  shows 5 min more\z/)
    end
  end

  it "ends a notebook's code with --hide" do
    with_shown_router do |rig|
      rig.hosts.show_code("recipes")
      status, printed, _ = code_cli(["recipes", "--hide"])
      status.should eq(0)
      printed.should eq("recipes    no code showing\n")
      showing?(rig, "recipes").should be_false
    end
  end

  it "is refused for a name the router does not serve, and shows nothing" do
    with_shown_router do |rig|
      status, printed, said = code_cli(["nope"])
      status.should eq(1)
      printed.should eq("")
      said.should match(/\Arefused: .*"nope"/)
      showing?(rig, "recipes").should be_false
    end
  end
end

describe "a serve's code socket" do
  it "is the user's alone: mode 0600, named by the port" do
    with_code_dir do |dir|
      serve_socket(dir, 7373, "/n.burl") do |socket|
        socket.path.should eq(File.join(dir, "burl-serve-7373.sock"))
        (File.info(socket.path).permissions.value & 0o777).should eq(0o600)
      end
    end
  end

  it "answers only code and show" do
    with_code_dir do |dir|
      serve_socket(dir, 7373, "/n.burl") do |socket|
        client = UNIXSocket.new(socket.path)
        client << %({"cmd":"stop"}) << '\n'
        client.flush
        reply = JSON.parse(client.gets.not_nil!)
        client.close
        reply["ok"].as_bool.should be_false
        reply["error"].as_s.should eq("serve answers only code and show here")
      end
    end
  end

  it "will not start beside a live one on the same port, and replaces a dead one" do
    with_code_dir do |dir|
      serve_socket(dir, 7373, "/n.burl") do
        expect_raises(Burl::Serve::CodeSocket::Taken, /already running/) do
          Burl::Serve::CodeSocket.new(Burl::Serve::Gate.new, "/m.burl", 7373, dir).start
        end
      end
      UNIXServer.new(File.join(dir, "burl-serve-7373.sock")).close
      serve_socket(dir, 7373, "/n.burl") { |socket| File.exists?(socket.path).should be_true }
    end
  end

  it "is what burl-backend serve listens on, at its own port" do
    with_code_dir do |dir|
      path = File.join(dir, "served.burl")
      Burl::Database.create(path).close
      spawn { Burl::CLI.run(["serve", path, "--port=0"], IO::Memory.new, IO::Memory.new) }
      deadline = Time.instant + 20.seconds
      until Burl::Serve::CodeSocket.all(dir).any?
        raise "serve made no code socket in 20 s" if Time.instant > deadline
        sleep 20.milliseconds
      end
      status, listed, _ = code_cli
      status.should eq(0)
      listed.should contain("#{File.realpath(path)}    no code showing")
      status, shown, _ = code_cli([path])
      status.should eq(0)
      shown.should match(/\Acode \d{6}  \(\d+s\)  #{Regex.escape(File.realpath(path))}  shows 5 min more\n\z/)
    end
  end
end
