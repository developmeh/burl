require "./spec_helper"
require "digest/sha256"
# Not reachable from `spec_helper`'s `require "../src/burl"` -- ADR-0034
# §6 keeps the whole serve tree out of the library `ui/` links, and
# `serve_spec.cr` asserts that rather than trusting it.
require "../src/burl/serve"
require "../src/burl/cli"
require "./support/raw_host"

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
# It holds a real `HostKey`, so its channel and `/host` are honest and every
# signature it returns verifies: a client pins it, believes it is the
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
    while (tcp = server.accept?)
      socket = nil
      begin
        socket = StandIn.accept(tcp, key.pair)
        request_line = socket.gets
        nonce = nil.as(String?)
        while (line = socket.gets)
          break if line.strip.empty?
          name, _, value = line.partition(':')
          nonce = value.strip if name.compare(Burl::Serve::Host::NONCE_HEADER, true).zero?
        end
        path = (request_line || "").split(' ')[1]? || "/"
        signed = nonce ? key.pair.sign_reply("GET", path, 200, nonce) : ""
        proof = nonce ? "#{Burl::Serve::Host::HOST_SIGNATURE_HEADER}: #{signed}\r\n" : ""

        if path == "/host"
          payload = {"v" => 1, "host_public_key" => Base64.strict_encode(key.pair.public_key)}.to_json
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
        socket ? (socket.close rescue nil) : tcp.close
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
            "INSERT INTO note_files (note_id, file_id, role, filename) VALUES (?, ?, 'preview', 'notes.txt')",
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
            "INSERT INTO note_files (note_id, file_id, role, filename) VALUES (?, ?, 'preview', 'notes.txt')",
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
        response = OnChannel.get("#{world[:host].base_url}/file/#{hash}")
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
          response = OnChannel.get("#{world[:host].base_url}/file/#{bad}",
            headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => world[:gate].code})
          response.status_code.should eq(400)
        end
      end
    end

    it "answers 404 for a hash it holds nothing under, which is an answer and not a failure" do
      with_rehydration do |world|
        stranger = Digest::SHA256.hexdigest("nothing in this database")
        response = OnChannel.get("#{world[:host].base_url}/file/#{stranger}",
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
        response = OnChannel.get("#{world[:host].base_url}/file/#{hash}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => world[:gate].code})
        response.status_code.should eq(404)
      end
    end

    it "finds an attachment added after the server started" do
      # A cache taken once at startup would be wrong about the owner's own
      # file, silently, for as long as the process lived.
      with_rehydration do |world|
        late = incompressible_bytes(9_000)
        hash = Digest::SHA256.hexdigest(late)

        # Asked first, so a miss before the attach is on record.
        Burl::Serve::Client.blob?(world[:host].base_url, world[:gate].code, hash).should be_nil

        Burl::Attachments.new(world[:db].db).add(world[:note].id, "late.bin", late)
        Burl::Serve::Client.blob?(
          world[:host].base_url, world[:gate].code, hash).should eq(late)
      end
    end

    it "finds an attachment replaced under the same name after the server served it" do
      # PULLATTACH (note 2202): a replace deletes the row and inserts one
      # under the same `sqlar.name`. A pull planned against the new hash
      # was told "no longer holds attachment" until the router restarted.
      with_rehydration do |world|
        before = incompressible_bytes(9_000)
        after = compressible_bytes(9_000)
        attachments = Burl::Attachments.new(world[:db].db)
        attachment = attachments.add(world[:note].id, "swap.sh", before)
        url = world[:host].base_url
        code = world[:gate].code

        # Served once first, so the host has seen this name.
        Burl::Serve::Client.blob?(url, code, Digest::SHA256.hexdigest(before)).should eq(before)

        attachments.replace(attachment, after)
        Burl::Serve::Client.blob?(url, code, Digest::SHA256.hexdigest(after)).should eq(after)

        # And the old hash is gone, not answered with the new bytes.
        stale = OnChannel.get("#{url}/file/#{Digest::SHA256.hexdigest(before)}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
        stale.status_code.should eq(404)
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

    it "prints a file's name with a control character as its escape" do
      with_config do
        with_rehydration do |world|
          light = Burl::Database.open(world[:light])
          light.db.exec "UPDATE files SET name_hint = ? WHERE name_hint = ?", "clip\e[2J.bin", "clip.bin"
          light.save
          light.close
          io = IO::Memory.new
          Burl::CLI.run(["rehydrate", world[:light], world[:host].base_url, "--code=#{world[:gate].code}"],
            io, IO::Memory.new).should eq(Burl::CLI::OK)
          io.to_s.should contain("filled  clip\\e[2J.bin (")
          io.to_s.should_not contain('\e')
        end
      end
    end

    it "prints the name the same way when the host does not have the file" do
      with_config do
        with_rehydration do |world|
          stripped = Burl::Database.open(world[:light])
          gate = Burl::Serve::Gate.new
          empty = Burl::Serve::Host.new(stripped, gate, log: nil)
          begin
            empty.bind("127.0.0.1", 0)
            spawn { empty.listen }
            Fiber.yield
            second = File.join(world[:dir], "second.burl")
            world[:db].publish_stripped_snapshot_to(second)
            copy = Burl::Database.open(second)
            copy.db.exec "UPDATE files SET name_hint = ? WHERE name_hint = ?", "clip\e[2J.bin", "clip.bin"
            copy.save
            copy.close
            io = IO::Memory.new
            Burl::CLI.run(["rehydrate", second, empty.base_url, "--code=#{gate.code}"], io, IO::Memory.new)
            io.to_s.should contain("absent  clip\\e[2J.bin --")
            io.to_s.should_not contain('\e')
          ensure
            empty.close
            stripped.close
          end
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
            # The liar offers no new key, as an older home does, so it is
            # pinned first: a first meeting by code with it stops before
            # anything is fetched (plan 2622, HK6a), and a pin made before
            # goes on as before (R1).
            Burl::Serve::KnownHosts.check!(liar, Burl::Serve::Client.identify(liar, "000000").fingerprint)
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

# A by-hash fetch that can be interrupted and continued (#345).
#
# **The fixture is deliberately bigger than the one above.** Everything
# up to here uses 20,000-byte attachments, which is one `sqlar` row and
# one `file_chunks` row -- and a single chunk cannot tell a reader that
# walks chunk boundaries correctly from one that does not. These are
# multi-chunk on the tier-2 side and multi-buffer through the zlib
# reader on the tier-1 side, because both are places a range can be
# placed one slice off and still look right in a whole-file read.
#
# `#with_rehydration`'s shape otherwise, and its comments apply here too.
private def with_large_rehydration(&)
  dir = File.tempname("burl-serve345-spec", "")
  Dir.mkdir_p(dir)
  source_path = File.join(dir, "home.burl")
  db = Burl::Database.create(source_path)
  begin
    note = Burl::Notes.new(db.db).create(nil, "Carries big files")
    attachments = Burl::Attachments.new(db.db)
    # Compressible, so the `sqlar` row is deflated and reading it has to
    # go through `Attachments#inflate_stream` rather than hand the column
    # straight back.
    tier1 = compressible_bytes(1_500_000)
    # Incompressible and over two `CHUNK_BYTES`, so it is three chunks
    # and `codec` is `stored`.
    tier2 = incompressible_bytes(2_500_000)
    attachments.add(note.id, "big.txt", tier1, "text/plain")
    attachments.add_chunked(note.id, "big.bin", tier2, "application/octet-stream")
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

private def blob_get(world, hash : String, extra : Hash(String, String)? = nil)
  headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => world[:gate].code}
  extra.try &.each { |name, value| headers[name] = value }
  OnChannel.get("#{world[:host].base_url}#{Burl::Serve::Host::FILE_PREFIX}#{hash}",
    headers: headers)
end

describe "a resumable by-hash fetch" do
  describe Burl::Serve::Host do
    it "advertises Accept-Ranges and a strong ETag on a whole blob" do
      # The ETag is the hash in the URL, which is what makes `If-Range`
      # sound here without the byte-identical-snapshot argument `/burl`
      # had to make.
      with_large_rehydration do |world|
        %w[big.txt big.bin].each_with_index do |_, index|
          bytes = index.zero? ? world[:tier1] : world[:tier2]
          hash = Digest::SHA256.hexdigest(bytes)
          response = blob_get(world, hash)
          response.status_code.should eq(200)
          response.headers["Accept-Ranges"].should eq("bytes")
          response.headers["ETag"].should eq(%("#{hash}"))
          response.body.bytesize.should eq(bytes.size)
          response.body.to_slice.should eq(bytes)
        end
      end
    end

    it "answers an open range with 206 and the slice that was asked for" do
      # Both tiers, and the offsets are chosen to land inside a chunk
      # rather than on a boundary: a reader that trimmed to whole chunks
      # would pass a boundary-aligned example and fail a real resume.
      with_large_rehydration do |world|
        {world[:tier1], world[:tier2]}.each do |bytes|
          hash = Digest::SHA256.hexdigest(bytes)
          size = bytes.size
          start = 1_400_003 % size
          response = blob_get(world, hash, {"Range" => "bytes=#{start}-"})
          response.status_code.should eq(206)
          response.headers["Content-Range"].should eq("bytes #{start}-#{size - 1}/#{size}")
          response.headers["ETag"].should eq(%("#{hash}"))
          response.body.bytesize.should eq(size - start)
          response.body.to_slice.should eq(bytes[start, size - start])
        end
      end
    end

    it "answers a closed range that spans a chunk boundary, and a suffix range" do
      with_large_rehydration do |world|
        bytes = world[:tier2]
        hash = Digest::SHA256.hexdigest(bytes)
        size = bytes.size
        # 1 MiB is `CHUNK_BYTES`, so this closed range starts in chunk 0
        # and ends in chunk 1.
        first = Burl::Attachments::CHUNK_BYTES - 17
        last = Burl::Attachments::CHUNK_BYTES + 41
        closed = blob_get(world, hash, {"Range" => "bytes=#{first}-#{last}"})
        closed.status_code.should eq(206)
        closed.headers["Content-Range"].should eq("bytes #{first}-#{last}/#{size}")
        closed.body.to_slice.should eq(bytes[first, last - first + 1])

        suffix = blob_get(world, hash, {"Range" => "bytes=-64"})
        suffix.status_code.should eq(206)
        suffix.headers["Content-Range"].should eq("bytes #{size - 64}-#{size - 1}/#{size}")
        suffix.body.to_slice.should eq(bytes[size - 64, 64])
      end
    end

    # #532's mutation run, `blobs.cr:155`. The placement loop writes a
    # slice only `if stop >= first`, and nothing in this file made that
    # `>=` load-bearing: every range above starts strictly inside a
    # slice, so `>` would have served them all identically.
    #
    # **The corpus avoided this case deliberately and for a good
    # reason** -- the open-range example above says its offsets are
    # "chosen to land inside a chunk rather than on a boundary", because
    # a reader that trimmed to whole chunks would pass a
    # boundary-aligned example. That is right, and it left the opposite
    # boundary unwatched: a range whose FIRST byte is the LAST byte of a
    # slice.
    #
    # There `stop == first`, the branch writes exactly one byte -- the
    # slice's last -- and `offset` then moves past it, so a version that
    # skipped the branch drops that byte and no later iteration can
    # recover it. The response is one byte short of the `Content-Range`
    # it just promised.
    #
    # **Two examples rather than one, because the two tiers reach the
    # equality by different routes and an example that stopped at the
    # first would leave the second unproven.** Tier 1 has a single slice
    # and gets there only at the very end of the blob; tier 2 gets there
    # at every chunk boundary in the file. Written as one example, the
    # tier-1 assertion fails first and the tier-2 half is never run --
    # which is indistinguishable from a tier-2 half that asserts
    # nothing.
    it "answers a one-byte range on the last byte of a single-slice blob" do
      with_large_rehydration do |world|
        tier1 = world[:tier1]
        hash = Digest::SHA256.hexdigest(tier1)
        size = tier1.size
        response = blob_get(world, hash, {"Range" => "bytes=#{size - 1}-#{size - 1}"})
        response.status_code.should eq(206)
        response.headers["Content-Range"].should eq("bytes #{size - 1}-#{size - 1}/#{size}")
        response.body.bytesize.should eq(1)
        response.body.to_slice.should eq(tier1[size - 1, 1])
      end
    end

    # The same equality one chunk in, where it is a boundary rather than
    # an end. The range runs on into chunk 1, so a dropped first byte
    # shortens a body that is otherwise correct -- the failure a length
    # assertion catches and a "does it answer 206" assertion does not.
    it "answers a range beginning on a chunk's last byte and running into the next" do
      with_large_rehydration do |world|
        tier2 = world[:tier2]
        hash = Digest::SHA256.hexdigest(tier2)
        size = tier2.size
        first = Burl::Attachments::CHUNK_BYTES - 1
        last = Burl::Attachments::CHUNK_BYTES + 7
        response = blob_get(world, hash, {"Range" => "bytes=#{first}-#{last}"})
        response.status_code.should eq(206)
        response.headers["Content-Range"].should eq("bytes #{first}-#{last}/#{size}")
        response.body.bytesize.should eq(last - first + 1)
        response.body.to_slice.should eq(tier2[first, last - first + 1])
      end
    end

    it "refuses a range past the end with 416, and says how long the blob is" do
      with_large_rehydration do |world|
        hash = Digest::SHA256.hexdigest(world[:tier1])
        size = world[:tier1].size
        response = blob_get(world, hash, {"Range" => "bytes=#{size + 1}-"})
        response.status_code.should eq(416)
        response.headers["Content-Range"].should eq("bytes */#{size}")
        response.body.should contain("attachment")
      end
    end

    it "sends the whole blob when If-Range names something else" do
      # RFC 9110 §13.1.5. Unreachable from an honest host -- the only
      # ETag this URL can carry is the hash already in it -- and the
      # direction the design is allowed to fail in: a restart, never a
      # splice.
      with_large_rehydration do |world|
        hash = Digest::SHA256.hexdigest(world[:tier2])
        response = blob_get(world, hash,
          {"Range" => "bytes=100-", "If-Range" => %("#{"0" * 64}")})
        response.status_code.should eq(200)
        response.body.bytesize.should eq(world[:tier2].size)
      end
    end

    it "ignores a Range it does not understand rather than failing on it" do
      # The identical list `serve_spec.cr` drives `/burl` with, because
      # it is the identical parser: `#requested_range` takes a size and
      # an etag and has never known which route asked.
      with_large_rehydration do |world|
        hash = Digest::SHA256.hexdigest(world[:tier1])
        {"pages=1-2", "bytes=0-1,4-5", "bytes=zero-", "bytes=-"}.each do |spec|
          response = blob_get(world, hash, {"Range" => spec})
          response.status_code.should eq(200)
          response.body.bytesize.should eq(world[:tier1].size)
        end
      end
    end

    it "serves a range out of a later chunk without reading the chunks before it" do
      # Ticket #398, proved against a real transfer rather than a
      # counter. A second tier-2 attachment goes into the host's own
      # database, **compressible**, so `files.codec` is `deflate` and
      # there is no `length(data)` shortcut -- this is the case
      # `file_chunks.size_raw` exists for. Chunks 0 and 1 are then
      # overwritten with two bytes that are not valid zlib, so a reader
      # that walked them would raise rather than merely be slow.
      #
      # What makes this a proof and not a timing argument: the response
      # is either exactly right, or the host died on chunk 0. There is no
      # third outcome and no threshold to tune -- which is the property
      # `counted_work_spec.cr` argues a load-sensitive check can never
      # have.
      with_large_rehydration do |world|
        chunk = Burl::Attachments::CHUNK_BYTES
        bytes = compressible_bytes(3 * chunk + 4_321)
        hash = Digest::SHA256.hexdigest(bytes)
        attachments = Burl::Attachments.new(world[:db].db)
        attachments.add_chunked(world[:note].id, "walkable.txt", bytes, "text/plain")

        blob = attachments.chunked_blob_for_hash?(hash).not_nil!
        blob.codec.should eq("deflate")
        world[:db].db.exec(
          "UPDATE file_chunks SET data = X'0000' WHERE file_id = :id AND seq < 2", blob.file_id)

        # The range starts *inside* chunk 2 rather than on its boundary:
        # a seek that landed one chunk edge out would still look right to
        # a boundary-aligned example.
        start = (2 * chunk + 4_099).to_i64
        response = blob_get(world, hash, {"Range" => "bytes=#{start}-"})
        response.status_code.should eq(206)
        response.headers["Content-Range"]
          .should eq("bytes #{start}-#{bytes.size - 1}/#{bytes.size}")
        response.body.to_slice.should eq(bytes[start, bytes.size - start])

        # And the poison really was poison: read the same blob from the
        # beginning -- the walk -- and it dies on chunk 0.
        expect_raises(Exception) do
          attachments.chunked_read(blob) { |_| }
        end
      end
    end
  end

  describe Burl::Serve::Client do
    it "parks a partial under the content hash and continues from it" do
      with_large_rehydration do |world|
        with_light(world[:light]) do |copy|
          spool = Burl::Serve::Rehydrate.spool_for(copy)
          handle = Burl::Serve::Rehydrate.plan(copy)
            .find! { |h| h.content_hash == Digest::SHA256.hexdigest(world[:tier2]) }

          # Half a transfer, parked by hand: the bytes are right as far
          # as they go, which is the premise a resume rests on.
          Dir.mkdir_p(spool)
          half = world[:tier2].size // 2
          File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash),
            world[:tier2][0, half])
          Burl::Serve::Client.blob_parked(spool, handle.content_hash).should eq(half)

          bytes = Burl::Serve::Client.blob?(
            world[:host].base_url, world[:gate].code, handle.content_hash,
            spool: spool, expected_size: handle.size_raw)
          bytes.should eq(world[:tier2])
        end
      end
    end

    it "starts over rather than appending when what is parked is already long enough" do
      # A partial at or past the length it claims to be part of is not a
      # resume point: either it overran or the handle moved, and both
      # are answered by asking for the whole thing.
      with_large_rehydration do |world|
        with_light(world[:light]) do |copy|
          spool = Burl::Serve::Rehydrate.spool_for(copy)
          handle = Burl::Serve::Rehydrate.plan(copy)
            .find! { |h| h.content_hash == Digest::SHA256.hexdigest(world[:tier1]) }

          Dir.mkdir_p(spool)
          File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash),
            Bytes.new(handle.size_raw.to_i32 + 10, 7_u8))

          bytes = Burl::Serve::Client.blob?(
            world[:host].base_url, world[:gate].code, handle.content_hash,
            spool: spool, expected_size: handle.size_raw)
          bytes.should eq(world[:tier1])
        end
      end
    end

    it "keeps what arrived when the transfer stops early, and says where" do
      with_large_rehydration do |world|
        with_light(world[:light]) do |copy|
          spool = Burl::Serve::Rehydrate.spool_for(copy)
          handle = Burl::Serve::Rehydrate.plan(copy)
            .find! { |h| h.content_hash == Digest::SHA256.hexdigest(world[:tier2]) }
          half = world[:tier2].size // 2

          head = String.build do |io|
            io << "HTTP/1.1 200 OK\r\n"
            io << "Content-Length: #{world[:tier2].size}\r\n"
            io << %(ETag: "#{handle.content_hash}"\r\n)
            io << "Accept-Ranges: bytes\r\n\r\n"
          end

          with_raw_host(head, world[:tier2][0, half]) do |url|
            expect_raises(Burl::Serve::Client::Incomplete, /#{half} of #{world[:tier2].size}/) do
              Burl::Serve::Client.blob?(url, world[:gate].code, handle.content_hash,
                spool: spool, expected_size: handle.size_raw)
            end
          end

          # Kept, and readable as a resume point without opening it.
          Burl::Serve::Client.blob_parked(spool, handle.content_hash).should eq(half)

          # And the real host finishes it, over a range.
          Burl::Serve::Client.blob?(world[:host].base_url, world[:gate].code,
            handle.content_hash, spool: spool, expected_size: handle.size_raw)
            .should eq(world[:tier2])
        end
      end
    end
  end

  describe Burl::Serve::Rehydrate do
    it "finishes an interrupted re-hydration from what it parked, and leaves no spool" do
      # The whole path: a transfer that stops halfway, a second attempt
      # that asks only for the rest, and a `.burl` whose attachments are
      # byte-identical to the originals. The digest that decides it is
      # `Attachments#fill!`'s, over the assembled file.
      with_large_rehydration do |world|
        with_light(world[:light]) do |copy|
          spool = Burl::Serve::Rehydrate.spool_for(copy)
          handles = Burl::Serve::Rehydrate.plan(copy)
          handles.size.should eq(2)

          # Park half of each, as an interrupted attempt would have.
          Dir.mkdir_p(spool)
          handles.each do |handle|
            source = handle.content_hash == Digest::SHA256.hexdigest(world[:tier1]) ? world[:tier1] : world[:tier2]
            File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash),
              source[0, source.size // 3])
          end
          Burl::Serve::Rehydrate.parked(copy).size.should eq(2)

          report = Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code)
          report.filled.size.should eq(2)
          report.unavailable.should be_empty

          listed = Burl::Attachments.new(copy.db).list(world[:note].id)
          by_name = listed.to_h { |a| {a.filename, a} }
          store = Burl::Attachments.new(copy.db)
          store.open_bytes(by_name["big.txt"]).should eq(world[:tier1])
          store.open_bytes(by_name["big.bin"]).should eq(world[:tier2])

          # Nothing parked and no directory left behind: a finished
          # re-hydration leaves the tree it found.
          Burl::Serve::Rehydrate.parked(copy).should be_empty
          Dir.exists?(spool).should be_false
        end
      end
    end

    it "throws a poisoned partial away, because the gate refused what it assembled into" do
      # A partial seeded with bytes that are not the bytes can never be
      # resumed into a right answer, so keeping it would make every later
      # attempt fail identically while looking like a network problem.
      # The decision is `Attachments#fill!`'s refusal, not a digest taken
      # here -- ADR-0038 §4 keeps the gate in the write.
      with_large_rehydration do |world|
        with_light(world[:light]) do |copy|
          spool = Burl::Serve::Rehydrate.spool_for(copy)
          handle = Burl::Serve::Rehydrate.plan(copy)
            .find! { |h| h.content_hash == Digest::SHA256.hexdigest(world[:tier2]) }
          # Built rather than sliced: `Slice#dup` on a `Bytes` shares the
          # buffer, so mutating one would corrupt the fixture.
          poison = Bytes.new(1_000) { |i| world[:tier2][i] }
          poison[0] = poison[0] ^ 0xff_u8

          Dir.mkdir_p(spool)
          File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash), poison)

          expect_raises(Burl::Attachments::DigestMismatch) do
            Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code,
              handles: [handle])
          end
          Burl::Serve::Client.blob_parked(spool, handle.content_hash).should be_nil

          # And the next attempt, which starts over, succeeds.
          report = Burl::Serve::Rehydrate.apply!(copy, world[:host].base_url, world[:gate].code,
            handles: [handle])
          report.filled.size.should eq(1)
        end
      end
    end

    it "discards what is parked on request, and starts over" do
      with_large_rehydration do |world|
        with_light(world[:light]) do |copy|
          spool = Burl::Serve::Rehydrate.spool_for(copy)
          handles = Burl::Serve::Rehydrate.plan(copy)
          Dir.mkdir_p(spool)
          handles.each do |handle|
            File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash), "junk")
          end

          Burl::Serve::Rehydrate.discard_partials(copy).should eq(2)
          Burl::Serve::Rehydrate.parked(copy).should be_empty
          Dir.exists?(spool).should be_false
        end
      end
    end
  end

  describe Burl::CLI do
    it "names --resume in its usage, because a parked partial is a file somebody finds" do
      stderr = IO::Memory.new
      Burl::CLI.run([] of String, IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
      stderr.to_s.should contain("burl-backend rehydrate PATH URL")
      stderr.to_s.should contain(".PATH.parts/")
    end

    it "says it is resuming, and re-hydrates the rest" do
      with_config do
        with_large_rehydration do |world|
          with_light(world[:light]) do |copy|
            spool = Burl::Serve::Rehydrate.spool_for(copy)
            handle = Burl::Serve::Rehydrate.plan(copy)
              .find! { |h| h.content_hash == Digest::SHA256.hexdigest(world[:tier2]) }
            Dir.mkdir_p(spool)
            File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash),
              world[:tier2][0, 900_000])
          end

          io = IO::Memory.new
          status = Burl::CLI.run(
            ["rehydrate", world[:light], world[:host].base_url, "--code=#{world[:gate].code}"],
            io, IO::Memory.new)
          status.should eq(Burl::CLI::OK)
          io.to_s.should contain("resuming")
          io.to_s.should contain("900000 bytes")
          io.to_s.should contain("2 filled")

          with_light(world[:light]) do |copy|
            Burl::Serve::Rehydrate.plan(copy).should be_empty
          end
        end
      end
    end

    it "discards a parked partial on --resume=false" do
      with_config do
        with_large_rehydration do |world|
          with_light(world[:light]) do |copy|
            spool = Burl::Serve::Rehydrate.spool_for(copy)
            handle = Burl::Serve::Rehydrate.plan(copy).first
            Dir.mkdir_p(spool)
            File.write(Burl::Serve::Client.blob_partial_path(spool, handle.content_hash), "junk")
          end

          io = IO::Memory.new
          status = Burl::CLI.run(
            ["rehydrate", world[:light], world[:host].base_url,
             "--code=#{world[:gate].code}", "--resume=false"],
            io, IO::Memory.new)
          status.should eq(Burl::CLI::OK)
          io.to_s.should contain("discarded 1 partial")
          io.to_s.should_not contain("resuming")
          io.to_s.should contain("2 filled")
        end
      end
    end
  end
end
