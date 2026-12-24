require "./spec_helper"
require "../src/burl/phone_engine"

# A link may name its notebook by the first eight characters of its id. The
# app's copies sit in folders named "nb1", "nb2", so it asks each copy which
# notebook it is.

describe "the notebook a copy on the phone is" do
  it "is home's, read from the copy it pulled, and none for no copy" do
    saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Review", body: "text")
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, log: nil, host_key: Burl::Serve::HostKey.generate,
        forks_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      stable_id = Burl::Notes.new(db.db).find(note.id).not_nil!.stable_id
      begin
        with_scratch_path(".app") do |app|
          Burl::PhoneEngine.home!(app)
          with_scratch_path("") do |dir|
            Dir.mkdir(dir)
            copy = File.join(dir, "copy.burl")
            Burl::PhoneEngine.pull_first(host.base_url, gate.code, stable_id, copy)
            Burl::PhoneEngine.notebook_at(copy).should eq(Burl::Identity::Link.notebook_of(db.db))
            Burl::PhoneEngine.notebook_at(File.join(dir, "absent.burl")).should eq("")
          end
        end
      ensure
        host.close
        saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      end
    end
  end
end
