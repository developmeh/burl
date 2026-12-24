require "./spec_helper"
require "../src/burl/serve"

# A pulled copy is the notebook it was pulled from, by its id as by its notes
# (plan 187, slice LINKHOME part 5). So a pull goes by diff only from a
# computer serving the puller's own notebook; from any other, and from one
# that says none, the whole file is fetched.

private def pdi_id(db : Burl::Database) : String
  Burl::Identity::Link.notebook_of(db.db).not_nil!
end

# Serves `home` and yields a signed-in puller's view of it.
private def pdi_served(home : Burl::Database, &)
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, host_key: Burl::Serve::HostKey.generate)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    with_scratch_path("") do |dir|
      Dir.mkdir(dir)
      url = host.base_url
      identity = Burl::Serve::Client.identify(url, gate.code, known: File.join(dir, "known_hosts"),
        keys: File.join(dir, "known_host_keys"))
      yield url, gate.code, identity, Burl::Serve::Client.roots(url, gate.code, identity), File.join(dir, "pulled.burl")
    end
  ensure
    host.close
  end
end

describe "a pull by diff" do
  it "is not made from a computer serving another notebook" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Plan", "first")
      home.save
      with_test_db do |desk|
        pdi_id(desk).should_not eq(pdi_id(home)) # the control
        pdi_served(home) do |url, code, identity, roots, pulled|
          Burl::Serve::Client.pull_by_diff(desk, url, code, identity, roots, pulled).should be_nil
          File.exists?(pulled).should be_false
        end
      end
    end
  end

  it "gives a copy of the same notebook that notebook's id" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Plan", "first")
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          Burl::Notes.new(home.db).create(nil, "Later", "second")
          home.save
          pdi_served(home) do |url, code, identity, roots, pulled|
            got = Burl::Serve::Client.pull_by_diff(desk, url, code, identity, roots, pulled)
            got.try(&.size).should_not be_nil # it did go by diff
            copy = Burl::Database.open(pulled)
            begin
              pdi_id(copy).should eq(pdi_id(home))
            ensure
              copy.close
            end
          end
        ensure
          desk.close
        end
      end
    end
  end

  it "is not made when the computer has not said which notebook it serves" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Plan", "first")
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          pdi_served(home) do |url, code, _identity, roots, pulled|
            Burl::Serve::Client.pull_by_diff(desk, url, code, nil, roots, pulled).should be_nil
          end
        ensure
          desk.close
        end
      end
    end
  end
end
