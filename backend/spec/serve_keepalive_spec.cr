require "./spec_helper"
require "../src/burl/serve"

# Plan 412, Serve keep-alive. A host that is building a fork or merging a
# Send writes something every `keepalive_interval`, and a client with an
# idle limit waits for the whole job. A host that goes quiet in the middle
# of one still times out. An older host or client behaves as before.
#
# The slow work is `Host#work_probe`, a sleep standing in for a build; the
# intervals and the client's limit are shortened to milliseconds.

WORK_FOR       = 900.milliseconds
BEAT           = 100.milliseconds
CLIENT_LIMIT   = 300.milliseconds
SILENT_FOR     = 3.seconds
WATCHDOG_AFTER = 10.seconds

private def watched(within : Time::Span, work : -> T) : T? forall T
  done = Channel(T).new(1)
  spawn do
    done.send(work.call)
  rescue ex
    # Surfaces as nil, which every example reads as "hung or failed".
    STDERR.puts "keepalive spec: #{ex.class}: #{ex.message}"
    done.close
  end
  select
  when value = done.receive?
    value
  when timeout(within)
    nil
  end
end

private def with_limit(limit : Time::Span, &)
  saved = Burl::Serve::Client.idle_timeout
  Burl::Serve::Client.idle_timeout = limit
  begin
    yield
  ensure
    Burl::Serve::Client.idle_timeout = saved
  end
end

# A real host with something to fork, whose build and merge each take
# `work` and that writes a filler line every `beat`.
private def slow_home(work : Time::Span = WORK_FOR, beat : Time::Span = BEAT, blocking : Bool = false, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "line")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil,
        receive_enabled: true, forks_enabled: true)
      host.keepalive_interval = beat
      # `blocking` holds the whole thread, as a synchronous merge does.
      host.work_probe = blocking ? -> { stop = Time.instant + work; (while Time.instant < stop; end); nil } : -> { sleep work }
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate, active
      ensure
        host.close
      end
    end
  end
end

# What the wire carried for one POST, read line by line off a raw socket:
# each line with the time it arrived.
private def raw_post(host, gate, path : String, keepalive : Bool) : Array({Time::Span, String})
  uri = URI.parse(host.base_url)
  socket = OnChannel.socket(uri.hostname.not_nil!, uri.port.not_nil!)
  socket.read_timeout = 8.seconds
  begin
    socket << "POST #{path} HTTP/1.1\r\nHost: #{uri.host}:#{uri.port}\r\n"
    socket << "#{Burl::Serve::Host::CODE_HEADER}: #{gate.code}\r\n"
    socket << "#{Burl::Serve::Host::KEEPALIVE_HEADER}: 1\r\n" if keepalive
    socket << "Content-Length: 0\r\nConnection: close\r\n\r\n"
    socket.flush
    began = Time.instant
    lines = [] of {Time::Span, String}
    while (line = socket.gets(chomp: true))
      lines << {Time.instant - began, line}
      break if line.empty?
    end
    lines
  ensure
    socket.close
  end
end

# A host that is not one: it reads one request, writes `script`, and holds
# the connection quiet for `SILENT_FOR` after it.
private def stub_host(script : String, pause_before : Time::Span = 0.seconds,
                      silent_after : Bool = true, &)
  server = TCPServer.new("127.0.0.1", 0)
  served = Channel(OpenSSL::SSL::Socket::Server?).new(1)
  spawn do
    client = server.accept?.try { |tcp| StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate) }
    begin
      if client
        length = 0
        while (line = client.gets) && !line.strip.empty?
          length = line.split(':', 2)[1].strip.to_i if line.downcase.starts_with?("content-length:")
        end
        client.read_fully(Bytes.new(length)) if length > 0
        sleep pause_before
        client << script
        client.flush
        sleep SILENT_FOR if silent_after
      end
    rescue IO::Error
      # The client gave up first.
    ensure
      served.send(client)
    end
  end
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
  ensure
    served.receive.try(&.close)
    server.close
  end
end

describe "Serve keep-alive: the host" do
  it "begins the answer at once and writes a filler line while it builds a fork" do
    slow_home do |host, gate, active|
      lines = raw_post(host, gate, "#{Burl::Serve::Host::FORK_ROUTE}?note=#{active.stable_id}", keepalive: true)
      lines.first[1].should eq("HTTP/1.1 200 OK")
      copy = lines.find { |_, line| line.starts_with?("#{Burl::Serve::Host::COPY_HEADER}:") }
      copy.should_not be_nil
      done_at = copy.not_nil![0]
      # The build was long, so the proof below has something to be early in.
      # A lower bound only: a stalled scheduler makes it later, never earlier.
      done_at.should be >= WORK_FOR - 100.milliseconds
      # The answer began, and filler followed, while the build was still
      # running. Ordering and counts, with no bound on any gap or on how soon:
      # the spec process can be stalled for a second on a loaded box, and a
      # clock bound on the largest gap failed there (batch CA's check).
      lines.first[0].should be < done_at - WORK_FOR / 2
      fillers = lines.select { |at, line| line.starts_with?("#{Burl::Serve::Host::WAIT_HEADER}:") && at < done_at }
      # A build of WORK_FOR / BEAT beats writes about that many; half of them
      # is a count a loaded box still meets and a host with no filler never does.
      fillers.size.should be >= (WORK_FOR / BEAT).to_i // 2
      fillers.first[0].should be < done_at - WORK_FOR / 2
    end
  end

  it "keeps writing while the work holds the whole scheduler thread, as a synchronous merge does" do
    slow_home(blocking: true) do |host, gate, active|
      lines = raw_post(host, gate, "#{Burl::Serve::Host::FORK_ROUTE}?note=#{active.stable_id}", keepalive: true)
      fillers = lines.count { |_, line| line.starts_with?("#{Burl::Serve::Host::WAIT_HEADER}:") }
      fillers.should be >= 5
    end
  end

  it "answers a request that did not ask exactly as it always did: nothing until the build is done" do
    slow_home do |host, gate, active|
      lines = raw_post(host, gate, "#{Burl::Serve::Host::FORK_ROUTE}?note=#{active.stable_id}", keepalive: false)
      lines.first[1].should eq("HTTP/1.1 200 OK")
      lines.first[0].should be >= WORK_FOR - 100.milliseconds
      lines.map(&.[1]).any?(&.starts_with?("#{Burl::Serve::Host::WAIT_HEADER}:")).should be_false
    end
  end

  it "still refuses before it has begun anything, with a real status" do
    slow_home do |host, gate, _active|
      lines = raw_post(host, gate, "#{Burl::Serve::Host::FORK_ROUTE}?note=no-such-note", keepalive: true)
      lines.first[1].should start_with("HTTP/1.1 404")
    end
  end
end

describe "Serve keep-alive: the client against a real host" do
  it "waits out a build longer than its idle limit" do
    slow_home do |host, gate, active|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |dest|
          forked = watched(WATCHDOG_AFTER, -> { Burl::Serve::Client.fork(host.base_url, gate.code, active.stable_id, dest) })
          forked.should_not be_nil
          File.exists?(dest).should be_true
        end
      end
    end
  end

  it "waits out a merge longer than its idle limit, and reads the host's answer" do
    slow_home do |host, gate, active|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |dest|
          Burl::Serve::Client.fork(host.base_url, gate.code, active.stable_id, dest)
          sent = watched(WATCHDOG_AFTER, -> { Burl::Serve::Client.send(host.base_url, gate.code, dest) })
          sent.should_not be_nil
        end
      end
    end
  end

  it "reads a refusal that came after the host began answering as the host's own sentence" do
    slow_home do |host, gate, _active|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |junk|
          File.write(junk, "this is not a burl file")
          outcome = watched(WATCHDOG_AFTER, -> do
            begin
              Burl::Serve::Client.send(host.base_url, gate.code, junk)
              "sent"
            rescue ex : Burl::Serve::Client::Refused
              "refused #{ex.status}"
            end
          end)
          outcome.to_s.should match(/\Arefused [45]\d\d\z/)
        end
      end
    end
  end
end

describe "Serve keep-alive: a host that goes quiet mid-build" do
  it "gives up on a fork after the idle limit, naming the host" do
    script = "HTTP/1.1 200 OK\r\nX-Burl-Wait: 1\r\n"
    stub_host(script) do |url|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |dest|
          began = Time.instant
          outcome = watched(WATCHDOG_AFTER, -> do
            begin
              Burl::Serve::Client.fork(url, "123456", "abc", dest)
              "completed"
            rescue ex : Burl::Serve::Client::Unreachable
              ex.message.to_s
            end
          end)
          outcome.to_s.should start_with("No answer from #{url}")
          (Time.instant - began).should be < SILENT_FOR
          File.exists?(dest).should be_false
        end
      end
    end
  end

  it "gives up on a Send after the idle limit, naming the host and saying it may have merged" do
    script = "HTTP/1.1 200 OK\r\nX-Burl-Wait: 1\r\n"
    stub_host(script) do |url|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |file|
          File.write(file, "payload")
          began = Time.instant
          outcome = watched(WATCHDOG_AFTER, -> do
            begin
              Burl::Serve::Client.send(url, "123456", file)
              "completed"
            rescue ex : Burl::Serve::Client::Dropped
              ex.message.to_s
            end
          end)
          outcome.to_s.should start_with("No answer from #{url}")
          (Time.instant - began).should be < SILENT_FOR
        end
      end
    end
  end
end

describe "Serve keep-alive: an older host, with this client" do
  it "keeps waiting for a fork whose host sent nothing yet, as before" do
    body = "fork bytes"
    digest = Digest::SHA256.new.update(body).final.hexstring
    script = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n" \
             "#{Burl::Serve::Host::COPY_HEADER}: c1\r\n#{Burl::Serve::Host::DIGEST_HEADER}: #{digest}\r\n" \
             "Content-Length: #{body.bytesize}\r\n\r\n#{body}"
    stub_host(script, pause_before: WORK_FOR, silent_after: false) do |url|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |dest|
          forked = watched(WATCHDOG_AFTER, -> { Burl::Serve::Client.fork(url, "123456", "abc", dest) })
          forked.try(&.copy_id).should eq("c1")
        end
      end
    end
  end

  it "keeps waiting for a Send's answer whose host sent nothing yet, as before" do
    json = %({"nothing_to_do":true,"detail":"already there"})
    script = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{json.bytesize}\r\n\r\n#{json}"
    stub_host(script, pause_before: WORK_FOR, silent_after: false) do |url|
      with_limit(CLIENT_LIMIT) do
        with_scratch_path do |file|
          File.write(file, "payload")
          sent = watched(WATCHDOG_AFTER, -> { Burl::Serve::Client.send(url, "123456", file) })
          sent.try(&.nothing_to_do).should be_true
        end
      end
    end
  end
end
