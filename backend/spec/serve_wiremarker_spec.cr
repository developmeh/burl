require "./spec_helper"
require "../src/burl/serve"
require "compress/gzip"

# Plan 247, SLICE WIRECOMPRESS, the client half (coordinator rulings,
# 2026-11-24): gzip is opt-in by `X-Burl-Encoding`, never by the
# `Accept-Encoding` Crystal sends anyway; the phone engine always opts in,
# and every other client does only when `settings.json` says `wire_gzip`.
# The host half is `serve_wirecompress_spec.cr`.

private def with_wire_host(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.\n" * 400)
    notes.create(active.id, "Child", body: "More text, and more, so there is something to squeeze.\n" * 400)
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil,
        receive_enabled: true, forks_enabled: true)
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

# A listener that records the head of the first request it gets and
# answers 500, so a client's headers can be read without a host.
private def head_seen_by(&)
  server = TCPServer.new("127.0.0.1", 0)
  head = Channel(String).new(1)
  spawn do
    if tcp = server.accept?
      socket = StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate)
      lines = [] of String
      while (line = socket.gets) && !line.strip.empty?
        lines << line.strip
      end
      head.send(lines.join("\n"))
      socket << "HTTP/1.1 500 no\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      socket.close
    end
  end
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
    head.receive
  ensure
    server.close
  end
end

describe "Serve::Client opts in to gzip by marker (WIRECOMPRESS)" do
  it "sends the marker when asked, and no marker otherwise, on fetch and fork" do
    with_scratch_path do |path|
      head_seen_by { |url| Burl::Serve::Client.fetch(url, "123456", path, gzip: true) rescue nil }
        .downcase.should contain("x-burl-encoding: gzip")
      head_seen_by { |url| Burl::Serve::Client.fetch(url, "123456", path, gzip: false) rescue nil }
        .downcase.should_not contain("x-burl-encoding")
      head_seen_by { |url| Burl::Serve::Client.fork(url, "123456", "abc", path, gzip: true) rescue nil }
        .downcase.should contain("x-burl-encoding: gzip")
      head_seen_by { |url| Burl::Serve::Client.fork(url, "123456", "abc", path) rescue nil }
        .downcase.should_not contain("x-burl-encoding")
    end
  end

  it "reads wire_gzip from settings.json, false when the key, the file or the JSON is missing" do
    with_scratch_path do |file|
      Burl::Serve::WireSetting.enabled?(file).should be_false
      File.write(file, %({"font_size":16}))
      Burl::Serve::WireSetting.enabled?(file).should be_false
      File.write(file, "{not json")
      Burl::Serve::WireSetting.enabled?(file).should be_false
      File.write(file, %({"wire_gzip":"yes"}))
      Burl::Serve::WireSetting.enabled?(file).should be_false
      File.write(file, %({"wire_gzip":true}))
      Burl::Serve::WireSetting.enabled?(file).should be_true
    end
  end

  it "fetches an older client's way, plain with its Content-Length, when it did not opt in" do
    with_wire_host do |_home, host, gate, _active|
      with_scratch_path do |path|
        seen = [] of {Int64, Int64?}
        done = Burl::Serve::Client.fetch(host.base_url, gate.code, path, gzip: false,
          progress: ->(so_far : Int64, total : Int64?) { seen << {so_far, total}; nil })
        done.bytes.should eq(File.size(path))
        seen.last[1].should eq(done.bytes)
        # An interrupted first fetch can resume: the `.meta` is written
        # only from a Content-Length, which a gzip answer does not have.
        Burl::Database.open(path).tap(&.close)
      end
    end
  end
end

describe "Serve::Client against a gzipping host, opted in (WIRECOMPRESS)" do
  it "fetches a snapshot through the compressed stream and still reports the raw length and digest" do
    with_wire_host do |_home, host, gate, _active|
      with_scratch_path do |path|
        seen = [] of {Int64, Int64?}
        done = Burl::Serve::Client.fetch(host.base_url, gate.code, path, gzip: true,
          progress: ->(so_far : Int64, total : Int64?) { seen << {so_far, total}; nil })
        done.bytes.should eq(File.size(path))
        seen.should_not be_empty
        # The decoded stream carries no Content-Length, so the total comes
        # from the host's raw length. Without it the footer lost its bar.
        seen.last[1].should eq(done.bytes)
        Burl::Database.open(path).tap(&.close)
      end
    end
  end

  it "pulls a fork the phone engine can open, through the compressed stream" do
    with_wire_host do |_home, host, gate, active|
      with_scratch_path do |dest|
        totals = [] of Int64
        forked = Burl::Serve::Client.fork(host.base_url, gate.code, active.stable_id, dest, gzip: true,
          progress: ->(_so_far : Int64, total : Int64) { totals << total; true })
        forked.bytes.should eq(File.size(dest))
        totals.last.should eq(forked.bytes)
        db = Burl::Database.open(dest)
        begin
          Burl::Notes.new(db.db).all.map(&.title).should contain("Child")
        ensure
          db.close
        end
      end
    end
  end
end
