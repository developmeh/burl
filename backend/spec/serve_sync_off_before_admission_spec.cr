require "./spec_helper"
require "../src/burl/serve"

# L2 (security pass 1, fix batch 2): a caller with no credential learned
# whether sync was on, and made the host walk its spool, because three sync
# routes answered "route off" and swept before admitting the caller. Every
# route admits first: a request with no code is 401 whatever the route's
# state, and the spool is not touched.

private def with_sync_host(receive : Bool = false, &)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, receive_enabled: receive, log: nil)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate
    ensure
      host.close
    end
  end
end

# A stale spooled byte file, old enough for the sweep to delete it: sent
# ahead with the code, into the folder the host made, then aged.
private def plant_stale_bytes(host : Burl::Serve::Host, gate : Burl::Serve::Gate) : String
  digest = Digest::SHA256.hexdigest("stale")
  HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::SYNC_UP_FILE_ROUTE}?digest=#{digest}",
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: "stale").status_code.should eq(204)
  path = File.join(host.@up_bytes_root.not_nil!, Digest::SHA256.hexdigest(Burl::Fork::CODE_HOLDER)[0, 16], digest)
  File.utime(Time.utc - 2.hours, Time.utc - 2.hours, path)
  path
end

describe "the sync routes admit before they answer or sweep (L2)" do
  it "answers a code-less POST with 401 whether sync is on or off" do
    with_sync_host do |host, _gate|
      [true, false].each do |on|
        host.sync_enabled = on
        ["/sync/up", "/sync/up/file?digest=#{"a" * 64}", "/sync/tree"].each do |route|
          HTTP::Client.post("#{host.base_url}#{route}", body: "{}").status_code.should eq(401), "#{route} with sync #{on ? "on" : "off"}"
        end
      end
    end
  end

  it "does not sweep the spool for a code-less POST" do
    with_sync_host(receive: true) do |host, gate|
      stale = plant_stale_bytes(host, gate)
      ["/sync/up", "/sync/up/file?digest=#{"a" * 64}"].each do |route|
        HTTP::Client.post("#{host.base_url}#{route}", body: "{}").status_code.should eq(401)
        File.exists?(stale).should be_true, "#{route} swept before admitting"
      end
    end
  end

  it "still answers 404 to an admitted caller when sync is off (control)" do
    with_sync_host do |host, gate|
      host.sync_enabled = false
      coded = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
      ["/sync/up", "/sync/up/file?digest=#{"a" * 64}", "/sync/tree"].each do |route|
        HTTP::Client.post("#{host.base_url}#{route}", headers: coded, body: "{}").status_code.should eq(404), route
      end
    end
  end

  it "still sweeps for an admitted caller (control)" do
    with_sync_host(receive: true) do |host, gate|
      stale = plant_stale_bytes(host, gate)
      coded = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}
      HTTP::Client.post("#{host.base_url}/sync/up", headers: coded, body: "{}")
      File.exists?(stale).should be_false
    end
  end
end
