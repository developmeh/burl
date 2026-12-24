require "./spec_helper"
require "../src/burl/serve"

# A copy pulled by diff is the notebook it was pulled from, by its id as by
# its notes (plan 187, slice LINKHOME part 5), also when the notebook that
# pulled it is another one.

private def pdi_id(db : Burl::Database) : String
  Burl::Identity::Link.notebook_of(db.db).not_nil!
end

describe "a pull by diff into another notebook" do
  it "gives the copy the id of the notebook it was pulled from" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Plan", "first")
      home.save
      with_test_db do |desk|
        pdi_id(desk).should_not eq(pdi_id(home)) # the control
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil, host_key: Burl::Serve::HostKey.generate)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          with_scratch_path("") do |dir|
            Dir.mkdir(dir)
            pulled = File.join(dir, "pulled.burl")
            url = host.base_url
            identity = Burl::Serve::Client.identify(url, gate.code, known: File.join(dir, "known_hosts"),
              keys: File.join(dir, "known_host_keys"))
            roots = Burl::Serve::Client.roots(url, gate.code, identity)
            got = Burl::Serve::Client.pull_by_diff(desk, url, gate.code, identity, roots, pulled)
            got.try(&.size).should_not be_nil # it did go by diff
            copy = Burl::Database.open(pulled)
            begin
              pdi_id(copy).should eq(pdi_id(home))
            ensure
              copy.close
            end
          end
        ensure
          host.close
        end
      end
    end
  end
end
