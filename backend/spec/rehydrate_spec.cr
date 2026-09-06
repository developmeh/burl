require "./spec_helper"
require "digest/sha256"
# Not reachable from `spec_helper`'s `require "../src/burl"` -- ADR-0034
# §6 keeps the whole serve tree out of the library `ui/` links, and
# `serve_spec.cr` asserts that rather than trusting it.
require "../src/burl/serve"
require "../src/burl/cli"

# Re-hydration, driven end to end over a real socket (ticket #337,
# ADR-0038).
#
# **`127.0.0.1` and port 0 throughout**, for `serve_spec.cr`'s reasons:
# the `nix` build sandbox has only `lo`, and several worktrees run
# `nix flake check` on this machine at once by design, so a spec that
# named a port would fail whenever a neighbour was running one.
#
# The fixture is the real shape of the problem rather than a convenient
# one: a **tier-1** attachment, because `Attachments#add` sends
# everything at or under 64 MiB to `sqlar` and `Settings`' link threshold
# is capped at 64, so tier 1 is the only tier the desktop app can
# actually produce; and a **tier-2** one alongside it, because the two
# reach `Burl::Strip` by different paths -- one is promoted and one is
# hollowed -- and come out of it indistinguishable, which is the property
# ADR-0038 §3 rests on.

private def compressible_bytes(size : Int32 = 20_000) : Bytes
  Bytes.new(size) { |i| (i % 7).to_u8 }
end

private def incompressible_bytes(size : Int32 = 20_000) : Bytes
  random = Random.new(1337)
  Bytes.new(size) { random.rand(256).to_u8 }
end

# A `.burl` holding both embedded tiers, a stripped copy of it, and a
# server in front of the original.
#
# Yields the host database, its path, the light copy's path, the server
# and its gate. `tier1`/`tier2` are the exact bytes that went in, so an
# example can compare what comes back out against them rather than
# against a second hash of the same computation.
private def with_rehydration(&)
  dir = File.tempname("burl-rehydrate-spec", "")
  Dir.mkdir_p(dir)
  source_path = File.join(dir, "home.burl")
  db = Burl::Database.create(source_path)
  begin
    note = Burl::Notes.new(db.db).create(nil, "Carries files")
    attachments = Burl::Attachments.new(db.db)
    tier1 = compressible_bytes
    tier2 = incompressible_bytes
    attachments.add(note.id, "notes.txt", tier1, "text/plain")
    # `#add` would send this to tier 1 as well -- it is far under 64 MiB
    # -- so tier 2 is asked for by name, which is what
    # `attachments_spec.cr` does and why the method is public.
    attachments.add_chunked(note.id, "clip.bin", tier2, "application/octet-stream")
    db.save

    light = File.join(dir, "light.burl")
    db.publish_stripped_snapshot_to(light)

    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield

    begin
      yield({db: db, source: source_path, light: light, host: host, gate: gate,
             note: note, tier1: tier1, tier2: tier2, dir: dir})
    ensure
      host.close
    end
  ensure
    db.close
    FileUtils.rm_rf(dir)
  end
end

# A config directory that is not the person's own -- `serve_spec.cr`'s
# helper, and its comment is the reason this one exists too: the first
# run of that suite without it wrote a real `serve_host_key` and a real
# `known_hosts` into the author's home. Every example that runs a CLI
# network verb has to be inside one.
private def with_config(&)
  base = File.tempname("burl-rehydrate-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# A server that passes every check #323 built and then answers `/file/`
# with bytes that are not the bytes asked for.
#
# It holds a real `HostKey`, so `/host` is honest and every `X-Burl-Host-
# Proof` it returns verifies: a client pins it, believes it is the
# machine it connected to, and is **right** about that. `Burl::Serve::
# Host` is incapable of the last step -- it answers out of its own
# `sqlar` and `file_chunks`, so what it sends always hashes to what was
# asked for -- which is exactly why this has to be hand-built.
#
# That combination is the point. Host authentication answers *which
# machine*; it cannot answer *which bytes*, and ADR-0034 §10 is explicit
# that it does not survive a live relay. The digest is the only thing
# standing between a pinned, proven, authenticated host and a `.burl`
# full of somebody else's file.
private def with_two_faced_host(body : Bytes, &)
  key = Burl::Serve::HostKey.generate
  server = TCPServer.new("127.0.0.1", 0)
  spawn do
    while (socket = server.accept?)
      begin
        request_line = socket.gets
        nonce = nil.as(String?)
        while (line = socket.gets)
          break if line.strip.empty?
          name, _, value = line.partition(':')
          nonce = value.strip if name.compare(Burl::Serve::Host::NONCE_HEADER, true).zero?
        end
        path = (request_line || "").split(' ')[1]? || "/"
        proof = nonce ? "#{Burl::Serve::Host::PROOF_HEADER}: #{key.proof(nonce)}\r\n" : ""

        if path == "/host"
          payload = {"v" => 1, "key" => key.hex}.to_json
          socket << "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n#{proof}" \
                    "Content-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n"
          socket << payload
        else
          socket << "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n#{proof}" \
                    "Content-Length: #{body.size}\r\nConnection: close\r\n\r\n"
          socket.write(body)
        end
        socket.flush
      rescue
        # A client that hung up first; not this example's subject.
      ensure
        socket.close rescue nil
      end
    end
  end
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
  ensure
    server.close
  end
end

private def sha256_of(path : String) : String
  Digest::SHA256.hexdigest(File.read(path))
end

private def count_in(path : String, table : String) : Int64
  db = DB.open("sqlite3://#{path}")
  begin
    db.scalar("SELECT COUNT(*) FROM #{table}").as(Int64)
  ensure
    db.close
  end
end

private def with_light(path : String, &)
  copy = Burl::Database.open(path)
  begin
    yield copy
  ensure
    copy.close
  end
end

describe Burl::Serve::Rehydrate do
  describe "the local half" do
    it "names every absent handle without touching a network" do
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          handles = Burl::Serve::Rehydrate.plan(copy)
          handles.size.should eq(2)
          handles.map(&.name_hint).sort.should eq(["clip.bin", "notes.txt"])
          handles.map(&.size_raw).sum.should eq(world[:tier1].size + world[:tier2].size)
          # Every handle carries a hash, which is the whole reason a
          # stripped file can ask for anything at all.
          handles.each { |h| h.content_hash.size.should eq(64) }
        end
      end
    end

    it "names nothing in a database that was never stripped" do
      with_rehydration do |world|
        Burl::Serve::Rehydrate.plan(world[:db]).should be_empty
      end
    end

    it "is one handle per files row, not one per note_files row" do
      # The answer to "what `role` does a re-hydrated `note_files` row
      # carry": none is written, so it carries whatever the strip left.
      # The bytes hang off `files`, so a blob attached under two roles is
      # one fetch -- and a plan that listed it twice would make a caller
      # fetch it twice or remember not to.
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          file_id = copy.db.scalar(
            "SELECT id FROM files WHERE name_hint = 'notes.txt'").as(Int64)
          note_id = copy.db.scalar("SELECT id FROM notes LIMIT 1").as(Int64)
          copy.db.exec(
            "INSERT INTO note_files (note_id, file_id, role) VALUES (?, ?, 'preview')",
            note_id, file_id)

          Burl::Serve::Rehydrate.plan(copy).count { |h| h.name_hint == "notes.txt" }.should eq(1)
        end
      end
    end
  end

  describe "the digest gate" do
    it "refuses bytes that do not hash to the handle, and leaves the file absent" do
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          attachments = Burl::Attachments.new(copy.db)
          handle = attachments.absent_handles.find { |h| h.name_hint == "notes.txt" }.not_nil!

          # The right length and the wrong bytes: the one shape a length
          # check alone would let through, which is why the digest is the
          # gate and the length is only the cheap sentence in front of it.
          wrong = Bytes.new(handle.size_raw.to_i) { |i| ((i % 7) + 1).to_u8 }
          expect_raises(Burl::Attachments::DigestMismatch, /still absent/) do
            attachments.fill!(handle, wrong)
          end

          count_in(world[:light], "file_chunks").should eq(0)
          attachments.list(world[:note].id).find { |a| a.filename == "notes.txt" }
            .not_nil!.absent?.should be_true
        end
      end
    end

    it "refuses bytes of the wrong length before it hashes them" do
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          attachments = Burl::Attachments.new(copy.db)
          handle = attachments.absent_handles.find { |h| h.name_hint == "notes.txt" }.not_nil!
          expect_raises(Burl::Attachments::DigestMismatch, /bytes rather than/) do
            attachments.fill!(handle, Bytes.new(3))
          end
          count_in(world[:light], "file_chunks").should eq(0)
        end
      end
    end

    it "refuses a whole re-hydration from a host that answers with the wrong bytes" do
      # The end-to-end shape of the two examples above: nothing checks
      # the digest on the way off the wire, because the check lives at
      # the one place bytes can enter a database.
      with_rehydration do |world|
        with_two_faced_host(compressible_bytes(20_000).tap { |b| b[0] = 255_u8 }) do |liar|
          with_light(world[:light]) do |copy|
            expect_raises(Burl::Attachments::DigestMismatch) do
              Burl::Serve::Rehydrate.apply!(copy, liar, "000000")
            end
          end
        end

        count_in(world[:light], "file_chunks").should eq(0)
        with_light(world[:light]) do |copy|
          Burl::Attachments.new(copy.db).list(world[:note].id).each { |a| a.absent?.should be_true }
        end
      end
    end
  end

  describe "a round trip" do
    it "fills every absent handle with bytes identical to the originals" do
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          report = Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)

          report.filled.size.should eq(2)
          report.unavailable.should be_empty
          report.already.should be_empty
          report.bytes.should eq(world[:tier1].size + world[:tier2].size)

          attachments = Burl::Attachments.new(copy.db)
          listed = attachments.list(world[:note].id)
          listed.size.should eq(2)
          listed.each { |a| a.present?.should be_true }

          by_name = listed.index_by(&.filename)
          attachments.open_bytes(by_name["notes.txt"]).should eq(world[:tier1])
          attachments.open_bytes(by_name["clip.bin"]).should eq(world[:tier2])
        end
      end
    end

    it "puts the bytes in tier 2, including the ones that came out of tier 1" do
      # ADR-0038 §3. A stripped file cannot tell a promoted tier-1 handle
      # from a native tier-2 one -- ADR-0037 §2 made absence one shape on
      # purpose -- so "the tier it came from" is not a fact this copy
      # holds, and putting a small file in `sqlar` would be a guess from
      # its size rather than a restoration.
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)

          Burl::Attachments.new(copy.db).list(world[:note].id).each do |attachment|
            attachment.kind.should eq(Burl::Attachment::Kind::Chunked)
          end
        end
        count_in(world[:light], "sqlar").should eq(0)
        count_in(world[:light], "files").should eq(2)
      end
    end

    it "leaves the rows `#add_chunked` would have written" do
      # Which is ADR-0037 §5's reason for `Fetched` not being a
      # `Presence`: a fetched file *is* present, and afterwards nothing
      # in `files` or `file_chunks` says how it arrived.
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)
          fetched = copy.db.query_one(
            "SELECT size_stored, codec FROM files WHERE name_hint = 'clip.bin'",
            as: {Int64, String})

          # Against what the host stored for the same bytes through
          # `#add_chunked`, which is the comparison that would notice a
          # different chunking or a different codec rule -- not against a
          # second reading of the same row.
          theirs = world[:db].db.query_one(
            "SELECT size_stored, codec FROM files WHERE name_hint = 'clip.bin'",
            as: {Int64, String})
          fetched.should eq(theirs)

          # Per file, not per database. The two legitimately differ in
          # total: the host keeps `notes.txt` in `sqlar`, which has no
          # chunks at all, and the light copy has both files in tier 2 --
          # which is §3's decision, visible here as the one place the two
          # databases are allowed to disagree.
          chunks = ->(db : DB::Database) {
            db.scalar(<<-SQL).as(Int64)
              SELECT COUNT(*) FROM file_chunks c JOIN files f ON f.id = c.file_id
              WHERE f.name_hint = 'clip.bin'
              SQL
          }
          chunks.call(copy.db).should eq(chunks.call(world[:db].db))
        end
      end
    end

    it "moves no merkle root, so the light copy is still drainable" do
      # ADR-0037: stripping is invisible to the merkle store because
      # `Merkle#serialize_note` reads no attachment table. Re-hydration
      # inherits that, which is what keeps ADR-0034 §2's intersection
      # total across a fetch of the bytes.
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          before = copy.merkle.root_hash
          roots_before = copy.merkle.roots.map(&.hash).sort

          Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)

          copy.merkle.root_hash.should eq(before)
          copy.merkle.roots.map(&.hash).sort.should eq(roots_before)
          copy.merkle.roots.map(&.hash).to_set
            .should eq(world[:db].merkle.roots.map(&.hash).to_set)
        end
      end
    end

    it "writes no note_files row, so every role the strip left is untouched" do
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          file_id = copy.db.scalar(
            "SELECT id FROM files WHERE name_hint = 'notes.txt'").as(Int64)
          note_id = copy.db.scalar("SELECT id FROM notes LIMIT 1").as(Int64)
          copy.db.exec(
            "INSERT INTO note_files (note_id, file_id, role) VALUES (?, ?, 'preview')",
            note_id, file_id)
          roles_before = [] of String
          copy.db.query("SELECT role FROM note_files ORDER BY file_id, role") do |rs|
            rs.each { roles_before << rs.read(String) }
          end

          report = Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)
          # One fetch for `notes.txt`, not one per role.
          report.filled.count { |h| h.name_hint == "notes.txt" }.should eq(1)

          roles_after = [] of String
          copy.db.query("SELECT role FROM note_files ORDER BY file_id, role") do |rs|
            rs.each { roles_after << rs.read(String) }
          end
          roles_after.should eq(roles_before)
          roles_after.should contain("preview")
          roles_after.should contain("embedded")

          # Both rows point at one `files` row, so both are present after
          # the single fetch that filled it.
          Burl::Attachments.new(copy.db).list(note_id)
            .select { |a| a.filename == "notes.txt" }
            .each { |a| a.present?.should be_true }
        end
      end
    end

    it "is idempotent: a second run fills nothing and refuses nothing" do
      with_rehydration do |world|
        with_light(world[:light]) do |copy|
          Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)
          again = Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)
          again.filled.should be_empty
          again.unavailable.should be_empty
          # Nothing is absent any more, so `plan` has nothing to ask for
          # and the second run never reaches the host at all.
          Burl::Serve::Rehydrate.plan(copy).should be_empty
        end
      end
    end
  end

  describe "the host" do
    it "is not modified by any number of by-hash fetches" do
      # ADR-0034 §3, one route later. `#publish_copy_to` would mint a
      # `published_copies` row and a `fork:` pin -- and a pin is a GC
      # root -- so serving through it would make an authenticated read a
      # durable write with unbounded retention. Nothing in this path
      # publishes anything at all: a blob is a row read through SQLite's
      # own read transaction.
      with_rehydration do |world|
        before = sha256_of(world[:source])
        copies_before = world[:db].published_copies.size
        roots_before = world[:db].merkle.roots.size

        with_light(world[:light]) do |copy|
          handles = Burl::Serve::Rehydrate.plan(copy)
          3.times do
            handles.each do |handle|
              Burl::Serve::Client.blob?(
                world[:host].base_url, world[:gate].code, handle.content_hash).should_not be_nil
            end
          end
        end

        sha256_of(world[:source]).should eq(before)
        world[:db].published_copies.size.should eq(copies_before)
        world[:db].merkle.roots.size.should eq(roots_before)
        world[:db].merkle.roots.map(&.name).any?(&.starts_with?("fork:")).should be_false
      end
    end

    it "refuses a by-hash fetch with no code" do
      with_rehydration do |world|
        hash = with_light(world[:light]) { |copy| Burl::Serve::Rehydrate.plan(copy).first.content_hash }
        response = HTTP::Client.get("#{world[:host].base_url}/file/#{hash}")
        response.status_code.should eq(401)
      end
    end

    it "refuses a path segment that is not a lowercase hex sha256" do
      # Before the database is asked, because a miss costs a pass over
      # every tier-1 blob and an unfiltered segment would be a way for a
      # holder of the code to spend the host's CPU on questions that
      # could never have matched.
      with_rehydration do |world|
        %w[nope ../../etc/passwd 0000000000000000000000000000000000000000000000000000000000000ZZZ].each do |bad|
          response = HTTP::Client.get("#{world[:host].base_url}/file/#{bad}",
            headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => world[:gate].code})
          response.status_code.should eq(400)
        end
      end
    end

    it "answers 404 for a hash it holds nothing under, which is an answer and not a failure" do
      with_rehydration do |world|
        stranger = Digest::SHA256.hexdigest("nothing in this database")
        response = HTTP::Client.get("#{world[:host].base_url}/file/#{stranger}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => world[:gate].code})
        response.status_code.should eq(404)

        Burl::Serve::Client.blob?(
          world[:host].base_url, world[:gate].code, stranger).should be_nil
      end
    end

    it "reports a handle the host does not have and leaves it absent" do
      with_rehydration do |world|
        # A second machine that shares the light copy's history and holds
        # none of its bytes: the stripped file itself, served back.
        stripped = Burl::Database.open(world[:light])
        begin
          gate = Burl::Serve::Gate.new
          empty = Burl::Serve::Host.new(stripped, gate, log: nil)
          empty.bind("127.0.0.1", 0)
          spawn { empty.listen }
          Fiber.yield
          begin
            second = File.join(world[:dir], "second.burl")
            world[:db].publish_stripped_snapshot_to(second)
            with_light(second) do |copy|
              report = Burl::Serve::Rehydrate.apply!(copy, empty.base_url, gate.code)
              report.filled.should be_empty
              report.unavailable.size.should eq(2)
              Burl::Serve::Rehydrate.plan(copy).size.should eq(2)
            end
          ensure
            empty.close
          end
        ensure
          stripped.close
        end
      end
    end

    it "does not answer for a shortcut, whose bytes were never in any .burl" do
      # A shortcut is a path into somebody's filesystem. Answering from
      # one would turn an authenticated read of a database into an
      # authenticated read of the host's disk.
      with_rehydration do |world|
        outside = File.join(world[:dir], "outside.txt")
        File.write(outside, "bytes that live on the host's disk")
        Burl::Attachments.new(world[:db].db).add_shortcut(world[:note].id, outside)

        hash = Digest::SHA256.hexdigest(File.read(outside))
        response = HTTP::Client.get("#{world[:host].base_url}/file/#{hash}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => world[:gate].code})
        response.status_code.should eq(404)
      end
    end

    it "finds an attachment added after the server started" do
      # `Blobs` keys its tier-1 index on `sqlar.name`, so a miss rescans
      # for names it has not seen. A cache taken once at startup would be
      # wrong about the owner's own file, silently, for as long as the
      # process lived.
      with_rehydration do |world|
        late = incompressible_bytes(9_000)
        hash = Digest::SHA256.hexdigest(late)

        # Asked first, so the index is warm and the miss below is the
        # thing being tested rather than a first look.
        Burl::Serve::Client.blob?(world[:host].base_url, world[:gate].code, hash).should be_nil

        Burl::Attachments.new(world[:db].db).add(world[:note].id, "late.bin", late)
        Burl::Serve::Client.blob?(
          world[:host].base_url, world[:gate].code, hash).should eq(late)
      end
    end
  end

  describe Burl::CLI do
    it "lists absent handles as JSON lines and contacts nothing" do
      with_rehydration do |world|
        io = IO::Memory.new
        Burl::CLI.run(["absent", world[:light]], io, IO::Memory.new).should eq(Burl::CLI::OK)
        lines = io.to_s.lines
        lines.size.should eq(2)
        parsed = lines.map { |line| JSON.parse(line) }
        parsed.map { |row| row["name_hint"].as_s }.sort.should eq(["clip.bin", "notes.txt"])
        parsed.each { |row| row["content_hash"].as_s.size.should eq(64) }
      end
    end

    it "lists nothing for a database that carries its bytes" do
      with_rehydration do |world|
        io = IO::Memory.new
        Burl::CLI.run(["absent", world[:source]], io, IO::Memory.new).should eq(Burl::CLI::OK)
        io.to_s.should eq("")
      end
    end

    it "re-hydrates over the wire, verifies, and saves" do
      with_config do
        with_rehydration do |world|
          io = IO::Memory.new
          status = Burl::CLI.run(
            ["rehydrate", world[:light], world[:host].base_url, "--code=#{world[:gate].code}"],
            io, IO::Memory.new)
          status.should eq(Burl::CLI::OK)
          io.to_s.should contain("2 filled, 0 still absent")
          io.to_s.should contain("sha256 verified")

          # Saved, so the `.burl` on disk is the self-contained file
          # ADR-0010 promises rather than one whose committed pages are
          # still in the `-wal` sidecar.
          File.size("#{world[:light]}-wal").should eq(0) if File.exists?("#{world[:light]}-wal")

          listing = IO::Memory.new
          Burl::CLI.run(["absent", world[:light]], listing, IO::Memory.new)
          listing.to_s.should eq("")
        end
      end
    end

    it "says so and touches nothing when nothing is absent" do
      with_config do
        with_rehydration do |world|
          io = IO::Memory.new
          before = sha256_of(world[:source])
          status = Burl::CLI.run(
            ["rehydrate", world[:source], world[:host].base_url, "--code=#{world[:gate].code}"],
            io, IO::Memory.new)
          status.should eq(Burl::CLI::OK)
          io.to_s.should contain("nothing is absent")
          # Not even a pin: the host was never contacted, because the
          # local question was answered first.
          sha256_of(world[:source]).should eq(before)
        end
      end
    end

    it "prints one line, not a backtrace, when a host answers with the wrong bytes" do
      with_config do
        with_rehydration do |world|
          with_two_faced_host(compressible_bytes(20_000).tap { |b| b[0] = 255_u8 }) do |liar|
            said = IO::Memory.new
            err = IO::Memory.new
            status = Burl::CLI.run(
              ["rehydrate", world[:light], liar, "--code=000000"], said, err)
            status.should eq(Burl::CLI::REFUSED)
            err.to_s.lines.size.should eq(1)
            err.to_s.should contain("still absent")
          end
        end
      end
    end
  end
end
