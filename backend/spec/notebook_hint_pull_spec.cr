require "./spec_helper"
require "../src/burl/serve"

# A computer that answered for eight characters of a notebook's id (plan 187,
# slice LINKHOME part 4) is believed only once the code has let the asker in
# and it has stated the whole id. One that does not begin so stops the fetch
# there, before this computer keeps anything of it.

private def with_hint_host(&)
  with_test_db do |db|
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil, host_key: Burl::Serve::HostKey.generate)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
    begin
      with_scratch_path("") do |dir|
        Dir.mkdir(dir)
        yield host.base_url, gate, notebook, File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
      end
    ensure
      host.close
    end
  end
end

describe "a fetch of the notebook a link names" do
  it "goes on when the id the computer states begins with the link's eight" do
    with_hint_host do |url, gate, notebook, known, keys|
      identity, _ = Burl::Serve::Client.authenticate(url, gate.code, known_hosts: known, keys: keys,
        notebook_hint: notebook[0, 8])
      identity.notebook.should eq(notebook)
      File.exists?(known).should be_true
    end
  end

  it "stops in its own words when it does not, having kept nothing of that computer" do
    with_hint_host do |url, gate, notebook, known, keys|
      other = notebook.starts_with?("0") ? "11111111" : "00000000"
      expect_raises(Burl::Serve::Client::OtherNotebook, Burl::Serve::Client::OTHER_NOTEBOOK) do
        Burl::Serve::Client.authenticate(url, gate.code, known_hosts: known, keys: keys, notebook_hint: other)
      end
      File.exists?(known).should be_false
      File.exists?(keys).should be_false
    end
  end
end
