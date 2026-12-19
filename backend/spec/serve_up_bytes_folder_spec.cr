require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# Plan 2638, SP1: bytes sent ahead of an upload wait in a folder each host
# makes for itself under its spool, 0700 and with a random name, removed
# when the host stops. The sweep walks only that folder and tests every
# entry without following links: only regular files are counted, spent or
# swept. A chunked file is checked and stored from one open of it.

# Each file an upload's body was written to, as it was written.
SUBF_BODIES = [] of String

class Burl::Serve::Host
  private def up_spool(source : IO?, file : File, digest : OpenSSL::Digest, cap : Int64) : Int64?
    SUBF_BODIES << file.path
    previous_def
  end
end

# A home with one note, served on 127.0.0.1 with receiving on, and a spool
# folder of the example's own.
private def subf_with_host(spool : String? = nil, &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Home note", body: "one")
    home.save
    dir = spool || File.join(Dir.tempdir, "subf-spool-#{Random::Secure.hex(4)}")
    Dir.mkdir_p(dir)
    begin
      subf_serve(home, dir) { |host, gate| yield host, gate, home, dir }
    ensure
      FileUtils.rm_rf(dir) if spool.nil?
    end
  end
end

private def subf_serve(home : Burl::Database, spool : String, &)
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, spool, log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    yield host, gate
  ensure
    host.close
  end
end

private def subf_send_bytes(host : Burl::Serve::Host, gate : Burl::Serve::Gate, body : String | Bytes) : Int32
  digest = Digest::SHA256.hexdigest(body)
  HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_FILE_ROUTE}?digest=#{digest}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: body).status_code
end

# An admitted /sync/up whose body is not an upload: the host sweeps, then
# answers 400.
private def subf_sweep(host : Burl::Serve::Host, gate : Burl::Serve::Gate) : Nil
  HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_ROUTE}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: "{}").status_code.should eq(400)
end

# Where the code holder's bytes for `body` wait on `host`.
private def subf_waiting(host : Burl::Serve::Host, body : String | Bytes) : String
  File.join(host.@up_bytes_root.not_nil!, Digest::SHA256.hexdigest(Burl::Fork::CODE_HOLDER)[0, 16], Digest::SHA256.hexdigest(body))
end

# The regular files directly in `host`'s own folder: an upload's body
# while it is read, and nothing once the request is answered.
private def subf_body_files(host : Burl::Serve::Host) : Array(String)
  root = host.@up_bytes_root.not_nil!
  Dir.children(root).select { |name| File.info?(File.join(root, name), follow_symlinks: false).try(&.file?) }
end

private def subf_old(path : String) : Nil
  File.utime(Time.utc - 2.hours, Time.utc - 2.hours, path)
end

private def subf_mode(path : String) : Int32
  File.info(path).permissions.value.to_i32 & 0o777
end

# A folder outside the spool holding an old file, and an old file in a
# subfolder: the folder an existing sync-up-bytes that is a link, or a
# link in the host's folder, names.
private def subf_target(&)
  target = File.join(Dir.tempdir, "subf-target-#{Random::Secure.hex(4)}")
  Dir.mkdir_p(File.join(target, "sub"))
  File.chmod(target, 0o755)
  {File.join(target, "old.txt"), File.join(target, "sub", "old-in-sub.txt")}.each do |path|
    File.write(path, "kept")
    subf_old(path)
  end
  begin
    yield target
  ensure
    FileUtils.rm_rf(target)
  end
end

private def subf_target_intact(target : String) : Nil
  File.exists?(File.join(target, "old.txt")).should be_true
  File.exists?(File.join(target, "sub", "old-in-sub.txt")).should be_true
  subf_mode(target).should eq(0o755)
  Dir.children(target).sort.should eq(["old.txt", "sub"])
end

describe "bytes sent ahead of an upload (plan 2638, SP1)" do
  it "wait in a 0700 folder the host made under its spool, and nothing is named sync-up-bytes" do
    subf_with_host do |host, gate, _home, spool|
      host.@up_bytes_root.should be_nil
      subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
      root = host.@up_bytes_root.not_nil!
      File.dirname(root).should eq(spool)
      subf_mode(root).should eq(0o700)
      File.info(root).owner_id.should eq(LibC.getuid.to_s)
      Dir.children(root).each { |holder| subf_mode(File.join(root, holder)).should eq(0o700) }
      File.exists?(subf_waiting(host, "bytes sent ahead")).should be_true
      File.exists?(File.join(spool, "sync-up-bytes")).should be_false
    end
  end

  it "are in a folder that goes when the host stops" do
    spool = File.join(Dir.tempdir, "subf-spool-#{Random::Secure.hex(4)}")
    begin
      root = nil.as(String?)
      subf_with_host(spool) do |host, gate, _home, _spool|
        subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
        root = host.@up_bytes_root
      end
      Dir.exists?(root.not_nil!).should be_false
      Dir.children(spool).should be_empty
    ensure
      FileUtils.rm_rf(spool)
    end
  end

  it "leave a folder named sync-up-bytes in the spool, and what its link reaches, as they are" do
    subf_target do |target|
      subf_with_host do |host, gate, _home, spool|
        existing = File.join(spool, "sync-up-bytes")
        Dir.mkdir(existing)
        File.symlink(target, File.join(existing, "0123456789abcdef"))
        subf_sweep(host, gate)
        subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
        subf_target_intact(target)
        Dir.children(existing).should eq(["0123456789abcdef"])
        File.symlink?(File.join(existing, "0123456789abcdef")).should be_true
      end
    end
  end

  it "leave an existing sync-up-bytes that is a link, and the folder it names, as they are" do
    subf_target do |target|
      subf_with_host do |host, gate, _home, spool|
        existing = File.join(spool, "sync-up-bytes")
        File.symlink(target, existing)
        subf_sweep(host, gate)
        subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
        subf_target_intact(target)
        File.symlink?(existing).should be_true
      end
    end
  end

  it "never read, sweep or delete an old sync-up-bytes folder in the spool" do
    subf_with_host do |host, gate, _home, spool|
      old_root = File.join(spool, "sync-up-bytes")
      holder = File.join(old_root, Digest::SHA256.hexdigest(Burl::Fork::CODE_HOLDER)[0, 16])
      Dir.mkdir_p(holder)
      body = "bytes an older release kept"
      waiting = File.join(holder, Digest::SHA256.hexdigest(body))
      File.write(waiting, body)
      subf_old(waiting)
      File.chmod(old_root, 0o755)
      subf_sweep(host, gate)
      subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
      File.exists?(waiting).should be_true
      subf_mode(old_root).should eq(0o755)
      Dir.children(holder).should eq([File.basename(waiting)])
    end
  end

  it "skip links inside the host's own folder: neither target is deleted or counted" do
    subf_target do |target|
      subf_with_host do |host, gate, _home, _spool|
        subf_send_bytes(host, gate, "first bytes").should eq(204)
        root = host.@up_bytes_root.not_nil!
        holder = File.dirname(subf_waiting(host, "first bytes"))
        File.symlink(target, File.join(root, "fedcba9876543210"))
        File.symlink(File.join(target, "old.txt"), File.join(holder, "e" * 64))
        # One real file waits; the links would make three.
        host.up_files_cap = 2
        subf_sweep(host, gate)
        subf_send_bytes(host, gate, "second bytes").should eq(204)
        subf_target_intact(target)
      end
    end
  end

  it "still sweep an old regular file, and still count a fresh one against the caps" do
    subf_with_host do |host, gate, _home, _spool|
      subf_send_bytes(host, gate, "stale bytes").should eq(204)
      stale = subf_waiting(host, "stale bytes")
      subf_old(stale)
      subf_sweep(host, gate)
      File.exists?(stale).should be_false
      host.up_files_cap = 1
      subf_send_bytes(host, gate, "fresh bytes").should eq(204)
      subf_send_bytes(host, gate, "more bytes").should eq(413)
      File.exists?(subf_waiting(host, "fresh bytes")).should be_true
    end
  end

  it "sent to one host on a shared spool are not counted, spent or swept by another" do
    subf_with_host do |first, first_gate, home, spool|
      subf_send_bytes(first, first_gate, "first host's bytes").should eq(204)
      waiting = subf_waiting(first, "first host's bytes")
      subf_serve(home, spool) do |second, second_gate|
        second.up_files_cap = 1
        subf_send_bytes(second, second_gate, "second host's bytes").should eq(204)
        second.@up_bytes_root.should_not eq(first.@up_bytes_root)
        subf_old(waiting)
        subf_sweep(second, second_gate)
        File.exists?(waiting).should be_true
      end
      File.exists?(waiting).should be_true
    end
  end

  it "sent before a restart are lacking after it, and the upload drains once they are sent again" do
    spool = File.join(Dir.tempdir, "subf-spool-#{Random::Secure.hex(4)}")
    Dir.mkdir(spool)
    begin
      with_test_db do |home|
        Burl::Notes.new(home.db).create(nil, "Home note", body: "one")
        home.save
        with_scratch_path do |path|
          home.publish_snapshot_to(path)
          sender = Burl::Database.open(path)
          begin
            id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
            bytes = "picture bytes".to_slice
            Burl::Attachments.new(sender.db).add(id, "pic.png", bytes, "image/png")
            sender.save
            subf_serve(home, spool) do |first, first_gate|
              subf_send_bytes(first, first_gate, bytes).should eq(204)
            end
            held = home.merkle.roots.map(&.hash).uniq
            subf_serve(home, spool) do |second, second_gate|
              body = Burl::SyncExchange.up(sender, held).to_json
              response = HTTP::Client.post("#{second.base_url}#{Burl::Serve::Host::SYNC_UP_ROUTE}",
                headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => second_gate.code}, body: body)
              response.status_code.should eq(409)
              JSON.parse(response.body)["lacking"].as_a.map(&.as_s).should eq([Burl::Attachments.content_digest(bytes)])
              Burl::Serve::Client.send_up(second.base_url, second_gate.code, sender, held).not_nil!.nothing_to_do.should be_false
              subf_body_files(second).should be_empty
            end
          ensure
            sender.close
          end
        end
      end
    ensure
      FileUtils.rm_rf(spool)
    end
  end
end

describe "a chunked file sent ahead of an upload (plan 2638, SP1)" do
  it "is stopped, and nothing stored, when its bytes change between the check and the store" do
    subf_with_host do |host, gate, home, _spool|
      with_scratch_path do |path|
        home.publish_snapshot_to(path)
        sender = Burl::Database.open(path)
        begin
          id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
          bytes = Random.new(7).random_bytes(300_000)
          Burl::Attachments.new(sender.db).add_chunked(id, "big.bin", bytes, "application/octet-stream")
          sender.save
          digest = Burl::Attachments.content_digest(bytes)
          changed = false
          Burl::Import::Received.between_passes = ->(spooled : String) {
            File.open(spooled, "r+") { |file| file.write(Bytes.new(16, 0x41_u8)) }
            changed = true
            nil
          }
          chunks = home.db.scalar("SELECT count(*) FROM file_chunks").as(Int64)
          begin
            Burl::Serve::Client.send_up(host.base_url, gate.code, sender, home.merkle.roots.map(&.hash).uniq).should be_nil
          ensure
            Burl::Import::Received.between_passes = nil
          end
          changed.should be_true
          home.db.scalar("SELECT count(*) FROM files WHERE content_hash = ?", digest).as(Int64).should eq(0)
          home.db.scalar("SELECT count(*) FROM file_chunks").as(Int64).should eq(chunks)
        ensure
          sender.close
        end
      end
    end
  end

  it "is stored when its bytes stay as they were checked" do
    subf_with_host do |host, gate, home, _spool|
      with_scratch_path do |path|
        home.publish_snapshot_to(path)
        sender = Burl::Database.open(path)
        begin
          id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
          bytes = Random.new(8).random_bytes(300_000)
          Burl::Attachments.new(sender.db).add_chunked(id, "big.bin", bytes, "application/octet-stream")
          sender.save
          called = false
          Burl::Import::Received.between_passes = ->(_spooled : String) { called = true; nil }
          begin
            Burl::Serve::Client.send_up(host.base_url, gate.code, sender, home.merkle.roots.map(&.hash).uniq).not_nil!
          ensure
            Burl::Import::Received.between_passes = nil
          end
          called.should be_true
          handle = Burl::Attachments.file_by_digest(home.db, Burl::Attachments.content_digest(bytes)).not_nil![0]
          Burl::Attachments.file_bytes?(home.db, handle).should eq(bytes)
        ensure
          sender.close
        end
      end
    end
  end
end

describe "the body of an upload (plan 2638, SP1)" do
  it "is written in the host's own folder, so only that folder sits directly in the spool" do
    subf_with_host do |host, gate, _home, spool|
      since = SUBF_BODIES.size
      subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
      subf_sweep(host, gate)
      bodies = SUBF_BODIES[since..]
      bodies.size.should eq(2)
      bodies.each { |body| File.dirname(body).should eq(host.@up_bytes_root.not_nil!) }
      Dir.children(spool).should eq([File.basename(host.@up_bytes_root.not_nil!)])
      Dir.children(spool).each do |name|
        name.should start_with("burl-sync-up-")
        File.info(File.join(spool, name), follow_symlinks: false).directory?.should be_true
      end
    end
  end

  it "is gone once the request is answered, when it is taken and when it is refused" do
    subf_with_host do |host, gate, _home, spool|
      subf_send_bytes(host, gate, "bytes sent ahead").should eq(204)
      subf_body_files(host).should be_empty
      HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_FILE_ROUTE}?digest=#{"a" * 64}",
        headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: "not those bytes").status_code.should eq(400)
      subf_body_files(host).should be_empty
      subf_sweep(host, gate)
      subf_body_files(host).should be_empty
      Dir.children(spool).should eq([File.basename(host.@up_bytes_root.not_nil!)])
    end
  end
end
