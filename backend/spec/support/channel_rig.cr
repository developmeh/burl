require "../spec_helper"
require "file_utils"
require "../../src/burl/serve"
require "../../src/burl/phone_engine"

# What the channel's specs share (plan 2622, CH7 and CH8).
module ChannelRig
  def self.signer(name : String) : Burl::Identity::DeviceSigner
    key = OpenSSL::PKey::Ed25519.generate
    raw = key.raw_public_key
    root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
    Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
  end

  # A folder of its own for burl's files, where an address is pinned.
  def self.config(& : String ->)
    base = File.tempname("channel-rig")
    Dir.mkdir_p(base)
    ENV["XDG_CONFIG_HOME"] = base # put back by spec_helper's around_each
    begin
      yield base
    ensure
      FileUtils.rm_rf(base)
    end
  end

  record Home, db : Burl::Database, host : Burl::Serve::Host, gate : Burl::Serve::Gate, note : Burl::Note,
    signer : Burl::Identity::DeviceSigner, phone : Burl::Identity::DeviceSigner do
    def url : String
      host.base_url
    end

    def pair : Burl::Serve::HostKeyPair
      host.host_key.pair
    end

    def code : HTTP::Headers
      HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
    end

    # The phone's credential here, as a pairing keeps it.
    def signed : Burl::Serve::Client::Signed
      Burl::Serve::Client::Signed.new(phone, pair.fingerprint, "nixos")
    end
  end

  # A computer that serves one notebook, linked with `phone`, its key signed
  # unless `sign` is false.
  def self.home(mount : String = "", sign : Bool = true, host_key : Burl::Serve::HostKey = Burl::Serve::HostKey.generate, & : Home ->)
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Active", body: "What the phone holds.")
      db.save
      me, phone = signer("nixos"), signer("Galaxy S24")
      Burl::WriteTransaction.open(db.db) { |conn| {me, phone}.each { |one| Burl::Identity.record_root!(conn, one.root) } }
      Burl::Identity::Link.sign_half!(db.db, me, phone.root.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, phone, me.root.fingerprint)
      gate = Burl::Serve::Gate.new
      with_scratch_path(".spool") do |spool|
        Dir.mkdir_p(spool)
        host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
          home_root: -> { me.root.as(Burl::Identity::Root?) }, stopped: ->(_fp : String) { false }, pairing: true,
          host_key: host_key, mount: mount)
        spec_sign_key!(host, me) if sign
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          yield Home.new(db, host, gate, note, me, phone)
        ensure
          host.close
        end
      end
    end
  end
end

# Listens at an address, does with each connection what `answer` says, and
# keeps every byte that reached it.
class ByteKeeper
  # Every byte of each connection, in the order they were opened.
  getter kept = [] of IO::Memory

  # A burl from before the channel: `GET /nonce` is answered, and anything
  # else gets what Crystal's HTTP server says to what it cannot read.
  OLDER = ->(asked : String) do
    if asked.starts_with?("GET /nonce ") || asked.starts_with?("GET /n/recipes/nonce ")
      "HTTP/1.1 200 OK\r\nContent-Length: 32\r\nConnection: close\r\n\r\n#{Random::Secure.hex(16)}"
    else
      "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    end
  end

  # With `pair`, the connection is the channel, answered under it, and what
  # is kept is what an asker sent inside it. With `closes`, the connection
  # is closed once the answer is written, however much is still on its way.
  def self.open(answer : Proc(String, String) = OLDER, pair : Burl::Serve::HostKeyPair? = nil, closes : Bool = false,
                & : String, ByteKeeper ->)
    keeper = new
    server = TCPServer.new("127.0.0.1", 0)
    spawn do
      while tcp = server.accept?
        spawn keeper.keep(tcp, answer, pair, closes)
      end
    end
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{server.local_address.port}", keeper
    ensure
      server.close
    end
  end

  def keep(tcp : TCPSocket, answer : Proc(String, String), pair : Burl::Serve::HostKeyPair?, closes : Bool) : Nil
    @kept << (bytes = IO::Memory.new)
    tcp.read_timeout = 5.seconds
    io = pair ? StandIn.accept(tcp, pair) : tcp
    buffer = Bytes.new(64 * 1024)
    read = io.read(buffer)
    bytes.write(buffer[0, read])
    return if read == 0
    io << answer.call(bytes.to_s)
    io.flush
    return if closes
    # The rest, until the asker closes.
    while (read = io.read(buffer)) > 0
      bytes.write(buffer[0, read])
    end
  rescue IO::Error | OpenSSL::SSL::Error
  ensure
    tcp.close
  end

  # The connections that asked something in HTTP.
  def plain : Array(String)
    @kept.map(&.to_s).select(&.valid_encoding?).select { |text| text.matches?(/\A[A-Z]+ /) }
  end

  def includes?(text : String) : Bool
    @kept.any? { |bytes| contains?(bytes.to_slice, text.to_slice) }
  end

  private def contains?(bytes : Bytes, wanted : Bytes) : Bool
    return false if wanted.empty? || bytes.size < wanted.size
    (0..bytes.size - wanted.size).any? { |at| bytes[at, wanted.size] == wanted }
  end
end

# Passes bytes on between an asker and the computer at `upstream`, and cuts
# the connection for good once `up` bytes went that way, or `down` came back.
# With `first`, only that many connections are cut.
def with_cut(upstream : String, up : Int32? = nil, down : Int32? = nil, first : Int32 = Int32::MAX, &)
  port = URI.parse(upstream).port.not_nil!
  server = TCPServer.new("127.0.0.1", 0)
  spawn do
    taken = 0
    while asker = server.accept?
      home = TCPSocket.new("127.0.0.1", port)
      cut = (taken += 1) <= first
      spawn cut_pump(asker, home, cut ? up : nil)
      spawn cut_pump(home, asker, cut ? down : nil)
    end
  end
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
  ensure
    server.close
  end
end

private def cut_pump(from : TCPSocket, to : TCPSocket, limit : Int32?) : Nil
  buffer = Bytes.new(16 * 1024)
  passed = 0
  while (read = from.read(buffer)) > 0
    read = Math.min(read, limit - passed) if limit
    to.write(buffer[0, read])
    to.flush
    passed += read
    break if limit && passed >= limit
  end
rescue IO::Error
ensure
  # Both ways, so each side sees the connection gone.
  from.close rescue nil
  to.close rescue nil
end
