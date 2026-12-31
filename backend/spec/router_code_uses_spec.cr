require "./spec_helper"
require "digest/sha256"
require "../src/burl/router"
require "./support/router_pair_rig"

# What was done with a router notebook's code, over the control socket (Paul,
# REVIEW 3026 item 4): `code-uses`, `clear-code-uses` and `end-code-access`,
# each about the one notebook it names.

private def rcu(rig : PairRig, command : String, name : String, seen : String? = nil) : Burl::Router::CodeUseList
  args = {"name" => name}
  seen.try { |text| args["seen"] = text }
  Burl::Router::CodeUseList.from_json(rig.control.call(command, args).to_json)
end

private def rcu_seen(list : Burl::Router::CodeUseList) : String
  list.lines.join(',') { |line| "#{line.id}:#{line.count}" }
end

private def rcu_get(rig : PairRig, name : String, code : String, path : String = "/burl") : Int32
  OnChannel.get("#{rig.url(name)}#{path}", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}).status_code
end

private RCU_BYTES = 48 * 1024 * 1024

# An attachment of `name`, too large for the sockets between the router and a
# reader that stops reading: its path.
private def rcu_large(rig : PairRig, name : String) : String
  bytes = Random.new(7).random_bytes(RCU_BYTES)
  rig.control.call("pause", {"name" => name})
  db = Burl::Database.open(rig.paths[name])
  begin
    Burl::Attachments.new(db.db).add(Burl::Notes.new(db.db).children(nil).first.id, "a.bin", bytes)
    db.save
  ensure
    db.close
  end
  rig.control.call("resume", {"name" => name})
  "/n/#{name}/file/#{Digest::SHA256.hexdigest(bytes)}"
end

private def rcu_signed(rig : PairRig, path : String) : HTTP::Headers
  nonce = OnChannel.get("#{rig.url("a")}/nonce").body
  statement = Burl::Serve::SignedRequest.statement("GET", path, Burl::Serve::SignedRequest::EMPTY_BODY,
    rig.hosts.host_key.pair.fingerprint, nonce)
  Burl::Serve::SignedRequest.headers(rig.phone.fingerprint, rig.agent.store.signer(rig.phone).sign(statement), nonce)
end

# What is left to end at notebook a while `path` is being downloaded.
private def rcu_during(rig : PairRig, path : String, headers : HTTP::Headers) : {Bool, Int32, Int32?, Int32?}
  headers["Connection"] = "close"
  uri = URI.parse(rig.base)
  socket = OnChannel.socket(uri.hostname.not_nil!, uri.port.not_nil!)
  begin
    HTTP::Request.new("GET", path, headers).to_io(socket)
    socket.flush
    head = Bytes.new(64 * 1024)
    String.new(head[0, socket.read(head)]).should start_with("HTTP/1.1 200")
    rig.control.call("hide-code", {"name" => "a"})
    list = rcu(rig, "code-uses", "a")
    {list.showing, list.browsers, list.links, list.sending}
  ensure
    socket.close rescue nil
  end
end

describe "a router notebook's code uses" do
  it "lists each notebook's own, and clears only the lines named" do
    with_pair_rig do |rig|
      code = rig.code("a")
      rcu_get(rig, "a", code).should eq(200)
      rcu(rig, "code-uses", "b").lines.should be_empty
      list = rcu(rig, "code-uses", "a")
      list.lines.map { |line| {line.kind, line.address, line.count} }.should eq([{"fetched", "127.0.0.1", 1}])
      list.showing.should be_true
      list.browsers.should eq(0)

      rcu_get(rig, "a", code).should eq(200)
      left = rcu(rig, "clear-code-uses", "a", rcu_seen(list))
      left.lines.map { |line| {line.kind, line.count} }.should eq([{"fetched", 1}])
      rcu(rig, "clear-code-uses", "a", rcu_seen(left)).lines.should be_empty
      expect_raises(Burl::Router::Refused, "12:3,15:1") { rcu(rig, "clear-code-uses", "a", "all") }
    end
  end

  it "keeps them when the notebook is served again" do
    with_pair_rig do |rig|
      rcu_get(rig, "a", rig.code("a")).should eq(200)
      rig.control.call("set-receive", {"name" => "a", "on" => "true"})
      rcu(rig, "code-uses", "a").lines.size.should eq(1)
      rig.control.call("pause", {"name" => "a"})
      rcu(rig, "code-uses", "a").lines.size.should eq(1)
    end
  end

  it "ends access by code to that notebook, and leaves a linked key and the other notebook alone" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      rig.cli("accept", ticket.id)[0].should eq(0)
      codes = {"a" => rig.code("a"), "b" => rig.code("b")}
      codes.each { |name, code| rcu_get(rig, name, code).should eq(200) }
      list = rcu(rig, "code-uses", "a")

      after = rcu(rig, "end-code-access", "a", rcu_seen(list))
      after.lines.should be_empty
      after.showing.should be_false
      after.browsers.should eq(0)
      rcu_get(rig, "a", codes["a"]).should eq(401)
      rcu_get(rig, "b", codes["b"]).should eq(200)
      rig.signed_roots("a").should eq({200, nil})
      rcu(rig, "code-uses", "a").lines.should be_empty
      rcu(rig, "code-uses", "b").lines.size.should eq(1)
    end
  end

  it "takes away that notebook's requests that wait for Allow, and no other notebook's" do
    with_pair_rig do |rig|
      {"a", "b"}.each { |name| rig.ask(name) }
      list = rcu(rig, "code-uses", "a")
      list.requests.should eq(1)
      rcu(rig, "end-code-access", "a", rcu_seen(list)).requests.should eq(0)
      rcu(rig, "code-uses", "b").requests.should eq(1)
    end
  end

  it "says nothing for a request a linked key signed" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      rig.cli("accept", ticket.id)[0].should eq(0)
      rcu(rig, "clear-code-uses", "a", rcu_seen(rcu(rig, "code-uses", "a")))
      rig.control.call("hide-code", {"name" => "a"})
      rig.signed_roots("a").should eq({200, nil})
      list = rcu(rig, "code-uses", "a")
      list.lines.should be_empty
      {list.showing, list.browsers, list.links, list.sending}.should eq({false, 0, 0, 0})
    end
  end

  it "has a download by code left to end after the code stopped, and not one a linked key signed" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      path = rcu_large(rig, "a")
      rcu_during(rig, path, rcu_signed(rig, path)).should eq({false, 0, 0, 0})
      by_code = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => rig.code("a")}
      rcu_during(rig, path, by_code).should eq({false, 0, 0, 1})
    end
  end
end
