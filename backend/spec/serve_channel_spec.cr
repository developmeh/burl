require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/router"
require "./support/channel_client"
require "./identity_spec"

# Plan 2622, CH1: a computer answers on the channel (`HomeChannel`) at the
# port it serves on, beside plain HTTP. Helpers are prefixed `sch_`.

private SCH_LIMIT = 1.second

private class SchHome
  getter db : Burl::Database
  getter host : Burl::Serve::Host
  getter gate : Burl::Serve::Gate
  getter note : Burl::Note

  def initialize(@db, @host, @gate, @note)
  end

  def port : Int32
    @host.address.not_nil!.port
  end

  def code : HTTP::Headers
    HTTP::Headers{Burl::Serve::Host::CODE_HEADER => @gate.code}
  end
end

private def sch_home(read_timeout : Time::Span = 30.seconds, roots = nil, receive_cap : Int64? = nil, &)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(nil, "Active", body: "one")
    db.save
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
        home_root: -> { roots.try(&.first).as(Burl::Identity::Root?) }, pairing: true, read_timeout: read_timeout,
        max_receive_bytes: receive_cap || Burl::Serve::Host::MAX_RECEIVE_BYTES)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield SchHome.new(db, host, gate, note)
      ensure
        host.close
      end
    end
  end
end

# Whether the host closed `socket` within `wait`.
private def sch_closed?(socket : TCPSocket, wait : Time::Span) : Bool
  socket.read_timeout = wait
  socket.gets_to_end
  true
rescue IO::TimeoutError
  false
rescue IO::Error
  true
ensure
  socket.close
end

describe "a computer that serves, on the channel" do
  it "answers under its own host key, in TLS 1.3" do
    sch_home do |home|
      ChannelClient.open(home.port) do |socket|
        ChannelClient.key_of(socket).should eq(home.host.host_key.pair.public_key)
        socket.tls_version.should eq("TLSv1.3")
        answer = HTTP::Client.new(socket, "127.0.0.1", home.port).get("/roots", headers: home.code)
        answer.status_code.should eq(200)
        JSON.parse(answer.body)["live"].as_s.should_not be_empty
      end
    end
  end

  it "answers the same request with no channel as it does on it" do
    sch_home do |home|
      on = ChannelClient.get(home.port, "/roots", home.code)
      off = HTTP::Client.get("#{home.host.base_url}/roots", headers: home.code)
      {off.status_code, off.body}.should eq({on.status_code, on.body})
      HTTP::Client.get("#{home.host.base_url}/roots").status_code.should eq(401)
      ChannelClient.get(home.port, "/roots").status_code.should eq(401)
    end
  end

  # The control is the same handshake with no limit on the version.
  it "takes no version older than TLS 1.3" do
    sch_home do |home|
      older = OpenSSL::SSL::Context::Client.insecure
      older.verify_mode = OpenSSL::SSL::VerifyMode::NONE
      older.add_options(OpenSSL::SSL::Options::NO_TLS_V1_3)
      expect_raises(OpenSSL::SSL::Error) do
        OpenSSL::SSL::Socket::Client.new(TCPSocket.new("127.0.0.1", home.port), older, sync_close: true)
      end
      ChannelClient.open(home.port, &.tls_version).should eq("TLSv1.3")
    end
  end

  # An asker that kept a session would otherwise come back without the key
  # being proved again.
  it "hands out no session to come back with" do
    sch_home do |home|
      ChannelClient.open(home.port) do |socket|
        HTTP::Client.new(socket, "127.0.0.1", home.port).get("/")
        session = LibSSL.sch_get1_session(socket.@ssl)
        LibSSL.sch_session_is_resumable(session).should eq(0)
        LibSSL.sch_session_free(session)
      end
    end
  end

  it "closes a connection that says nothing, or stops partway through the handshake, at the read limit" do
    sch_home(SCH_LIMIT) do |home|
      {Bytes.empty, Bytes[0x16], Bytes[0x16, 0x03, 0x01, 0x02, 0x00, 0x01]}.each do |sent|
        socket = TCPSocket.new("127.0.0.1", home.port)
        socket.write(sent)
        socket.flush
        sch_closed?(socket, 5.seconds).should be_true
      end
    end
    sch_home(30.seconds) do |home|
      socket = TCPSocket.new("127.0.0.1", home.port)
      socket.write(Bytes[0x16, 0x03, 0x01])
      socket.flush
      sch_closed?(socket, 3.seconds).should be_false
    end
  end

  it "answers others while one connection says nothing and another stops in its handshake" do
    sch_home do |home|
      silent = TCPSocket.new("127.0.0.1", home.port)
      stopped = TCPSocket.new("127.0.0.1", home.port)
      stopped.write(Bytes[0x16, 0x03])
      stopped.flush
      begin
        ChannelClient.get(home.port, "/roots", home.code).status_code.should eq(200)
        HTTP::Client.get("#{home.host.base_url}/roots", headers: home.code).status_code.should eq(200)
      ensure
        silent.close
        stopped.close
      end
    end
  end

  it "goes on serving after bytes that are no handshake" do
    sch_home do |home|
      socket = TCPSocket.new("127.0.0.1", home.port)
      socket.write(Bytes[0x16] + Random.new(3).random_bytes(200))
      socket.flush
      sch_closed?(socket, 5.seconds).should be_true
      ChannelClient.get(home.port, "/roots", home.code).status_code.should eq(200)
    end
  end

  it "sends the rest of an attachment to an asker that has the start" do
    sch_home do |home|
      bytes = Random.new(5).random_bytes(300_000)
      Burl::Attachments.new(home.db.db).add(home.note.id, "a.bin", bytes)
      digest = Digest::SHA256.hexdigest(bytes)
      whole = ChannelClient.get(home.port, "/file/#{digest}", home.code)
      whole.body.to_slice.should eq(bytes)
      rest = ChannelClient.get(home.port, "/file/#{digest}", home.code.merge!({"Range" => "bytes=200000-", "If-Range" => %("#{digest}")}))
      rest.status_code.should eq(206)
      rest.headers["Content-Range"].should eq("bytes 200000-299999/300000")
      rest.body.to_slice.should eq(bytes[200_000..])
    end
  end

  it "writes its waiting lines while it builds a fork, and then the fork" do
    sch_home do |home|
      home.host.keepalive_interval = 50.milliseconds
      home.host.work_probe = -> { sleep 500.milliseconds }
      ChannelClient.open(home.port) do |socket|
        socket << "POST #{Burl::Serve::Host::FORK_ROUTE}?note=#{home.note.stable_id} HTTP/1.1\r\nHost: localhost\r\n" \
                  "#{Burl::Serve::Host::CODE_HEADER}: #{home.gate.code}\r\n#{Burl::Serve::Host::KEEPALIVE_HEADER}: 1\r\n" \
                  "Content-Length: 0\r\nConnection: close\r\n\r\n"
        socket.flush
        answer = HTTP::Client::Response.from_io(socket)
        answer.headers.get(Burl::Serve::Host::WAIT_HEADER).size.should be >= 3
        answer.headers[Burl::Serve::Host::STATUS_HEADER].should start_with("200")
        Digest::SHA256.hexdigest(answer.body).should eq(answer.headers[Burl::Serve::Host::DIGEST_HEADER])
      end
    end
  end

  it "takes an upload, and turns down one too large before its body is sent" do
    sch_home(receive_cap: 4096_i64) do |home|
      ChannelClient.open(home.port, 5.seconds) do |socket|
        socket << "POST /receive HTTP/1.1\r\nHost: localhost\r\n#{Burl::Serve::Host::CODE_HEADER}: #{home.gate.code}\r\n" \
                  "Content-Length: 4097\r\n\r\n"
        socket.flush
        HTTP::Client::Response.from_io(socket, ignore_body: true).status_code.should eq(413)
      end
    end
    sch_home do |home|
      copy = File.tempname("sch-copy", ".burl")
      begin
        home.db.publish_snapshot_to(copy)
        answer = ChannelClient.http(home.port, &.post("/receive", headers: home.code, body: File.read(copy)))
        answer.status_code.should eq(200)
        JSON.parse(answer.body)["nothing_to_do"].as_bool.should be_true
      ensure
        File.delete?(copy)
      end
    end
  end

  # Home gives out at most `PER_PEER` nonces to one address, so it still
  # reads the address on the channel, and reads the same one off it.
  it "knows the asker's address" do
    sch_home do |home|
      (Burl::Serve::Nonces::PER_PEER - 1).times { ChannelClient.get(home.port, "/nonce").status_code.should eq(200) }
      HTTP::Client.get("#{home.host.base_url}/nonce").status_code.should eq(200)
      ChannelClient.get(home.port, "/nonce").status_code.should eq(429)
    end
  end

  it "takes a signed request that names it by the key of the channel, and by the older one only off it" do
    agent = IdentitySpecAgent.new
    begin
      roots = {"home", "phone"}.map do |name|
        key = agent.keygen("ed25519", "sch_#{name}")
        agent.add(key)
        agent.root(key, name)
      end
      sch_home(roots: roots) do |home|
        Burl::WriteTransaction.open(home.db.db) { |conn| roots.each { |root| Burl::Identity.record_root!(conn, root) } }
        Burl::Identity::Link.sign_half!(home.db.db, agent.store.signer(roots[0]), roots[1].fingerprint)
        Burl::Identity::Link.sign_half!(home.db.db, agent.store.signer(roots[1]), roots[0].fingerprint)
        ask = ->(channel : Bool, named : String) do
          nonce = HTTP::Client.get("#{home.host.base_url}/nonce").body
          statement = Burl::Serve::SignedRequest.statement("GET", "/roots", Burl::Serve::SignedRequest::EMPTY_BODY, named, nonce)
          headers = Burl::Serve::SignedRequest.headers(roots[1].fingerprint, agent.store.signer(roots[1]).sign(statement), nonce)
          answer = channel ? ChannelClient.get(home.port, "/roots", headers) : HTTP::Client.get("#{home.host.base_url}/roots", headers: headers)
          answer.status_code
        end
        older = home.host.host_key.fingerprint
        key = home.host.host_key.pair.fingerprint
        ask.call(true, key).should eq(200)
        ask.call(true, older).should eq(401)
        ask.call(true, Burl::Serve::HostKeyPair.generate.fingerprint).should eq(401)
        ask.call(false, older).should eq(200)
        ask.call(false, key).should eq(401)
      end
    ensure
      agent.close
    end
  end

  # The marker is read off the connection, so nothing in a plain request
  # can stand for it.
  it "takes a plain request for one, whatever its headers say" do
    sch_home do |home|
      headers = home.code.merge!({"X-Forwarded-Proto" => "https", "Forwarded" => "proto=https", "Upgrade" => "TLS/1.3"})
      HTTP::Client.get("#{home.host.base_url}/roots", headers: headers).status_code.should eq(200)
      seen = [] of Bool
      server = Burl::Serve::TimedServer.new(5.seconds, home.host.host_key.pair, ->(context : HTTP::Server::Context) do
        seen << Burl::Serve::HomeChannel.carries?(context)
        nil
      end)
      port = server.bind_tcp("127.0.0.1", 0).port
      spawn { server.listen }
      Fiber.yield
      begin
        HTTP::Client.get("http://127.0.0.1:#{port}/", headers: headers)
        ChannelClient.get(port, "/")
      ensure
        server.close
      end
      seen.should eq([false, true])
    end
  end
end

lib LibSSL
  fun sch_get1_session = SSL_get1_session(ssl : SSL) : Void*
  fun sch_session_is_resumable = SSL_SESSION_is_resumable(session : Void*) : LibC::Int
  fun sch_session_free = SSL_SESSION_free(session : Void*) : Void
end
