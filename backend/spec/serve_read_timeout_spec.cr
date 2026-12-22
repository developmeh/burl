require "./spec_helper"
require "../src/burl/phone_engine"

# READTIMEOUT (plan 247; the break pass on 34d819f14, F1): every socket the
# host accepts carries a per-read limit (`Serve::TimedServer`), so a
# stalled request line, header or body is closed, and a slow upload that
# keeps moving is not. Helpers are prefixed `srt_`, since every backend
# spec shares one binary.

private def srt_home(read_timeout : Time::Span, notes : Int32 = 0, &)
  with_test_db do |home|
    made = Burl::Notes.new(home.db)
    active = made.create(nil, "Active", body: "one")
    notes.times do |i|
      made.create(active.id, "Child #{i}", body: (1..200).map { |n| "line #{n} of child #{i}, padded to a realistic length" }.join('\n'))
    end
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, receive_enabled: true,
        forks_enabled: true, read_timeout: read_timeout)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active
      ensure
        host.close
      end
    end
  end
end

# A raw connection to `host` that sends `head` and then nothing. Answers
# whether the host closed it within `wait`: "closed" (it ended, with or
# without an answer first), or "open" when it was still waiting.
private def srt_stall(host : Burl::Serve::Host, head : String, wait : Time::Span) : String
  uri = URI.parse(host.base_url)
  socket = OnChannel.socket(uri.host.not_nil!, uri.port.not_nil!)
  socket.read_timeout = wait
  begin
    socket << head
    socket.flush
    socket.gets_to_end
    "closed"
  rescue IO::TimeoutError
    "open"
  rescue IO::Error
    "closed"
  ensure
    socket.close
  end
end

describe "the host's read timeout (READTIMEOUT)" do
  # Predicted: a request line with no end to its headers is closed once
  # the limit passes; the control, a host with a 30 s limit, still holds
  # the same connection open after 3 s.
  it "closes a connection whose headers stall" do
    head = "GET /roots HTTP/1.1\r\nHost: localhost\r\n"
    srt_home(1.second) { |_, host, _, _| srt_stall(host, head, 3.seconds).should eq("closed") }
    srt_home(30.seconds) { |_, host, _, _| srt_stall(host, head, 3.seconds).should eq("open") }
  end

  # Predicted: a code exchange, whose body is read before any credential
  # (it is the credential), that stops after a few bytes is closed once
  # the limit passes; the control holds it open.
  it "closes a connection whose body stalls, before any credential" do
    head = "POST /session HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: 500\r\n\r\ncode=12"
    srt_home(1.second) { |_, host, _, _| srt_stall(host, head, 3.seconds).should eq("closed") }
    srt_home(30.seconds) { |_, host, _, _| srt_stall(host, head, 3.seconds).should eq("open") }
  end

  # Predicted: a body sent a byte every 0.3 s takes about 6 s in all, six
  # times the limit, and is answered 200, because no single read waits a
  # whole second.
  it "lets a slow upload that keeps moving complete" do
    srt_home(1.second) do |_, host, gate, _|
      body = %({"want":[],"held":[]})
      uri = URI.parse(host.base_url)
      socket = OnChannel.socket(uri.host.not_nil!, uri.port.not_nil!)
      socket.read_timeout = 10.seconds
      begin
        started = Time.instant
        socket << "POST /sync/tree HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\n" \
                  "#{Burl::Serve::Host::CODE_HEADER}: #{gate.code}\r\nContent-Length: #{body.bytesize}\r\n\r\n"
        socket.flush
        body.each_char do |c|
          sleep 0.3.seconds
          socket << c
          socket.flush
        end
        line = socket.gets || ""
        (Time.instant - started).should be > 5.seconds
        line.should contain(" 200 ")
      ensure
        socket.close
      end
    end
  end

  # The phone's long `/sync` pull (burl-coordinator, 2026-11-29): home
  # writes the answer and reads nothing meanwhile, so the limit never
  # binds it. Predicted: with a 1 s limit, a first pull and a diff sync of
  # a 200-note notebook both complete, and the two take longer than the
  # limit, so the limit had the chance to bind. Their time prints with
  # SRT_TIMES=1.
  it "never cuts off a phone's pull, however long it runs" do
    with_scratch_path(".app") do |app|
      Burl::PhoneEngine.home!(app)
      srt_home(1.second, notes: 200) do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        started = Time.instant
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          10.times do |i|
            Burl::Notes.new(home.db).append_body(active.id, "home edit #{i}")
            home.save
          end
          engine.sync(host.base_url, gate.code, active.stable_id)
          took = Time.instant - started
          STDERR.puts "srt times: pull and sync #{took.total_seconds.round(2)} s, #{File.size(path)} bytes" if ENV["SRT_TIMES"]?
          took.should be > 1.second
          Burl::Notes.new(engine.db.db).all.count { |n| n.title.starts_with?("Child ") }.should eq(200)
        ensure
          engine.close
        end
      end
    end
  end
end
