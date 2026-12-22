require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

SEND_SPEC_SCHEMA_V0_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

# `burl-backend send`: one notebook sent to another machine's serve,
# which merges it through `POST /receive` (plan 412 F3 and plan 411
# SERVEPUSH, one gesture, ruled "Send" by Paul on 2026-11-16, REVIEW
# note 1317, draft slice P1).
#
# Every example drives the verb end to end over a real loopback socket,
# as `serve_spec.cr` does and for its reason: the check sandbox has
# only `lo`. Port 0 throughout.
#
# Each refusal is paired with the example that sends successfully, so
# "nothing changed at home" is never only absence. The first example
# shows the same setup does change home when nothing refuses.

# A config directory that is not the person's own. `serve_spec.cr`'s
# `with_config` says why: every CLI network verb pins what it connects
# to, in `known_hosts` under `XDG_CONFIG_HOME`.
private def send_config(&)
  base = File.tempname("burl-send-spec-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

private def send_title(db : Burl::Database, title : String) : Burl::Note?
  Burl::Notes.new(db.db).all.find { |note| note.title == title }
end

# Home holds a note to fork. It serves with receiving switched on, or
# off when `receive` is false, which is the configuration where a
# correct code is still not enough to write.
private def send_home(receive : Bool = true,
                      max_receive_bytes : Int64 = Burl::Serve::Host::MAX_RECEIVE_BYTES, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: "plan line")
    notes.create(plan.id, "Plan child", body: "child line")
    notes.create(nil, "Home only", body: "never forked")
    home.save

    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: receive,
      max_receive_bytes: max_receive_bytes)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield home, host, gate, plan
    ensure
      host.close
    end
  end
end

# A real fork of `plan`, written by `Fork.write!` as F1's dialog writes
# one, with one note made in it. Closed before the block runs, so the
# verb opens it the way a person's second machine would.
private def send_fork(home : Burl::Database, plan : Burl::Note, &)
  with_scratch_path do |fork_path|
    Burl::Fork.write!(home, plan.id, fork_path)
    fork = Burl::Database.open(fork_path)
    begin
      forked = send_title(fork, "Plan") || raise "the fork has no Plan"
      Burl::Notes.new(fork.db).create(forked.id, "Made in the fork", body: "sent home")
      fork.save
    ensure
      fork.close
    end
    yield fork_path
  end
end

# A code the gate refuses whenever the request lands: outside the five
# steps `Totp.valid?` can accept around now. `serve_spec.cr`'s
# `wrong_code` says why a single excluded code flaked.
private def send_wrong_code(gate : Burl::Serve::Gate) : String
  step = Burl::Totp.counter_at(Time.utc)
  window = (-2..2).map { |d| Burl::Totp.at_counter(gate.secret, step + d) }
  (0..999_999).each do |n|
    candidate = n.to_s.rjust(Burl::Totp::DIGITS, '0')
    return candidate unless window.includes?(candidate)
  end
  raise "every six-digit code is in a five-step window"
end

private def run_send(path : String, url : String, code : String) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(["send", path, url, "--code=#{code}"], stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def send_imports(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM imports").as(Int64)
end

describe "burl-backend send (plan 412 F3, REVIEW note 1317 P1)" do
  it "sends a fork home: the note made in the fork arrives under the forked note, and the fork file is unchanged" do
    send_config do
      send_home do |home, host, gate, plan|
        send_fork(home, plan) do |fork_path|
          fork_bytes = File.read(fork_path)
          send_title(home, "Made in the fork").should be_nil

          status, stdout, stderr = run_send(fork_path, host.base_url, gate.code)
          stderr.should be_empty
          status.should eq(Burl::CLI::OK)
          stdout.should contain("related: a merge would use base")
          stdout.should contain("the host merged it (import ")
          stdout.should contain("0 conflict(s) queued there")

          arrived = send_title(home, "Made in the fork") || raise "nothing arrived at home"
          arrived.parent_id.should eq(plan.id)
          # Sent as a snapshot: the fork's own file is byte for byte
          # what it was.
          File.read(fork_path).should eq(fork_bytes)
        end
      end
    end
  end

  it "refuses a host that shares no history before anything is sent" do
    send_config do
      send_home do |home, host, gate, _plan|
        with_test_db do |stranger|
          Burl::Notes.new(stranger.db).create(nil, "Elsewhere", body: "x")
          stranger.save
          root_before = home.merkle.root_hash
          imports_before = send_imports(home)

          status, _stdout, stderr = run_send(stranger.path, host.base_url, gate.code)
          status.should eq(Burl::CLI::REFUSED)
          # One refusal line, not the usage text, which also says "no shared
          # root" and made this pass on a build with no `send` verb at all.
          stderr.lines.size.should eq(1)
          stderr.should start_with("burl-backend: ")
          stderr.should contain("no shared root")
          # Refused on this side, by `/roots`, before the upload. The host's
          # own drain also says "no shared root", but as "the host answered
          # 409: ...", which is what a verb that skipped the check prints.
          # The receive-off example below shows that prefix does appear
          # when a refusal comes from the host.
          stderr.should_not contain("the host answered")
          home.merkle.root_hash.should eq(root_before)
          send_imports(home).should eq(imports_before)
          send_title(home, "Elsewhere").should be_nil
        end
      end
    end
  end

  it "passes on the host's refusal when receiving is switched off, and home is unchanged" do
    send_config do
      send_home(receive: false) do |home, host, gate, plan|
        send_fork(home, plan) do |fork_path|
          imports_before = send_imports(home)

          status, _stdout, stderr = run_send(fork_path, host.base_url, gate.code)
          status.should eq(Burl::CLI::REFUSED)
          stderr.should contain("receiving is disabled on this host")
          stderr.should contain("the host answered 403")
          send_title(home, "Made in the fork").should be_nil
          send_imports(home).should eq(imports_before)
        end
      end
    end
  end

  it "passes on the host's refusal of a wrong code, and home is unchanged" do
    send_config do
      send_home do |home, host, gate, plan|
        send_fork(home, plan) do |fork_path|
          wrong = send_wrong_code(gate)
          status, _stdout, stderr = run_send(fork_path, host.base_url, wrong)
          status.should eq(Burl::CLI::REFUSED)
          stderr.should contain("401")
          send_title(home, "Made in the fork").should be_nil
        end
      end
    end
  end

  it "says nothing was sent, in one line, when nothing is serving at the address" do
    send_config do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Here", body: "x")
        db.save
        before = File.read(db.path)
        # A port that was free a moment ago and has nothing on it now.
        server = TCPServer.new("127.0.0.1", 0)
        port = server.local_address.port
        server.close
        url = "http://127.0.0.1:#{port}"

        status, stdout, stderr = run_send(db.path, url, "123456")
        status.should eq(Burl::CLI::REFUSED)
        stdout.should be_empty
        stderr.lines.size.should eq(1)
        stderr.should contain("No answer from #{url}: nothing was sent")
        # Paul's item 4: the refusal names the route that needs no network.
        stderr.should contain("To bring #{File.basename(db.path)} there without the network")
        stderr.should contain("File > Import from a copy...")
        File.read(db.path).should eq(before)
      end
    end
  end

  # burl-support's F2 on 21b43c18: `Database.open` migrates an older
  # schema and saves, so sending a file an older burl wrote rewrote it.
  # A schema-0 file shares no history with anything, so the send is
  # refused, but the open happens first, and PATH has to come out of it
  # byte for byte as it went in.
  it "never writes PATH, even one an older burl wrote" do
    send_config do
      send_home do |_home, host, gate, _plan|
        with_scratch_path do |path|
          replay_sql_script(SEND_SPEC_SCHEMA_V0_SQL, into: path)
          DB.open("sqlite3://#{path}") do |raw|
            raw.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 1.0, 'Old', 'from an older burl')"
          end
          before = File.read(path)

          status, _stdout, stderr = run_send(path, host.base_url, gate.code)
          status.should eq(Burl::CLI::REFUSED)
          stderr.lines.size.should eq(1)
          File.read(path).should eq(before)
          {"-wal", "-shm"}.each { |suffix| File.delete?(path + suffix) }
        end
      end
    end
  end

  # burl-support's F1 on 21b43c18, measured: the host refuses a body too
  # large before reading it, and `HTTP::Client#post` met a reset writing
  # 64 MB and raised a raw `IO::Error`. 8 MB is well past loopback's
  # socket buffers, against a host that takes 4 KB. The answer is one
  # line: the host's 413 when it was read before the reset, or the
  # "nothing was merged" sentence when the reset lost it. Never the
  # reset itself.
  # Plan 247 slice B (design note 1930, "Up by diff"): send goes by diff,
  # the objects of PATH's live tree home's roots do not reach. Predicted:
  # the bytes it says it sent are well under a quarter of the file's, and
  # the note arrives; with the sync routes off, an older home, it sends
  # the whole snapshot, and the note arrives there too.
  it "sends by diff, and the whole snapshot to an older home" do
    {true, false}.each do |by_diff|
      send_config do
        send_home do |home, host, gate, plan|
          send_fork(home, plan) do |fork_path|
            host.sync_enabled = by_diff
            status, stdout, stderr = run_send(fork_path, host.base_url, gate.code)
            stderr.should be_empty
            status.should eq(Burl::CLI::OK)
            send_title(home, "Made in the fork").should_not be_nil
            bytes = (stdout.match(/sent (\d+) bytes/) || raise "no byte count in #{stdout.inspect}")[1].to_i64
            if by_diff
              bytes.should be < File.size(fork_path) // 4
            else
              bytes.should be > File.size(fork_path) // 2
            end
          end
        end
      end
    end
  end

  it "says in one line that a file too large was turned away, and home is unchanged" do
    send_config do
      send_home(max_receive_bytes: 4096_i64) do |home, host, gate, plan|
        send_fork(home, plan) do |fork_path|
          fork = Burl::Database.open(fork_path)
          begin
            forked = send_title(fork, "Plan") || raise "the fork has no Plan"
            Burl::Notes.new(fork.db).create(forked.id, "Large", body: Random.new(7).hex(4_000_000))
            fork.save
          ensure
            fork.close
          end
          File.size(fork_path).should be > 8_000_000
          imports_before = send_imports(home)

          status, _stdout, stderr = run_send(fork_path, host.base_url, gate.code)
          status.should eq(Burl::CLI::REFUSED)
          stderr.lines.size.should eq(1)
          stderr.should_not contain("reset")
          (stderr.includes?("the host answered 413") || stderr.includes?("nothing was merged there")).should be_true
          send_title(home, "Made in the fork").should be_nil
          send_imports(home).should eq(imports_before)
        end
      end
    end
  end

  it "names send in its usage" do
    stderr = IO::Memory.new
    Burl::CLI.run([] of String, IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
    stderr.to_s.should contain("burl-backend send PATH URL --code=NNNNNN")
  end
end

# A file of `size` bytes, to send as a body. What is in it does not
# matter here: these examples never reach a host that reads it.
private def send_body(size : Int32, &)
  with_scratch_path do |path|
    File.write(path, Random.new(11).random_bytes(size))
    yield path
  end
end

# A listener that does one thing to the first connection, then stops.
# `handle` gets the accepted socket. It runs in its own fiber, as a
# host's handler would.
private def send_raw_listener(handle : OpenSSL::SSL::Socket::Server ->, address : String = "127.0.0.1", &)
  server = TCPServer.new(address, 0)
  spawn do
    if tcp = server.accept?
      begin
        client = StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate)
        handle.call(client)
      ensure
        client ? (client.close rescue nil) : tcp.close
      end
    end
  end
  Fiber.yield
  begin
    shown = address.includes?(':') ? "[#{address}]" : address
    yield "http://#{shown}:#{server.local_address.port}"
  ensure
    server.close
  end
end

# Reads a request's head, and returns its Content-Length.
private def send_read_head(socket : OpenSSL::SSL::Socket::Server) : Int64
  length = 0_i64
  while line = socket.gets
    break if line.strip.empty?
    if line.downcase.starts_with?("content-length:")
      length = line.split(':', 2)[1].strip.to_i64
    end
  end
  length
end

describe "Burl::Serve::Client.send: which side of the upload a failure fell on (burl-support's F1)" do
  it "is Unreachable when nothing listens at the address" do
    send_body(1024) do |file|
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port
      server.close
      expect_raises(Burl::Serve::Client::Unreachable, "nothing was sent") do
        Burl::Serve::Client.send("http://127.0.0.1:#{port}", "123456", file)
      end
    end
  end

  # The host closes after reading only the head, as a host refusing
  # before the body does, but without writing an answer first. With
  # 8 MB unread, the close is a reset, and the client's write fails.
  it "is Interrupted, never 'may have merged', when the connection closes before the whole file went" do
    send_body(8_000_000) do |file|
      send_raw_listener(->(socket : OpenSSL::SSL::Socket::Server) { send_read_head(socket); nil }) do |url|
        expect_raises(Burl::Serve::Client::Interrupted, "nothing was merged there") do
          Burl::Serve::Client.send(url, "123456", file)
        end
      end
    end
  end

  # The host reads every byte and closes without answering, as a host
  # that drained and then died would look from here.
  it "is Dropped, saying the host may have merged it, when the whole file went and no answer came" do
    send_body(64 * 1024) do |file|
      read = Channel(Int64).new(1)
      reader = ->(socket : OpenSSL::SSL::Socket::Server) do
        length = send_read_head(socket)
        got = IO.copy(socket, File.open(File::NULL, "w"), length)
        read.send(got.to_i64)
        nil
      end
      send_raw_listener(reader) do |url|
        expect_raises(Burl::Serve::Client::Dropped, "It may have merged it") do
          Burl::Serve::Client.send(url, "123456", file)
        end
        # The control that the setup was what the name says: the
        # listener really did receive the whole body.
        read.receive.should eq(64 * 1024)
      end
    end
  end

  # The host answers early and then closes with the body unread. The
  # answer has to win over the failed write when it can be read.
  it "passes on an answer the host wrote before reading the body" do
    send_body(1024) do |file|
      early = ->(socket : OpenSSL::SSL::Socket::Server) do
        send_read_head(socket)
        socket << "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: 35\r\nConnection: close\r\n\r\nreceiving is disabled on this host\n"
        socket.flush
        nil
      end
      send_raw_listener(early) do |url|
        expect_raises(Burl::Serve::Client::Refused, "the host answered 403: receiving is disabled on this host") do
          Burl::Serve::Client.send(url, "123456", file)
        end
      end
    end
  end
end

describe "Burl::Serve::Client.send to an IPv6 literal (burl-support's G1)" do
  # `URI#host` keeps an IPv6 literal's brackets, and a socket opened with
  # it failed a lookup for "[::1]", which read as Unreachable from a host
  # that had just answered /roots. Pending, visibly, where the sandbox
  # has no IPv6 loopback, so a run there says it did not ask.
  it "connects to http://[::1]:PORT and reads the host's answer" do
    ipv6 = begin
      TCPServer.new("::1", 0).close
      true
    rescue Socket::Error
      false
    end
    pending!("no IPv6 loopback in this environment") unless ipv6

    answer = ->(socket : OpenSSL::SSL::Socket::Server) do
      length = send_read_head(socket)
      IO.copy(socket, File.open(File::NULL, "w"), length)
      body = %({"nothing_to_do":true,"detail":"already here"})
      socket << "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}"
      socket.flush
      nil
    end
    send_body(1024) do |file|
      send_raw_listener(answer, "::1") do |url|
        url.should start_with("http://[::1]:")
        sent = Burl::Serve::Client.send(url, "123456", file)
        sent.nothing_to_do.should be_true
        sent.detail.should eq("already here")
      end
    end
  end
end

describe "Burl::Serve::Client.send's progress and refusal detail (plan 412 F3-P2)" do
  # The Serve panel draws "sending n of total" from this hook, so it has
  # to count the whole file and name the file's size as the total.
  it "reports progress up to the file's size, and the host still receives every byte" do
    send_body(200_000) do |file|
      read = Channel(Int64).new(1)
      answer = ->(socket : OpenSSL::SSL::Socket::Server) do
        length = send_read_head(socket)
        got = IO.copy(socket, File.open(File::NULL, "w"), length)
        read.send(got.to_i64)
        body = %({"nothing_to_do":false,"import_id":"7c1e","conflict_count":2})
        socket << "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}"
        socket.flush
        nil
      end
      calls = [] of {Int64, Int64}
      send_raw_listener(answer) do |url|
        sent = Burl::Serve::Client.send(url, "123456", file,
          progress: ->(so_far : Int64, total : Int64) { calls << {so_far, total}; nil })
        sent.conflict_count.should eq(2)
        read.receive.should eq(200_000)
      end
      calls.size.should be > 1
      calls.last.should eq({200_000_i64, 200_000_i64})
      calls.map(&.[0]).should eq(calls.map(&.[0]).sort)
    end
  end

  it "keeps the host's sentence on its own in Refused#detail" do
    send_body(1024) do |file|
      early = ->(socket : OpenSSL::SSL::Socket::Server) do
        send_read_head(socket)
        socket << "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: 35\r\nConnection: close\r\n\r\nreceiving is disabled on this host\n"
        socket.flush
        nil
      end
      send_raw_listener(early) do |url|
        ex = expect_raises(Burl::Serve::Client::Refused) do
          Burl::Serve::Client.send(url, "123456", file)
        end
        ex.status.should eq(403)
        ex.detail.should eq("receiving is disabled on this host")
      end
    end
  end
end

describe "Burl::Serve::Client::Sent#line" do
  # The host declines a reordering when both sides reordered the same
  # note (#357), and this clause is how the sender learns their order did
  # not land. It is there exactly when the count is above zero, and a
  # "0 reordering(s) declined" never pads the line.
  it "names the reorderings the host declined, and only when it declined some" do
    merged = Burl::Serve::Client::Sent.new(bytes: 4096_i64, nothing_to_do: false, detail: nil,
      import_id: "7c1e", conflict_count: 1, reorders_declined: 2)
    merged.line.should eq("sent 4096 bytes; the host merged it (import 7c1e), " \
                          "1 conflict(s) queued there for its owner, 2 reordering(s) declined")

    none = merged.copy_with(reorders_declined: 0)
    none.line.should eq("sent 4096 bytes; the host merged it (import 7c1e), " \
                        "1 conflict(s) queued there for its owner")
  end
end
