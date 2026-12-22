require "./spec_helper"
require "../src/burl/serve"
require "compress/gzip"

# `Serve::Client` gives up on a host that goes silent (plan 412 backlog,
# "The check has a read timeout"). A host that accepts the connection and
# never answers used to hold the caller for good. The limit is per read,
# so a host that keeps sending, however slowly, still completes.

# Runs the block in a fiber and gives up on it after `within`, so a client
# that hangs fails the example instead of hanging the suite.
private def idle_watchdog(within : Time::Span, work : -> T) : T? forall T
  done = Channel(T).new(1)
  spawn { done.send(work.call) }
  select
  when value = done.receive
    value
  when timeout(within)
    nil
  end
end

private def with_idle_limit(limit : Time::Span, &)
  saved = Burl::Serve::Client.idle_timeout
  Burl::Serve::Client.idle_timeout = limit
  begin
    yield
  ensure
    Burl::Serve::Client.idle_timeout = saved
  end
end

ROOTS_JSON = %({"live":"abc","roots":[{"name":"main","hash":"h1","kind":"live","created_at":"2026-11-24T00:00:00Z"}]})

describe "Burl::Serve::Client idle limit" do
  it "returns the no-answer refusal from a host that accepts and never answers" do
    server = TCPServer.new("127.0.0.1", 0)
    held = [] of TCPSocket
    accept_done = Channel(Nil).new(1)
    spawn do
      while client = server.accept?
        held << client
      end
      accept_done.send(nil)
    end
    begin
      with_idle_limit(300.milliseconds) do
        url = "http://127.0.0.1:#{server.local_address.port}"
        outcome = idle_watchdog(5.seconds, -> do
          begin
            Burl::Serve::Client.roots(url, "code")
            "answered"
          rescue ex : Burl::Serve::Client::Unreachable
            "unreachable"
          rescue ex
            ex.class.name
          end
        end)
        outcome.should eq("unreachable")
      end
    ensure
      # Close the server, join the accept fiber, and only then close what it
      # held, so no fiber touches a socket after the example returns.
      server.close
      accept_done.receive
      held.each(&.close)
    end
  end

  it "waits on a host that keeps sending, even when the whole answer takes longer than the limit" do
    server = TCPServer.new("127.0.0.1", 0)
    # One connection, accepted once and served in this fiber. An accept loop
    # that spawns a handler per connection crashes the process (signal 11 in
    # Buffered#close, Crystal 1.21) when the listener is closed while the
    # loop is parked in accept?; accepting once never parks there. The
    # example joins the fiber, then closes the socket and the listener.
    served = Channel(OpenSSL::SSL::Socket::Server?).new(1)
    spawn do
      client = server.accept?.try { |tcp| StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate) }
      begin
        if client
          # Drain the request head, then answer one byte per 100 ms: 15x the
          # 300 ms limit in total, never silent for as long as the limit.
          while (line = client.gets) && !line.strip.empty?
          end
          client << "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{ROOTS_JSON.bytesize}\r\n\r\n"
          client.flush
          ROOTS_JSON.each_byte do |byte|
            client.write_byte(byte)
            client.flush
            sleep 100.milliseconds
          end
        end
      rescue IO::Error
        # The client went away first; nothing left to send.
      ensure
        served.send(client)
      end
    end
    begin
      with_idle_limit(300.milliseconds) do
        url = "http://127.0.0.1:#{server.local_address.port}"
        began = Time.instant
        answer = idle_watchdog(20.seconds, -> { Burl::Serve::Client.roots(url, "code").live })
        answer.should eq("abc")
        (Time.instant - began).should be > 300.milliseconds
      end
    ensure
      client = served.receive
      client.try(&.close)
      server.close
    end
  end
end

# Plan 247, WIRECOMPRESS: the limit is per read of the socket, and a gzip
# stream is read the same way, so a compressed body that keeps arriving
# never meets it and one that stops does. A stub host stands in so the
# gaps are exact.
private def gzip_stub(stall_after : Int32?, &)
  raw = ("hello burl " * 400).to_slice
  zipped = IO::Memory.new
  Compress::Gzip::Writer.open(zipped) { |gz| gz.write(raw) }
  wire = zipped.to_slice
  digest = Digest::SHA256.new.update(raw).final.hexstring
  server = TCPServer.new("127.0.0.1", 0)
  served = Channel(OpenSSL::SSL::Socket::Server?).new(1)
  spawn do
    client = server.accept?.try { |tcp| StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate) }
    begin
      if client
        while (line = client.gets) && !line.strip.empty?
        end
        client << "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n" \
                  "Content-Encoding: gzip\r\nTransfer-Encoding: chunked\r\n" \
                  "ETag: \"#{digest}\"\r\nX-Burl-Sha256: #{digest}\r\n" \
                  "X-Burl-Raw-Length: #{raw.size}\r\n\r\n"
        client.flush
        sent = 0
        wire.each_slice(8) do |piece|
          break if (limit = stall_after) && sent >= limit
          client << piece.size.to_s(16) << "\r\n"
          client.write(Bytes.new(piece.to_unsafe, piece.size))
          client << "\r\n"
          client.flush
          sent += 1
          sleep 100.milliseconds
        end
        if stall_after
          # Silent, connection held open, for longer than the limit.
          sleep 1.second
        else
          client << "0\r\n\r\n"
          client.flush
        end
      end
    rescue IO::Error
    ensure
      served.send(client)
    end
  end
  begin
    yield "http://127.0.0.1:#{server.local_address.port}", raw.size.to_i64
  ensure
    served.receive.try(&.close)
    server.close
  end
end

describe "Serve::Client idle limit on a gzip stream (WIRECOMPRESS)" do
  it "completes a compressed body that trickles in for longer than the limit" do
    gzip_stub(nil) do |url, raw_size|
      with_idle_limit(300.milliseconds) do
        with_scratch_path do |path|
          done = idle_watchdog(20.seconds, -> { Burl::Serve::Client.fetch(url, "code", path).bytes })
          done.should eq(raw_size)
        end
      end
    end
  end

  it "gives up on a compressed body that goes silent part-way" do
    gzip_stub(3) do |url, _raw_size|
      with_idle_limit(300.milliseconds) do
        with_scratch_path do |path|
          outcome = idle_watchdog(10.seconds, -> do
            begin
              Burl::Serve::Client.fetch(url, "code", path)
              "completed"
            rescue ex : Burl::Serve::Client::Error
              "stopped"
            rescue ex
              ex.class.name
            end
          end)
          outcome.should eq("stopped")
        end
      end
    end
  end
end
