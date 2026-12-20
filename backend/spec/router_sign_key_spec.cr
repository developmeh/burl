require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 2622, HK5b: home's root signs its statement for this computer's host
# key in the caller's own process, as `router accept` signs home's half, and
# hands it to the router service over `keep-statement`. `burl-backend router
# sign-key [NAME]` does only that; `router accept` also does it when the
# notebook serves none. The service holds no key, so nothing here signs in
# it.

# The caller's identity, whose signer counts what it is asked to sign and
# says no to the signatures named in `refuse`, finds the key locked for those
# named in `locked`, finds no agent for those in `no_agent`, and hears nothing
# from the agent for those in `silent` (each counted from 1).
class RsgCountingStore < Burl::Identity::Store
  getter asked = 0
  getter refuse : Array(Int32)
  getter locked : Array(Int32)
  getter no_agent : Array(Int32)
  getter silent : Array(Int32)

  def initialize(dir : String, socket : String?, @refuse = [] of Int32, @locked = [] of Int32,
                 @no_agent = [] of Int32, @silent = [] of Int32)
    super(dir, socket)
  end

  def signer(root : Burl::Identity::Root) : Burl::Identity::Signs
    RsgCountingSigner.new(self, super)
  end

  def ask! : Int32
    @asked += 1
  end
end

class RsgCountingSigner
  include Burl::Identity::Signs

  def initialize(@store : RsgCountingStore, @inner : Burl::Identity::Signs)
  end

  def root : Burl::Identity::Root
    @inner.root
  end

  def sign(statement : Bytes) : Bytes
    count = @store.ask!
    raise Burl::Identity::KeyNotInAgent.new(root.key_path, "ssh-agent does not hold #{root.key_path}") if @store.locked.includes?(count)
    raise Burl::Identity::NoAgent.new(root.key_path, "no ssh-agent") if @store.no_agent.includes?(count)
    if @store.silent.includes?(count)
      raise Burl::Identity::AgentSilent.new("ssh-agent did not answer within 60 s", 60.seconds, 60.seconds)
    end
    raise Burl::Identity::SignRefused.new("agent refused operation") if @store.refuse.includes?(count)
    @inner.sign(statement)
  end
end

private def rsg_store(rig : PairRig, refuse = [] of Int32, locked = [] of Int32, dir : String = Burl::Paths.config_dir,
                      no_agent = [] of Int32, silent = [] of Int32) : RsgCountingStore
  RsgCountingStore.new(dir, rig.agent.socket, refuse, locked, no_agent, silent)
end

# A store whose first signature fails as `kind` says: "no_agent", "silent", "refuse" or "locked".
private def rsg_store_kind(kind : String) : PairRig -> RsgCountingStore
  ->(rig : PairRig) do
    case kind
    when "no_agent" then rsg_store(rig, no_agent: [1])
    when "silent"   then rsg_store(rig, silent: [1])
    when "refuse"   then rsg_store(rig, refuse: [1])
    else                 rsg_store(rig, locked: [1])
    end
  end
end

# Runs `burl-backend router ARGV` as the caller whose identity is `store`: {exit code, stdout lines, stderr}.
private def rsg_cli(store : Burl::Identity::Store, *argv : String) : {Int32, Array(String), String}
  printed = IO::Memory.new
  err = IO::Memory.new
  code = Burl::Router::CLI.run(argv.to_a, printed, err, identity: store)
  {code, printed.to_s.lines, err.to_s}
end

private def rsg_statement(rig : PairRig, name : String) : Burl::Serve::HostStatement::Sent?
  Burl::Serve::Client.identify(rig.url(name), rig.code(name)).statement
end

private def rsg_files : Array(String)
  Dir.glob(File.join(Burl::Paths.config_dir, "serve_host_statement_*"))
end

private def rsg_home_file(rig : PairRig) : String
  Burl::Serve::HostStatement.path(rig.home.fingerprint)
end

# A second key in the rig's agent, and notebook `name`'s file pinned to it
# in the identity the service reads.
private def rsg_pin_other(rig : PairRig, name : String) : Burl::Identity::Root
  key = rig.agent.keygen("ed25519", "other_ed25519")
  rig.agent.add(key)
  other = rig.agent.root(key, "laptop")
  config = Burl::Identity::Config.load
  config.pin!(rig.paths[name], other)
  config.save!
  other
end

# A caller's own identity folder, apart from the one the service reads,
# whose choice for every file is `root`.
private def rsg_own_dir(rig : PairRig, root : Burl::Identity::Root?) : String
  dir = File.join(rig.dir, "caller-config")
  Burl::Identity::Config.new(root).save!(dir)
  dir
end

private def rsg_waiting(rig : PairRig, id : String) : Burl::Router::Pending
  Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).find! { |each| each.id == id }
end

private def rsg_still_waiting?(rig : PairRig, id : String) : Bool
  Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).any? { |each| each.id == id }
end

# The socket the CLI talks to is a front on the rig's service for the block:
# `answer` is given each request's command, and a line it returns is the
# answer; nil passes the request on to the service unchanged. Every command
# it is sent is added to `seen`, in order.
private def rsg_with_front(rig : PairRig, answer : String -> String?, seen = [] of String, &)
  real = ENV["BURL_ROUTER_SOCKET"]
  path = File.join(rig.dir, "front.sock")
  server = UNIXServer.new(path)
  spawn do
    while client = server.accept?
      line = client.gets || ""
      command = JSON.parse(line)["cmd"].as_s
      seen << command
      client.puts(answer.call(command) || rsg_pass(real, line))
      client.close
    end
  end
  ENV["BURL_ROUTER_SOCKET"] = path
  begin
    yield
  ensure
    ENV["BURL_ROUTER_SOCKET"] = real
    server.close
  end
end

private def rsg_pass(path : String, line : String) : String
  UNIXSocket.open(path) do |socket|
    socket.puts line
    socket.flush
    socket.gets || ""
  end
end

# What accept prints after the accepted line when the key is not signed for a, whatever the reason (Paul, 2622).
RSG_NOT_SIGNED_A = "This computer's key is not signed for a yet. Run burl-backend router sign-key a to sign it."

# A router service from before HK5: it does not know the two statement commands.
RSG_OLD_ROUTER = ->(command : String) do
  old = {"statement-ask", "keep-statement"}.includes?(command)
  old ? {ok: false, error: "#{command.inspect} is not a router command; they are list, attach, detach, pause, resume"}.to_json.as(String?) : nil
end

# A service that answers statement-ask with `result`, and passes the rest on.
private def rsg_asked(result : String) : String -> String?
  ->(command : String) { command == "statement-ask" ? %({"ok":true,"result":#{result}}).as(String?) : nil }
end

# Accepts request `id` as `store` through the front `answer`: {exit code, stdout lines, the commands the front saw}.
private def rsg_accept_at(rig : PairRig, store : Burl::Identity::Store, id : String,
                          answer : String -> String?) : {Int32, Array(String), Array(String)}
  code, printed = 1, [] of String
  seen = [] of String
  rsg_with_front(rig, answer, seen) { code, printed, _ = rsg_cli(store, "accept", id) }
  {code, printed, seen}
end

describe "burl-backend router sign-key (plan 2622, HK5b)" do
  it "signs once for a notebook's root, and every notebook under that root serves the statement" do
    with_pair_rig do |rig|
      store = rsg_store(rig)
      code, printed, _ = rsg_cli(store, "sign-key", "a")
      code.should eq(0)
      printed.should eq(["Signed this computer's key for a and b."])
      store.asked.should eq(1)

      rsg_files.should eq([rsg_home_file(rig)])
      {"a", "b"}.each do |name|
        identity = Burl::Serve::Client.identify(rig.url(name), rig.code(name))
        Burl::Serve::HostStatement.verify?(rig.home, identity.public_key.not_nil!, identity.statement.not_nil!).should be_true
      end
    end
  end

  it "asks nothing of the agent and writes nothing when the notebook already serves one" do
    with_pair_rig do |rig|
      rsg_cli(rsg_store(rig), "sign-key", "a")
      before = File.read(rsg_home_file(rig))

      store = rsg_store(rig)
      code, printed, _ = rsg_cli(store, "sign-key", "a")
      code.should eq(0)
      printed.should eq(["This computer's key is already signed for a. Nothing to do."])
      store.asked.should eq(0)
      File.read(rsg_home_file(rig)).should eq(before)
    end
  end

  it "asks nothing of the agent when the caller's key is not the one the router reads for the notebook" do
    with_pair_rig do |rig|
      other = rig.agent.keygen("ed25519", "other_ed25519")
      rig.agent.add(other)
      other_root = rig.agent.root(other, "other")
      store = rsg_store(rig, dir: rsg_own_dir(rig, other_root))

      code, printed, err = rsg_cli(store, "sign-key", "a")
      code.should eq(1)
      printed.should be_empty
      err.should eq("burl-backend: a belongs to key #{rig.home.fingerprint}, and yours is #{other_root.fingerprint}. " \
                    "Run this as the user the router runs as.\n")
      store.asked.should eq(0)
      rsg_files.should be_empty
    end
  end

  it "asks nothing of the agent when the caller has no key for the notebook" do
    with_pair_rig do |rig|
      store = rsg_store(rig, dir: File.join(rig.dir, "no-identity"))
      code, _, err = rsg_cli(store, "sign-key", "a")
      code.should eq(1)
      err.should eq("burl-backend: You have no key for a. Run this as the user the router runs as.\n")
      store.asked.should eq(0)
      rsg_files.should be_empty
    end
  end

  it "asks nothing of the agent when the router reads no owner key for the notebook" do
    with_pair_rig do |rig|
      Burl::Identity::Config.new(nil, {Burl::Identity.file_key(rig.paths["b"]) => rig.home}).save!
      store = rsg_store(rig)
      code, _, err = rsg_cli(store, "sign-key", "a")
      code.should eq(1)
      err.should eq("burl-backend: The router has no owner key for a. " \
                    "Set up identity for it as the user the router runs as, then try again.\n")
      store.asked.should eq(0)
      rsg_files.should be_empty
    end
  end

  it "with no name, signs once for each root the caller holds and skips the notebooks of another key" do
    with_pair_rig(["a", "b", "c"]) do |rig|
      other = rsg_pin_other(rig, "c")
      store = rsg_store(rig, dir: rsg_own_dir(rig, rig.home))

      code, printed, _ = rsg_cli(store, "sign-key")
      code.should eq(0)
      printed.should eq(["Signed this computer's key for a and b.",
                         "Skipped c: it belongs to another key. Its owner can run burl-backend router sign-key c."])
      store.asked.should eq(1)
      rsg_files.should eq([rsg_home_file(rig)])
      File.exists?(Burl::Serve::HostStatement.path(other.fingerprint)).should be_false
      rsg_statement(rig, "a").should_not be_nil
      rsg_statement(rig, "b").should_not be_nil
      rsg_statement(rig, "c").should be_nil
    end
  end

  it "with no name, asks nothing of the agent when every notebook is already signed" do
    with_pair_rig do |rig|
      rsg_cli(rsg_store(rig), "sign-key")
      store = rsg_store(rig)
      code, printed, _ = rsg_cli(store, "sign-key")
      code.should eq(0)
      printed.should eq(["This computer's key is already signed for a and b. Nothing to do."])
      store.asked.should eq(0)
    end
  end

  it "with no name, says so when no notebook is being served" do
    with_pair_rig do |rig|
      rig.control.call("pause", {"name" => "a"})
      rig.control.call("pause", {"name" => "b"})
      store = rsg_store(rig)
      code, printed, _ = rsg_cli(store, "sign-key")
      code.should eq(0)
      printed.should eq(["No notebook is being served, so there is nothing to sign."])
      store.asked.should eq(0)
    end
  end

  it "says the router is not running, and writes nothing, when no service answers" do
    with_pair_rig do |rig|
      rig.service.close
      store = rsg_store(rig)
      [rsg_cli(store, "sign-key", "a"), rsg_cli(store, "sign-key")].each do |code, _, err|
        code.should eq(1)
        err.should eq("burl-backend: The router is not running. Start it, then run this again.\n")
      end
      store.asked.should eq(0)
      rsg_files.should be_empty
    end
  end

  it "asks nothing of the agent for a name that is not attached, or a notebook that is not being served" do
    with_pair_rig do |rig|
      store = rsg_store(rig)
      code, _, err = rsg_cli(store, "sign-key", "nope")
      code.should eq(1)
      err.should eq(%(burl-backend: no notebook is attached as "nope"\n))

      rig.control.call("pause", {"name" => "a"})
      code, _, err = rsg_cli(store, "sign-key", "a")
      code.should eq(1)
      err.should eq("burl-backend: a is not being served, so this computer's key cannot be signed for it\n")
      store.asked.should eq(0)
      rsg_files.should be_empty
    end
  end

  it "keeps nothing when the agent says no" do
    with_pair_rig do |rig|
      store = rsg_store(rig, refuse: [1])
      code, printed, err = rsg_cli(store, "sign-key", "a")
      code.should eq(1)
      printed.should be_empty
      err.should eq("burl-backend: Your key did not sign. Nothing changed.\n")
      store.asked.should eq(1)
      rsg_files.should be_empty
      rsg_statement(rig, "a").should be_nil
    end
  end

  it "says the key is locked in the agent, as accept and revoke-key say it" do
    with_pair_rig do |rig|
      store = rsg_store(rig, locked: [1])
      code, _, err = rsg_cli(store, "sign-key", "a")
      code.should eq(1)
      err.should eq("burl-backend: desk's key is locked in ssh-agent. Run ssh-add, then retry.\n")
      rsg_files.should be_empty
    end
  end

  # The terminal's words for these are Paul's (2622) and do not change. The
  # router window reads the cause instead, for its own sentences (plan 2745,
  # HK6e; 2740).
  it "says the key did not sign when there is no agent or it does not answer, and keeps nothing" do
    {rsg_store_kind("no_agent"), rsg_store_kind("silent")}.each do |kind|
      with_pair_rig do |rig|
        store = kind.call(rig)
        code, printed, err = rsg_cli(store, "sign-key", "a")
        code.should eq(1)
        printed.should be_empty
        err.should eq("burl-backend: Your key did not sign. Nothing changed.\n")
        store.asked.should eq(1)
        rsg_files.should be_empty
      end
    end
  end

  it "keeps what the agent said as the refusal's cause, under the terminal's sentence" do
    {
      {rsg_store_kind("no_agent"), Burl::Identity::NoAgent, "Your key did not sign. Nothing changed."},
      {rsg_store_kind("silent"), Burl::Identity::AgentSilent, "Your key did not sign. Nothing changed."},
      {rsg_store_kind("refuse"), Burl::Identity::SignRefused, "Your key did not sign. Nothing changed."},
      {rsg_store_kind("locked"), Burl::Identity::KeyNotInAgent, "desk's key is locked in ssh-agent. Run ssh-add, then retry."},
    }.each do |kind, cause, sentence|
      with_pair_rig do |rig|
        refused = expect_raises(Burl::Router::Refused) { Burl::Router::Statement.run("a", kind.call(rig), rig.control) }
        refused.message.should eq(sentence)
        refused.cause.class.should eq(cause)
        rsg_files.should be_empty
      end
    end
  end

  it "signs later than a stored statement made ahead of this computer's clock" do
    with_pair_rig do |rig|
      # The root's statement for a key pair this computer no longer serves
      # with, made 100 seconds ahead of now.
      replaced = Burl::Serve::HostKeyPair.generate
      ahead = Time.utc.to_unix + 100
      signature = rig.agent.store.signer(rig.home).sign(
        Burl::Serve::HostStatement.statement(rig.home.fingerprint, replaced.fingerprint, ahead))
      Burl::Serve::HostStatement.keep(rig.home, replaced, Burl::Serve::HostStatement::Sent.new(ahead, signature))

      code, printed, _ = rsg_cli(rsg_store(rig), "sign-key", "a")
      code.should eq(0)
      printed.should eq(["Signed this computer's key for a and b."])
      rsg_statement(rig, "a").not_nil!.made_at.should eq(ahead + 1)
    end
  end

  it "says to restart the router when it runs an older burl-backend, and asks nothing of the agent" do
    with_pair_rig do |rig|
      store = rsg_store(rig)
      rsg_with_front(rig, RSG_OLD_ROUTER) do
        code, _, err = rsg_cli(store, "sign-key", "a")
        code.should eq(1)
        err.should eq("burl-backend: The router is running an older burl-backend. Restart the router, then try again.\n")
      end
      store.asked.should eq(0)
      rsg_files.should be_empty
    end
  end

  it "signs for the notebook the service serves by that name, whatever the caller's own router settings hold" do
    with_pair_rig do |rig|
      store = rsg_store(rig)
      # The caller's own router.json is another folder's, which attaches
      # nothing, as for a caller who is not the user the service runs as.
      # The service in this process reads the config folder at call time for
      # the statement file, so this checks what /host serves.
      saved = ENV["XDG_CONFIG_HOME"]
      ENV["XDG_CONFIG_HOME"] = File.join(rig.dir, "caller-xdg")
      begin
        Burl::Router::Settings.new.find("a").should be_nil
        code, printed, _ = rsg_cli(store, "sign-key", "a")
        code.should eq(0)
        printed.should eq(["Signed this computer's key for a and b."])
      ensure
        ENV["XDG_CONFIG_HOME"] = saved
      end
      store.asked.should eq(1)
      identity = Burl::Serve::Client.identify(rig.url("a"), rig.code("a"))
      Burl::Serve::HostStatement.verify?(rig.home, identity.public_key.not_nil!, identity.statement.not_nil!).should be_true
    end
  end

  it "with no name, prints what it signed before it stops at a root it cannot sign" do
    with_pair_rig(["a", "b", "c"]) do |rig|
      rsg_pin_other(rig, "c")
      store = rsg_store(rig, refuse: [2])
      code, printed, err = rsg_cli(store, "sign-key")
      code.should eq(1)
      printed.should eq(["Signed this computer's key for a and b."])
      err.should eq("burl-backend: Your key did not sign. Nothing changed.\n")
      store.asked.should eq(2)
      rsg_files.should eq([rsg_home_file(rig)])
      rsg_statement(rig, "c").should be_nil
    end
  end

  it "prints its usage for more than one name, and asks nothing" do
    with_pair_rig do |rig|
      store = rsg_store(rig)
      code, printed, err = rsg_cli(store, "sign-key", "a", "b")
      code.should eq(1)
      printed.should be_empty
      err.should contain("burl-backend router sign-key [NAME]")
      store.asked.should eq(0)
    end
  end
end

describe "burl-backend router accept, when the notebook serves no statement (plan 2622, HK5b)" do
  it "signs home's half and then the statement, and prints a line for each" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig)
      code, printed, _ = rsg_cli(store, "accept", ticket.id)
      code.should eq(0)
      printed.size.should eq(2)
      printed[0].should start_with("accepted ")
      printed[0].should end_with(" into a")
      printed[1].should eq("Signed this computer's key for a and b.")
      store.asked.should eq(2)
      rig.signed_roots("a").should eq({200, nil})
      rsg_files.should eq([rsg_home_file(rig)])
    end
  end

  it "signs only home's half when the notebook already serves one, and prints the one line" do
    with_pair_rig do |rig|
      rsg_cli(rsg_store(rig), "sign-key", "a")
      ticket = rig.ask("a")
      store = rsg_store(rig)
      code, printed, _ = rsg_cli(store, "accept", ticket.id)
      code.should eq(0)
      printed.size.should eq(1)
      printed[0].should end_with(" into a")
      store.asked.should eq(1)
    end
  end

  # Paul's words (2622): accept's second line names no reason, whatever it was;
  # each example below tells its reason apart by what was asked, sent and kept.
  it "keeps the pairing when the agent says no to the statement, and says how to sign it" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig, refuse: [2])
      code, printed, _ = rsg_cli(store, "accept", ticket.id)
      code.should eq(0)
      printed[1].should eq(RSG_NOT_SIGNED_A)
      store.asked.should eq(2)
      rig.signed_roots("a").should eq({200, nil})
      rsg_files.should be_empty
    end
  end

  it "writes nothing and never tries the statement when the agent says no to home's half" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig, refuse: [1])
      code, printed, _ = rsg_cli(store, "accept", ticket.id)
      code.should eq(1)
      printed.should be_empty
      store.asked.should eq(1)
      rsg_still_waiting?(rig, ticket.id).should be_true
      rig.signed_roots("a").should eq({401, "unlinked"})
      rsg_files.should be_empty
    end
  end

  it "keeps the pairing at a router service from before HK5, and says to restart it" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig)
      code, printed, seen = rsg_accept_at(rig, store, ticket.id, RSG_OLD_ROUTER)
      code.should eq(0)
      printed.size.should eq(2)
      printed[0].should end_with(" into a")
      printed[1].should eq(RSG_NOT_SIGNED_A)
      # The older service did not know statement-ask, so nothing was signed or sent after it.
      seen.should contain("statement-ask")
      seen.should_not contain("keep-statement")
      store.asked.should eq(1)
      rig.signed_roots("a").should eq({200, nil})
      rsg_files.should be_empty
    end
  end

  it "keeps the pairing when the key is locked in the agent for the statement" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig, locked: [2])
      code, printed, _ = rsg_cli(store, "accept", ticket.id)
      code.should eq(0)
      printed[0].should end_with(" into a")
      printed[1].should eq(RSG_NOT_SIGNED_A)
      # At accept, a locked key and an agent that says no leave the same trace (asked twice, nothing
      # kept): only the line told them apart. sign-key's own examples keep their two sentences apart.
      store.asked.should eq(2)
      rig.signed_roots("a").should eq({200, nil})
      rsg_files.should be_empty
    end
  end

  it "keeps the pairing when the service reads another key for the notebook by the time of the statement" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig)
      code, printed, seen = rsg_accept_at(rig, store, ticket.id,
        rsg_asked(%({"root":"SHA256:another","host":"SHA256:host","held":false,"after":null})))
      code.should eq(0)
      printed[0].should end_with(" into a")
      printed[1].should eq(RSG_NOT_SIGNED_A)
      # Not the caller's key: the agent is not asked for the statement, and nothing is sent to keep.
      store.asked.should eq(1)
      seen.should_not contain("keep-statement")
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "keeps the pairing when the service reads no owner key for the notebook by the time of the statement" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig)
      code, printed, seen = rsg_accept_at(rig, store, ticket.id,
        rsg_asked(%({"root":null,"host":"SHA256:host","held":false,"after":null})))
      code.should eq(0)
      printed[1].should eq(RSG_NOT_SIGNED_A)
      # No root to sign for: the agent is not asked for the statement, and nothing is sent to keep.
      store.asked.should eq(1)
      seen.should_not contain("keep-statement")
    end
  end

  it "keeps the pairing, prints the accepted line and exits 0 when the answer to keep-statement cannot be read" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      store = rsg_store(rig)
      malformed = ->(command : String) { command == "keep-statement" ? %({"ok":true,"result":{"kept":[]}}).as(String?) : nil }
      code, printed, seen = rsg_accept_at(rig, store, ticket.id, malformed)
      code.should eq(0)
      printed.size.should eq(2)
      printed[0].should end_with(" into a")
      printed[1].should eq(RSG_NOT_SIGNED_A)
      # Signed and sent: it is the answer to keep-statement that could not be read.
      store.asked.should eq(2)
      seen.should contain("keep-statement")
      rig.signed_roots("a").should eq({200, nil})
      rsg_files.should be_empty
    end
  end
end

describe "a router notebook's row when this computer's key is not signed for it (plan 2622, HK5b)" do
  it "says so in router list until the key is signed, and not for a notebook whose file reads no owner key" do
    with_pair_rig(["a", "b", "c"]) do |rig|
      # c's file reads no root: global choice off, a and b pinned to home.
      Burl::Identity::Config.new(nil, {Burl::Identity.file_key(rig.paths["a"]) => rig.home,
                                       Burl::Identity.file_key(rig.paths["b"]) => rig.home}).save!
      rig.service.rows.map { |row| {row.name, row.key_signed} }.should eq([{"a", false}, {"b", false}, {"c", nil}])

      _, printed, _ = rsg_cli(rsg_store(rig), "list")
      printed.map(&.strip).should contain("key not signed: run burl-backend router sign-key a")
      printed.map(&.strip).should contain("key not signed: run burl-backend router sign-key b")
      printed.join.should_not contain("sign-key c")

      rsg_cli(rsg_store(rig), "sign-key", "a")
      rig.service.rows.map { |row| {row.name, row.key_signed} }.should eq([{"a", true}, {"b", true}, {"c", nil}])
      rsg_cli(rsg_store(rig), "list")[1].join.should_not contain("key not signed")
    end
  end

  it "has no word about the key for a notebook that is not being served" do
    with_pair_rig do |rig|
      rig.control.call("pause", {"name" => "a"})
      rig.service.rows.map { |row| {row.name, row.key_signed} }.should eq([{"a", nil}, {"b", false}])
    end
  end

  it "prints the start line in Paul's words, and nothing more for a row from a service that does not say" do
    signed = Burl::Router::Row.new("a", "/nowhere/a.burl", "/n/a/", "serving", key_signed: false)
    Burl::Router::Run.line(signed).should eq("/n/a/  a  serving (key not signed: run burl-backend router sign-key a)")

    older = Burl::Router::Row.from_json(%({"name":"a","path":"/nowhere/a.burl","address":"/n/a/","state":"serving"}))
    older.key_signed.should be_nil
    Burl::Router::Run.line(older).should eq("/n/a/  a  serving")
    Burl::Router::Run.line(Burl::Router::Row.new("a", "/nowhere/a.burl", "/n/a/", "serving", key_signed: true))
      .should eq("/n/a/  a  serving")
  end
end

describe "the signing client the router window shares (plan 2622, HK5b; ADR-0058)" do
  it "requires nothing of the serve tree or the router's server side" do
    {"accept.cr", "statement.cr"}.each do |file|
      source = File.read(File.join(__DIR__, "..", "src", "burl", "router", file))
      source.should contain("require ")
      source.lines.select(&.matches?(/^\s*require\s+"(\.\.\/serve|\.\/(service|hosts|run|cli))/)).should eq([] of String), file
    end
  end
end
