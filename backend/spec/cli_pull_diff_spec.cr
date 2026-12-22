require "./spec_helper"
require "digest/sha256"
require "../src/burl/serve"
require "../src/burl/cli"

# `burl-backend pull` and `merge` against a real host, by diff (plan 247
# slice B, design note 1930, "Pull and send by diff"). Helpers are prefixed
# `cpd_`, since every backend spec shares one binary.

private def cpd_config(&)
  base = File.tempname("burl-spec-config")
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

# A home with a 200-line note, a desk that is a snapshot of it, and a host
# in front of home. With `keep`, the note carries `keep.sh` holding those
# bytes on both sides from the start.
private def cpd_pair(keep : Bytes? = nil, &)
  cpd_config do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      log = notes.create(nil, "Log", body: (1..200).map { |i| "line #{i}" }.join('\n'))
      Burl::Attachments.new(home.db).add(log.id, "keep.sh", keep) if keep
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          yield home, desk, host, gate, log.id
        ensure
          host.close
          desk.close
        end
      end
    end
  end
end

private def cpd_run(argv : Array(String)) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def cpd_body(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
end

# A proxy in front of `upstream` that stands in for home failing to send an
# attachment its tree names, which `Serve::Host` no longer does. It turns
# the first `misses` requests for `/file/<hash>` (every one when `misses`
# is negative) into home's own 404, by asking it for a hash it holds
# nothing under, and passes everything else through. It holds home's key
# pair (`key`) and signs the reply it makes, for the path the client
# asked for.
private def cpd_flaky(upstream : String, misses : Int32, key : Burl::Serve::HostKey, &)
  left = misses
  server = StandIn.on_channel(key.pair) do |ctx|
    request = ctx.request
    resource = request.resource
    made = false
    if request.path.starts_with?("/file/") && left != 0
      left -= 1 if left > 0
      resource = "/file/#{"0" * 64}"
      made = true
    end
    headers = request.headers.dup
    {"Host", "Accept-Encoding", "Range", "If-Range"}.each { |name| headers.delete(name) }
    answer = OnChannel.exec(request.method, "#{upstream}#{resource}",
      headers: headers, body: request.body.try(&.gets_to_end))
    ctx.response.status_code = answer.status_code
    answer.headers.each do |name, values|
      next if {"content-length", "content-encoding", "transfer-encoding"}.includes?(name.downcase)
      values.each { |value| ctx.response.headers.add(name, value) }
    end
    if made && (nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?)
      ctx.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] =
        key.pair.sign_reply(request.method, request.resource, answer.status_code, nonce)
    end
    ctx.response.write(answer.body.to_slice)
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

describe "burl-backend pull by diff" do
  # Predicted: after ten edits at home the pull receives a small fraction
  # of a whole snapshot, and the merge brings in every edit.
  it "receives a fraction of the snapshot after ten home edits, and the merge lands them" do
    cpd_pair do |home, desk, host, gate, log_id|
      notes = Burl::Notes.new(home.db)
      10.times do |i|
        notes.append_body(log_id, "home edit #{i}")
        home.save
      end
      desk_path = desk.path
      desk.close
      with_scratch_path do |dest|
        status, out, err = cpd_run(["pull", desk_path, host.base_url, dest, "--code=#{gate.code}"])
        err.should eq("")
        status.should eq(Burl::CLI::OK)
        received = out.match(/rebuilt from (\d+) bytes received/).not_nil![1].to_i64
        with_scratch_path do |whole|
          home.publish_snapshot_to(whole)
          # The fixture fired: the whole snapshot is far larger than ten lines.
          File.size(whole).should be > 200_000
          received.should be < File.size(whole) // 4
        end
        out.should contain("to apply it: burl-backend merge")
        status, out, err = cpd_run(["merge", desk_path, dest])
        err.should eq("")
        out.should contain("of home's root(s) as history")
      end
      merged = Burl::Database.open(desk_path)
      begin
        10.times { |i| cpd_body(merged, "Log").should contain("home edit #{i}") }
      ensure
        merged.close
      end
    end
  end

  # Predicted: a host without the route serves the whole snapshot, as
  # before this slice.
  it "downloads the whole snapshot from a host without the route" do
    cpd_pair do |home, desk, host, gate, log_id|
      host.sync_enabled = false
      Burl::Notes.new(home.db).append_body(log_id, "home edit")
      home.save
      desk_path = desk.path
      desk.close
      with_scratch_path do |dest|
        status, out, _ = cpd_run(["pull", desk_path, host.base_url, dest, "--code=#{gate.code}"])
        status.should eq(Burl::CLI::OK)
        out.should contain("sha256 verified")
        out.should_not contain("rebuilt from")
      end
    end
  end

  # A whole download parked at the destination is resumed, not replaced
  # by a diff, and the file the pull reports on is the one it finished.
  it "resumes a whole download parked at the destination instead of pulling by diff" do
    cpd_pair do |home, desk, host, gate, log_id|
      Burl::Notes.new(home.db).append_body(log_id, "home edit")
      home.save
      desk_path = desk.path
      desk.close
      whole = OnChannel.get("#{host.base_url}/burl",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
      bytes = whole.body.to_slice
      half = bytes.size // 2
      with_scratch_path do |dest|
        partial = Burl::Serve::Client.partial_path(dest)
        meta = Burl::Serve::Client.meta_path_for(dest)
        Dir.mkdir(File.dirname(partial), 0o700) # the pull directory burl makes (ATREST M2)
        begin
          File.write(partial, bytes[0, half])
          File.write(meta, {"etag" => whole.headers["ETag"], "length" => bytes.size.to_i64}.to_json)
          Burl::Serve::Client.parked(dest).should eq({have: half.to_i64, length: bytes.size.to_i64})

          status, out, err = cpd_run(["pull", desk_path, host.base_url, dest, "--code=#{gate.code}"])
          err.should eq("")
          status.should eq(Burl::CLI::OK)
          out.should contain("resuming at #{half} of #{bytes.size} bytes")
          out.should contain("sha256 verified")
          out.should_not contain("rebuilt from")
          File.open(dest, "rb", &.gets_to_end.to_slice).should eq(bytes)
        ensure
          FileUtils.rm_rf(File.dirname(partial))
        end
      end
    end
  end

  # PULLATTACH (note 2202): home's tree names an attachment it then fails
  # to send. The pull plans again once; if home still cannot send it, the
  # whole snapshot follows, and the merge decides by ADR-0055. Driven
  # through `cpd_flaky`, a proxy that answers 404 to `/file/<hash>`.
  #
  # The absence control: through the proxy with no miss, the pull is by
  # diff and asks nothing twice. It also proves the proxy passes a pull
  # through untouched, so the two examples after it measure the misses.
  it "pulls an attachment by diff through the proxy when nothing misses" do
    cpd_pair do |home, desk, host, gate, log_id|
      Burl::Attachments.new(home.db).add(log_id, "late.sh", Bytes.new(4_000) { |i| (i % 251).to_u8 })
      home.save
      desk_path = desk.path
      desk.close
      cpd_flaky(host.base_url, misses: 0, key: host.host_key) do |url|
        with_scratch_path do |dest|
          status, out, err = cpd_run(["pull", desk_path, url, dest, "--code=#{gate.code}"])
          err.should eq("")
          status.should eq(Burl::CLI::OK)
          out.should contain("rebuilt from")
          out.should_not contain("asking again")
          out.should_not contain("sha256 verified")
        end
      end
    end
  end

  # A replace between the plan and the download: the first ask misses,
  # and the second plan's ask arrives.
  it "plans again once when home fails to send an attachment, and then pulls by diff" do
    cpd_pair do |home, desk, host, gate, log_id|
      bytes = Bytes.new(4_000) { |i| (i % 251).to_u8 }
      Burl::Attachments.new(home.db).add(log_id, "late.sh", bytes)
      home.save
      desk_path = desk.path
      desk.close
      cpd_flaky(host.base_url, misses: 1, key: host.host_key) do |url|
        with_scratch_path do |dest|
          status, out, err = cpd_run(["pull", desk_path, url, dest, "--code=#{gate.code}"])
          err.should eq("")
          status.should eq(Burl::CLI::OK)
          out.should contain("home could not send attachment #{Digest::SHA256.hexdigest(bytes)}; asking again")
          out.should contain("rebuilt from")
          out.should_not contain("downloading the whole notebook instead")
          out.should_not contain("sha256 verified")
        end
      end
    end
  end

  # A host that keeps missing, as a router before v1.81.0 did after any
  # replace: the pull still finishes, from the whole snapshot, and the
  # attachment both sides changed is queued as a conflict at the merge.
  it "downloads the whole snapshot when home still cannot send, and the merge queues the conflict" do
    cpd_pair(keep: "base".to_slice) do |home, desk, host, gate, log_id|
      ours = Burl::Attachments.new(home.db)
      ours.replace(ours.list(log_id).find!(&.filename.==("keep.sh")), "home's bytes".to_slice)
      home.save
      theirs = Burl::Attachments.new(desk.db)
      theirs.replace(theirs.list(log_id).find!(&.filename.==("keep.sh")), "desk's bytes".to_slice)
      desk.save
      desk_path = desk.path
      desk.close
      cpd_flaky(host.base_url, misses: -1, key: host.host_key) do |url|
        with_scratch_path do |dest|
          status, out, err = cpd_run(["pull", desk_path, url, dest, "--code=#{gate.code}"])
          err.should eq("")
          # The report the pull ends with already sees the conflict.
          status.should eq(Burl::CLI::CONFLICTS)
          hash = Digest::SHA256.hexdigest("home's bytes")
          out.should contain("home could not send attachment #{hash}; asking again")
          out.should contain("home still could not send attachment #{hash}; downloading the whole notebook instead")
          out.should contain("sha256 verified")
          out.should_not contain("rebuilt from")

          status, out, err = cpd_run(["merge", desk_path, dest])
          err.should eq("")
          status.should eq(Burl::CLI::CONFLICTS)
          out.should contain("1 conflict(s) queued")
        end
      end
      merged = Burl::Database.open(desk_path)
      begin
        row = merged.pending_conflicts.first
        row.attachment.should eq("keep.sh")
        kept = Burl::Attachments.new(merged.db)
        String.new(kept.open_bytes(kept.list(log_id).find!(&.filename.==("keep.sh")))).should eq("desk's bytes")
      ensure
        merged.close
      end
    end
  end
end
