require "./spec_helper"
# Everything, for `App`, on `serve_close_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1507, FIX F3 (desk test 1639, 2026-11-21): the Serve panel's host
# answers the routes a phone adds a notebook with. At the desk a phone
# picking "home on nixos" was refused with "forking is disabled on this
# host", because the panel's host never turned forks on.
private def with_forks_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Recipes")
        yield Burl::UI::App.new(notes, db), db
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def forks_serving(host : Burl::Serve::Host, &)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  Fiber.yield
  begin
    yield host
  ensure
    host.close
  end
end

describe "the Serve panel's host and a phone (FIX F3)" do
  it "lists titles and forks a note for a phone holding the code" do
    with_forks_app do |app, _db|
      gate = Burl::Serve::Gate.new
      forks_serving(app.serve_host_for(gate, Burl::Serve::HostKey.generate)) do |host|
        identity = Burl::Serve::Client.identify(host.base_url, gate.code)
        titles = Burl::Serve::Client.titles(host.base_url, gate.code, identity)
        titles.map(&.title).should contain("Recipes")
        recipes = titles.find! { |t| t.title == "Recipes" }

        response = HTTP::Client.post("#{host.base_url}#{Burl::Serve::Host::FORK_ROUTE}?note=#{recipes.id}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(200)
        response.headers[Burl::Serve::Host::COPY_HEADER]?.should_not be_nil
      end
    end
  end

  # The control: a host built as the panel's was before F3 refuses the
  # same request, so the example above fails without `forks_enabled`.
  it "is refused by a host with forks off, which is what the panel ran before" do
    with_forks_app do |_app, db|
      gate = Burl::Serve::Gate.new
      forks_serving(Burl::Serve::Host.new(db, gate, log: nil)) do |host|
        response = HTTP::Client.get("#{host.base_url}#{Burl::Serve::Host::TITLES_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
        response.status_code.should eq(403)
        response.body.should contain("forking is disabled")
      end
    end
  end
end
