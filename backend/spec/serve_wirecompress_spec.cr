require "./spec_helper"
require "../src/burl/serve"
require "compress/gzip"

# Plan 247, SLICE WIRECOMPRESS (Paul, REVIEW 1762 D2, 2026-11-24): a host
# gzips the body of a full-file answer -- `GET /burl` and `POST /fork` --
# for a client that opts in with `X-Burl-Encoding: gzip`, and answers any other
# client with exactly the bytes it always did. Nothing on disk changes, so
# a fork pulled both ways is the same notebook.
#
# The specs read the wire with `compress = false`, because
# Crystal's `HTTP::Client` otherwise adds `Accept-Encoding: gzip, deflate`
# itself and decodes before an example can look.

private SNAPSHOT_ROUTE = "/burl"
# The opt-in: Accept-Encoding no longer decides (an older burl sends it by
# default and cannot be handed a body without a length).
private MARKER = "X-Burl-Encoding"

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

# What is on the wire: the body undecoded, and the headers as sent.
private def on_the_wire(host, method : String, path : String, headers : HTTP::Headers) : HTTP::Client::Response
  HTTP::Client.new(URI.parse(host.base_url)) do |client|
    client.compress = false
    client.exec(method, path, headers: headers)
  end
end

private def gunzip(bytes : Bytes) : Bytes
  Compress::Gzip::Reader.open(IO::Memory.new(bytes)) { |gz| gz.getb_to_end }
end

private def sha256(bytes : Bytes) : String
  Digest::SHA256.new.update(bytes).final.hexstring
end

private def code_headers(gate, extra = {} of String => String) : HTTP::Headers
  headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
  extra.each { |name, value| headers[name] = value }
  headers
end

describe "Serve::Host gzips a full-file answer for a client that accepts it (WIRECOMPRESS)" do
  it "answers GET /burl with a gzip body that is the snapshot, and says what it saved" do
    with_wire_host do |_home, host, gate, _active|
      plain = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate))
      plain.status_code.should eq(200)
      plain.headers["Content-Encoding"]?.should be_nil

      zipped = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate, {MARKER => "gzip"}))
      zipped.status_code.should eq(200)
      zipped.headers["Content-Encoding"]?.should eq("gzip")
      zipped.headers["Vary"]?.to_s.downcase.should contain("x-burl-encoding")

      raw = gunzip(zipped.body.to_slice)
      # The digest names the raw snapshot, never the gzip bytes: a client
      # checks what it kept.
      sha256(raw).should eq(zipped.headers[Burl::Serve::Host::DIGEST_HEADER])
      zipped.headers["X-Burl-Raw-Length"]?.should eq(raw.size.to_s)
      zipped.body.to_slice.size.should be < raw.size
      # The plain answer is the same snapshot: same size, same digest check.
      plain.body.to_slice.size.should eq(raw.size)
      sha256(plain.body.to_slice).should eq(plain.headers[Burl::Serve::Host::DIGEST_HEADER])
    end
  end

  it "gives a client that sends no Accept-Encoding exactly today's answer" do
    with_wire_host do |_home, host, gate, _active|
      plain = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate))
      plain.headers["Content-Encoding"]?.should be_nil
      plain.headers["Content-Length"]?.should eq(plain.body.to_slice.size.to_s)
      plain.headers["X-Burl-Raw-Length"]?.should be_nil
    end
  end

  it "does not compress for an older client's default Accept-Encoding, and its resume inputs stay" do
    with_wire_host do |_home, host, gate, _active|
      # Crystal's HTTP::Client, which every older burl is, sends these by
      # default. Today's answer to them carries a Content-Length and an
      # ETag, which is what a first fetch writes its `.meta` from.
      {"gzip, deflate", "gzip", "gzip;q=1.0, br"}.each do |offer|
        answer = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate, {"Accept-Encoding" => offer}))
        answer.headers["Content-Encoding"]?.should be_nil
        answer.headers["X-Burl-Raw-Length"]?.should be_nil
        answer.headers["Content-Length"]?.should eq(answer.body.to_slice.size.to_s)
        answer.headers["ETag"]?.should_not be_nil
      end
      # Its resume: a Range with If-Range is a plain 206.
      first = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate, {"Accept-Encoding" => "gzip, deflate"}))
      resumed = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate,
        {"Accept-Encoding" => "gzip, deflate", "Range" => "bytes=100-", "If-Range" => first.headers["ETag"]}))
      resumed.status_code.should eq(206)
      resumed.headers["Content-Encoding"]?.should be_nil
      resumed.body.to_slice.should eq(first.body.to_slice[100..])
    end
  end

  it "takes the marker only as gzip: other values and an empty marker are today's answer" do
    with_wire_host do |_home, host, gate, _active|
      {"identity", "br", ""}.each do |value|
        answer = on_the_wire(host, "GET", SNAPSHOT_ROUTE, code_headers(gate, {MARKER => value}))
        answer.headers["Content-Encoding"]?.should be_nil
        answer.headers["Content-Length"]?.should eq(answer.body.to_slice.size.to_s)
      end
    end
  end

  it "never compresses a ranged answer, whatever the client accepts, so resume addresses raw bytes" do
    with_wire_host do |_home, host, gate, _active|
      ranged = on_the_wire(host, "GET", SNAPSHOT_ROUTE,
        code_headers(gate, {MARKER => "gzip", "Range" => "bytes=0-99"}))
      ranged.status_code.should eq(206)
      ranged.headers["Content-Encoding"]?.should be_nil
      ranged.body.to_slice.size.should eq(100)
      ranged.headers["Content-Range"]?.to_s.should start_with("bytes 0-99/")
    end
  end

  it "gzips POST /fork, and the body is the fork its digest names" do
    with_wire_host do |_home, host, gate, active|
      path = "#{Burl::Serve::Host::FORK_ROUTE}?note=#{active.stable_id}"
      plain = on_the_wire(host, "POST", path, code_headers(gate))
      plain.status_code.should eq(200)
      plain.headers["Content-Encoding"]?.should be_nil

      zipped = on_the_wire(host, "POST", path, code_headers(gate, {MARKER => "gzip"}))
      zipped.status_code.should eq(200)
      zipped.headers["Content-Encoding"]?.should eq("gzip")
      raw = gunzip(zipped.body.to_slice)
      sha256(raw).should eq(zipped.headers[Burl::Serve::Host::DIGEST_HEADER])
      zipped.headers["X-Burl-Raw-Length"]?.should eq(raw.size.to_s)
      zipped.headers[Burl::Serve::Host::COPY_HEADER]?.should_not be_nil
      # Both opened as notebooks: the same notes.
      titles = ->(bytes : Bytes) do
        with_scratch_path do |copy|
          File.write(copy, bytes)
          db = Burl::Database.open(copy)
          begin
            Burl::Notes.new(db.db).all.map(&.title).sort
          ensure
            db.close
          end
        end
      end
      titles.call(raw).should eq(titles.call(plain.body.to_slice))
    end
  end

  it "does not touch an error answer: a refused fork has no Content-Encoding" do
    with_wire_host do |_home, host, _gate, active|
      refused = on_the_wire(host, "POST", "#{Burl::Serve::Host::FORK_ROUTE}?note=#{active.stable_id}",
        HTTP::Headers{MARKER => "gzip"})
      refused.status_code.should be >= 400
      refused.headers["Content-Encoding"]?.should be_nil
    end
  end
end
