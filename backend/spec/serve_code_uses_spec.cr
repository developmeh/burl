require "./spec_helper"
require "digest/sha256"
require "../src/burl/serve"

# What a host writes down when a code lets a request in, and what End access
# ends (Paul, REVIEW 3026 item 4).

private alias HostKind = Burl::Serve::CodeUses::Kind
private alias Left = Burl::Serve::CodeUses::Access

private NOISE_BYTES = 48 * 1024 * 1024

# A host whose code shows, and the hash of an attachment too large for the
# sockets between it and a reader that stops reading.
private def scu_host(router : Bool = false, big : Bool = false, receive : Bool = false,
                     on_demand : Bool = true, &)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    size = big ? NOISE_BYTES : 16
    bytes = Random.new(7).random_bytes(size)
    Burl::Attachments.new(db.db).add(note.id, "a.bin", bytes)
    hash = Digest::SHA256.hexdigest(bytes)
    db.save
    gate = Burl::Serve::Gate.new(on_demand: on_demand)
    gate.show! if on_demand
    host = Burl::Serve::Host.new(db, gate, log: nil, router: router, receive_enabled: receive, forks_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, hash, db
    ensure
      # An example may have stopped it.
      host.close unless host.closed?
    end
  end
end

private def scu_code(gate : Burl::Serve::Gate) : HTTP::Headers
  HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
end

private def scu_sign_in(host : Burl::Serve::Host, gate : Burl::Serve::Gate) : HTTP::Headers
  signed_in = OnChannel.post("#{host.base_url}/session", form: {"code" => gate.code})
  HTTP::Headers{"Cookie" => signed_in.headers["Set-Cookie"].split(';').first}
end

private def scu_link(host : Burl::Serve::Host, cookie : HTTP::Headers) : HTTP::Headers
  link = OnChannel.get("#{host.base_url}/import-link", headers: cookie.dup).headers["Location"]
  HTTP::Headers{"Authorization" => "Bearer #{link.split('/').last.split('?').first}"}
end

private def scu_lines(host : Burl::Serve::Host) : Array({HostKind, String, Int32})
  host.code_uses.view.lines.map { |line| {line.kind, line.address, line.count} }
end

private def scu_get(host : Burl::Serve::Host, path : String, headers : HTTP::Headers) : Int32
  OnChannel.get("#{host.base_url}#{path}", headers: headers.dup).status_code
end

describe "what a host says was done with its code" do
  it "has an entry for every route a code opens, and for no other" do
    named = Burl::Serve::Host::CODE_USE_OF.keys
    none = Burl::Serve::Host::NO_CODE_ROUTES.to_a
    (named & none).should be_empty
    (named + none).sort.should eq(Burl::Serve::Host::ROUTES.sort)
  end

  it "says a fetch of the notebook, by the code, a browser's sign-in and its link alike" do
    scu_host do |host, gate, _|
      scu_get(host, "/burl", scu_code(gate)).should eq(200)
      cookie = scu_sign_in(host, gate)
      scu_get(host, "/burl", cookie).should eq(200)
      scu_get(host, "/burl", scu_link(host, cookie)).should eq(200)
      scu_lines(host).should eq([{HostKind::SignedIn, "127.0.0.1", 1}, {HostKind::Fetched, "127.0.0.1", 3}])
    end
  end

  it "says a part of it was fetched" do
    scu_host do |host, gate, hash|
      scu_get(host, "/file/#{hash}", scu_code(gate)).should eq(200)
      scu_get(host, "/titles", scu_code(gate)).should eq(200)
      scu_lines(host).should eq([{HostKind::FetchedPart, "127.0.0.1", 2}])
    end
  end

  it "says an address connected when it got no further, a request answered with an error too" do
    scu_host do |host, gate, _|
      scu_get(host, "/roots", scu_code(gate)).should eq(200)
      scu_get(host, "/file/#{"0" * 64}", scu_code(gate)).should eq(404)
      scu_lines(host).should eq([{HostKind::Connected, "127.0.0.1", 2}])
    end
  end

  it "says nothing for a wrong code, no code, or a code that does not show" do
    scu_host do |host, gate, _|
      right = scu_code(gate)
      wrong = gate.code == "000000" ? "000001" : "000000"
      scu_get(host, "/burl", HTTP::Headers{Burl::Serve::Host::CODE_HEADER => wrong}).should eq(401)
      scu_get(host, "/burl", HTTP::Headers.new).should eq(401)
      scu_get(host, "/", HTTP::Headers.new).should eq(200)
      gate.hide!
      scu_get(host, "/burl", right).should eq(401)
      host.code_uses.empty?.should be_true
    end
  end

  it "says changes were sent once they merged, from a browser's form too, and not for a copy with nothing new" do
    scu_host(receive: true) do |host, gate, _|
      copy = OnChannel.get("#{host.base_url}/burl", headers: scu_code(gate)).body
      host.code_uses.clear!(host.code_uses.view.seen)
      cookie = scu_sign_in(host, gate)
      cookie["Content-Type"] = "application/octet-stream"
      OnChannel.post("#{host.base_url}/receive", headers: cookie.dup, body: copy).status_code.should eq(200)
      scu_lines(host).map(&.[0]).should_not contain(HostKind::Sent)

      changed = File.tempname("burl-code-uses", ".burl")
      begin
        File.write(changed, copy)
        db = Burl::Database.open(changed)
        Burl::Notes.new(db.db).create(title: "New", body: "sent", parent_id: nil)
        db.save
        db.close
        OnChannel.post("#{host.base_url}/receive", headers: cookie.dup, body: File.read(changed)).status_code.should eq(200)
      ensure
        {"", "-wal", "-shm"}.each { |tail| File.delete?("#{changed}#{tail}") }
      end
      scu_lines(host).should contain({HostKind::Sent, "127.0.0.1", 1})
    end
  end

  it "says a browser asked to sign in where it waits for Allow" do
    scu_host(router: true) do |host, gate, _|
      scu_sign_in(host, gate)
      scu_lines(host).should eq([{HostKind::AskedToSignIn, "127.0.0.1", 1}])
    end
  end
end

# A download of `path` that is under way in the block, and is read no further.
private def scu_download(host : Burl::Serve::Host, path : String, headers : HTTP::Headers, &)
  headers["Connection"] = "close"
  uri = URI.parse(host.base_url)
  socket = OnChannel.socket(uri.hostname.not_nil!, uri.port.not_nil!)
  begin
    HTTP::Request.new("GET", path, headers).to_io(socket)
    socket.flush
    socket.read(Bytes.new(64 * 1024)).should be > 0
    yield
  ensure
    socket.close rescue nil
  end
end

private def scu_soon(&done : -> Bool) : Bool
  400.times do
    return true if done.call
    sleep 25.milliseconds
  end
  false
end

describe "a stopped host" do
  it "answers no new request on a connection from before, with a code, a sign-in or a link" do
    scu_host do |host, gate, _|
      cookie = scu_sign_in(host, gate)
      link = scu_link(host, cookie)
      gate.show!
      host.code_uses.clear!(host.code_uses.view.seen)
      code = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code(Time.utc + 30.seconds)}
      clients = {code, cookie, link}.map { |held| {OnChannel.new(URI.parse(host.base_url)), held} }
      begin
        clients.each { |client, _| client.get("/").status_code.should eq(200) }
        host.close
        gate.showing?.should be_false
        gate.show!
        clients.each { |client, held| client.get("/burl", held.dup).status_code.should eq(503) }
      ensure
        clients.each { |client, _| client.close }
      end
      host.code_uses.empty?.should be_true
    end
  end

  it "finishes a download that began before" do
    scu_host(big: true) do |host, gate, hash|
      OnChannel.get("#{host.base_url}/file/#{hash}", scu_code(gate)) do |response|
        response.status_code.should eq(200)
        host.close
        IO.copy(response.body_io, IO::Memory.new).should eq(NOISE_BYTES)
      end
    end
  end
end

# Another copy of the host's notebook, with a note of its own.
private def scu_sender(db : Burl::Database, &)
  path = File.tempname("burl-code-uses", ".burl")
  db.save_copy_to(path)
  sender = Burl::Database.open(path)
  begin
    Burl::Notes.new(sender.db).create(title: "Sent", body: "from there", parent_id: nil)
    sender.save
    yield sender
  ensure
    sender.close
    {"", "-wal", "-shm"}.each { |tail| File.delete?("#{path}#{tail}") }
  end
end

private SCU_SENDS = {
  "a file"  => ->(host : Burl::Serve::Host, code : String, sender : Burl::Database, held : Array(String)) { Burl::Serve::Client.send(host.base_url, code, sender.path); nil },
  "objects" => ->(host : Burl::Serve::Host, code : String, sender : Burl::Database, held : Array(String)) { Burl::Serve::Client.send_up(host.base_url, code, sender, held); nil },
}

# The probe runs once the reply is begun, before the merge.
describe "a send by code whose merge has not begun" do
  SCU_SENDS.each do |what, send|
    {
      "is merged when nothing ends it"      => {->(_host : Burl::Serve::Host) { nil }, true},
      "is not merged after End access"      => {->(host : Burl::Serve::Host) { host.end_code_access!; nil }, false},
      "is not merged once the host stopped" => {->(host : Burl::Serve::Host) { host.close; nil }, false},
    }.each do |says, (gesture, merged)|
      it "#{says}, sent as #{what}" do
        scu_host(receive: true) do |host, gate, _, db|
          scu_sender(db) do |sender|
            held = Burl::Merkle.new(db.db).roots.map(&.hash).uniq!
            asked = 0
            host.work_probe = -> { asked += 1; gesture.call(host); nil }
            begin
              send.call(host, gate.code, sender, held)
            rescue ex : Burl::Serve::Client::Error | IO::Error
              raise ex if merged
            end
            asked.should be > 0
            Burl::Notes.new(db.db).all.map(&.title).includes?("Sent").should eq(merged)
          end
        end
      end
    end
  end
end

describe "a large answer by code" do
  it "arrives byte for byte, with its length said first" do
    scu_host(big: true) do |host, gate, hash|
      OnChannel.get("#{host.base_url}/file/#{hash}", scu_code(gate)) do |response|
        response.status_code.should eq(200)
        response.headers["Content-Length"].should eq(NOISE_BYTES.to_s)
        response.headers["Transfer-Encoding"]?.should be_nil
        Digest::SHA256.new.update(response.body_io).final.hexstring.should eq(hash)
      end
    end
  end

  it "does not hold up another reader while its own has stopped reading" do
    scu_host(big: true) do |host, gate, hash|
      code = scu_code(gate)
      scu_download(host, "/file/#{hash}", code.dup) do
        answered = Channel(Int32).new(1)
        spawn { answered.send(scu_get(host, "/titles", code)) }
        select
        when status = answered.receive
          status.should eq(200)
        when timeout(5.seconds)
          fail "no answer in 5 seconds"
        end
        host.code_uses.sending.should eq(1)
      end
    end
  end
end

describe "what End access has left to end" do
  it "is a download under way after the code stopped, until it is over" do
    scu_host(big: true) do |host, gate, hash|
      scu_download(host, "/file/#{hash}", scu_code(gate)) do
        host.code_access_open.should eq(Left.new(true, sending: 1))
        gate.hide!
        host.code_access_open.should eq(Left.new(sending: 1))
      end
      # The reader hung up, so the answer failed.
      scu_soon { host.code_access_open == Left.new }.should be_true
    end
  end

  it "is a link not fetched yet, which ends with its code" do
    scu_host do |host, gate, _|
      scu_link(host, scu_sign_in(host, gate))
      host.code_access_open.links.should eq(1)
      gate.hide!
      host.code_access_open.should eq(Left.new)
    end
  end

  it "is not a request that was answered, with an error too" do
    scu_host do |host, gate, _|
      scu_get(host, "/file/#{"0" * 64}", scu_code(gate)).should eq(404)
      scu_get(host, "/burl", scu_code(gate)).should eq(200)
      scu_soon { host.code_access_open == Left.new(true) }.should be_true
    end
  end

  it "is not a router's sign-in that was rejected or signed out" do
    scu_host(router: true) do |host, gate, _|
      list = host.sign_ins.not_nil!
      scu_sign_in(host, gate)
      host.code_access_open.browsers.should eq(1)
      list.reject!(list.waiting.first.id).should be_true
      host.code_access_open.browsers.should eq(0)
      gate.end_access!
      gate.show!
      scu_sign_in(host, gate)
      list.allow!(list.waiting.first.id).should be_true
      host.code_access_open.browsers.should eq(1)
      list.sign_out!(list.signed_in.first.id).should be_true
      host.code_access_open.browsers.should eq(0)
    end
  end
end

describe "End access" do
  it "ends the code, a browser's sign-in and a link not fetched yet, also when a code shows again" do
    scu_host do |host, gate, _|
      code = scu_code(gate)
      cookie = scu_sign_in(host, gate)
      link = scu_link(host, cookie)
      host.code_access_open.should eq(Left.new(true, 1, 1))
      host.end_code_access!
      host.code_access_open.should eq(Left.new)
      2.times do
        {code, cookie}.each { |held| scu_get(host, "/burl", held).should eq(401) }
        {"/host", "/burl"}.each { |path| scu_get(host, path, link).should eq(410) }
        gate.show!
      end
      gate.code.should_not eq(code[Burl::Serve::Host::CODE_HEADER])
      scu_get(host, "/burl", scu_code(gate)).should eq(200)
    end
  end

  it "ends a link not fetched yet where the code always shows" do
    scu_host(on_demand: false) do |host, gate, _|
      link = scu_link(host, scu_sign_in(host, gate))
      scu_get(host, "/host", link).should eq(200)
      host.end_code_access!
      host.code_access_open.links.should eq(0)
      {"/host", "/burl"}.each { |path| scu_get(host, path, link).should eq(410) }
    end
  end

  it "stops a fetch under way, which then has fewer bytes than it was told" do
    scu_host(big: true) do |host, gate, hash|
      headers = scu_code(gate)
      headers["Connection"] = "close"
      uri = URI.parse(host.base_url)
      socket = OnChannel.socket(uri.hostname.not_nil!, uri.port.not_nil!)
      begin
        HTTP::Request.new("GET", "/file/#{hash}", headers).to_io(socket)
        socket.flush
        got = 0
        buffer = Bytes.new(64 * 1024)
        got += socket.read(buffer)
        host.end_code_access!
        while (count = (socket.read(buffer) rescue 0)) > 0
          got += count
        end
        got.should be > 0
        got.should be < NOISE_BYTES
      ensure
        socket.close rescue nil
      end
    end
  end

  it "keeps no sign-in for a code that was let in just before it" do
    gate = Burl::Serve::Gate.new(on_demand: true)
    gate.show!
    let_in = gate.access_number
    gate.admit(gate.code).admitted?.should be_true
    gate.end_access!
    gate.show!
    {true, false}.each do |outlasts|
      token = gate.mint_session(from: "192.0.2.7", outlasts: outlasts, let_in: let_in)
      gate.valid_session?(token, "192.0.2.7").should be_false
    end
    gate.sessions_open.should be_empty
    gate.valid_session?(gate.mint_session(from: "192.0.2.7"), "192.0.2.7").should be_true
  end

  it "makes a new code even at the same moment, and other digits for the 90 seconds after" do
    gate = Burl::Serve::Gate.new(on_demand: true)
    gate.show!
    at = Time.utc
    before = Array.new(4) { |i| gate.code(at + (i * 30).seconds) }
    gate.end_access!
    gate.show!
    before.each { |code| gate.admit(code, at).admitted?.should be_false }
    after = Array.new(4) { |i| gate.code(at + (i * 30).seconds) }
    (before & after).should be_empty
    gate.showing?.should be_true
  end

  it "ends a router's sign-ins, the one that waits and the one allowed" do
    scu_host(router: true) do |host, gate, _|
      allowed = scu_sign_in(host, gate)
      list = host.sign_ins.not_nil!
      list.allow!(list.waiting.first.id).should be_true
      scu_get(host, "/burl", allowed).should eq(200)
      gate.end_access!
      gate.show!
      scu_get(host, "/burl", allowed).should eq(401)
      waiting = scu_sign_in(host, gate)
      list.waiting.size.should eq(1)
      host.end_code_access!
      list.waiting.should be_empty
      list.signed_in.should be_empty
      scu_get(host, "/burl", waiting).should eq(401)
    end
  end
end
