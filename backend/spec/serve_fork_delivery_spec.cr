require "./spec_helper"
require "../src/burl/serve"

# Plan 1507, orphaned forks: a fork home served but provably never
# delivered is forgotten at once. Home records and pins a fork before it
# streams the body, so a download that broke left one fork no device
# holds (one orphan per broken download, found by FIX RETIRE's spec).
# "Provably" is the coordinator's line (2026-11-23): fewer bytes written
# than the body's length. A failure after every byte left (the last
# flush, the close) is "maybe delivered" and keeps the fork.

# An IO that takes `limit` bytes and then refuses, as a socket does
# once the phone has hung up.
private class RefusingIO < IO
  getter taken = 0_i64

  def initialize(@limit : Int64, @fail_on_close = false)
  end

  def read(slice : Bytes) : Int32
    raise IO::Error.new("write-only")
  end

  def write(slice : Bytes) : Nil
    raise IO::Error.new("Error writing to socket: Broken pipe") if @taken + slice.size > @limit
    @taken += slice.size
  end

  def close : Nil
    raise IO::Error.new("Error writing to socket: Connection reset by peer") if @fail_on_close
  end
end

private def with_logging_host(body_bytes : Int32, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    # Random hex so the fork's file is about this big: larger than what
    # loopback's socket buffers absorb, so a hang-up mid-body is seen by
    # home's writes rather than swallowed by the kernel.
    big = notes.create(nil, "Big", body: Random.new(7).hex(body_bytes // 2))
    home.save
    gate = Burl::Serve::Gate.new
    log = IO::Memory.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: log, receive_enabled: true, forks_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, big, log
      ensure
        host.close
      end
    end
  end
end

# The phone's side, by hand: ask for the fork, read the status line and
# headers, take `keep` bytes of the body, then hang up. Returns the copy id.
private def fork_and_hang_up(host, gate, note : Burl::Note, keep : Int32) : String
  uri = URI.parse(host.base_url)
  socket = TCPSocket.new(uri.host.not_nil!, uri.port.not_nil!)
  socket.print "POST #{Burl::Serve::Host::FORK_ROUTE}?note=#{note.stable_id} HTTP/1.1\r\n" \
               "Host: #{uri.host}\r\n#{Burl::Serve::Host::CODE_HEADER}: #{gate.code}\r\n" \
               "Content-Length: 0\r\nConnection: close\r\n\r\n"
  socket.flush
  head = [] of String
  while (line = socket.gets(chomp: true)) && !line.empty?
    head << line
  end
  head.first.should contain("200")
  copy_id = head.compact_map { |h| h.lchop?("#{Burl::Serve::Host::COPY_HEADER}: ") }.first
  socket.read_fully(Bytes.new(keep)) if keep > 0
  socket.close # with the rest unread: Linux answers the next write with a reset
  copy_id
end

private def held?(home : Burl::Database, copy_id : String) : Bool
  home.db.query_one?("SELECT 1 FROM published_copies WHERE copy_id = :id", copy_id, as: Int64) == 1 ||
    home.db.query_one?("SELECT 1 FROM merkle_roots WHERE name = :n", "fork:#{copy_id}", as: Int64) == 1
end

# Home answers in its own fiber; give it until `deadline` to finish.
private def settle(deadline = 5.seconds, &cond : -> Bool) : Bool
  stop = Time.monotonic + deadline
  until cond.call
    return false if Time.monotonic > stop
    sleep 20.milliseconds
  end
  true
end

describe "A fork the phone never received is forgotten at home (plan 1507, orphaned forks)" do
  it "forgets the fork, its row and its pin, when the phone hangs up mid-body, and says so" do
    with_logging_host(16 * 1024 * 1024) do |home, host, gate, big, log|
      copy_id = fork_and_hang_up(host, gate, big, keep: 64 * 1024)
      settle { !held?(home, copy_id) }.should be_true
      settle { log.to_s.includes?("not delivered") }.should be_true
      log.to_s.should match(/fork #{copy_id} not delivered: the download broke at \d+ of \d+ bytes; forgotten/)
    end
  end

  it "keeps a fork the phone read to the end (the control)" do
    with_logging_host(16 * 1024 * 1024) do |home, host, gate, big, log|
      response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?note=#{big.stable_id}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      response.status_code.should eq(200)
      copy_id = response.headers[Burl::Serve::Host::COPY_HEADER]
      response.body.bytesize.should be > 16 * 1024 * 1024
      held?(home, copy_id).should be_true
      log.to_s.should_not contain("not delivered")
    end
  end
end

describe Burl::Serve::ForkDelivery do
  it "counts what was taken when a write is refused, short of the whole" do
    from = IO::Memory.new(Bytes.new(200_000, 1_u8))
    to = RefusingIO.new(100_000)
    short = expect_raises(Burl::Serve::ForkDelivery::Short) { Burl::Serve::ForkDelivery.copy(from, to) }
    short.written.should eq(to.taken)
    short.written.should be < 200_000
    short.cause.should be_a(IO::Error)
  end

  it "is not short when every byte was taken and only the close fails (maybe delivered: kept)" do
    from = IO::Memory.new(Bytes.new(200_000, 1_u8))
    to = RefusingIO.new(200_000, fail_on_close: true)
    Burl::Serve::ForkDelivery.copy(from, to).should eq(200_000)
    expect_raises(IO::Error, /reset by peer/) { to.close }
  end
end
