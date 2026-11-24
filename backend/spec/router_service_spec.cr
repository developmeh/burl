require "./spec_helper"
require "../src/burl/router"

# Plan 1629, SLICE ROUTER-2: the router service's control side, driven the
# way the window and the terminal verbs drive it, over a real unix socket.
# Nothing here serves a notebook over HTTP; `RecordingHosting` stands in
# for what will, so the service's decisions can be read off what it asked.

private def with_dir(&)
  dir = File.tempname("burl-router-spec")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def make_notebook(dir : String, file : String) : String
  path = File.join(dir, file)
  Burl::Database.create(path).close
  path
end

class RecordingHosting < Burl::Router::Hosting
  getter calls = [] of String
  property fail_on : String? = nil

  def serve(notebook : Burl::Router::Notebook) : Nil
    raise "no room on the port" if notebook.name == @fail_on
    @calls << "serve #{notebook.name}"
  end

  def unserve(name : String) : Nil
    @calls << "unserve #{name}"
  end

  def state(name : String) : String?
    @calls.reverse_each do |call|
      return "serving" if call == "serve #{name}"
      return nil if call == "unserve #{name}"
    end
    nil
  end
end

# A running service over a socket in `dir`, closed afterwards.
private def with_service(dir : String, hosting : Burl::Router::Hosting = RecordingHosting.new, &)
  settings = Burl::Router::Settings.new(File.join(dir, "config"))
  socket = File.join(dir, "r.sock")
  service = Burl::Router::Service.new(settings, hosting, socket, log: nil)
  service.start
  begin
    yield service, Burl::Router::Control::Client.new(socket, 2.seconds), settings
  ensure
    service.close
  end
end

private def names(reply : JSON::Any) : Array(String)
  reply.as_a.map(&.["name"].as_s)
end

describe Burl::Router::Service do
  it "lists what is attached, with each one's state and address" do
    with_dir do |dir|
      with_service(dir) do |_service, client, _settings|
        names(client.call("list")).should be_empty

        client.call("attach", {"path" => make_notebook(dir, "recipes.burl")})
        listed = client.call("list").as_a
        listed.size.should eq(1)
        listed[0]["name"].as_s.should eq("recipes")
        listed[0]["address"].as_s.should eq("/n/recipes/")
        listed[0]["state"].as_s.should eq("serving")
      end
    end
  end

  it "attaches while it runs, tells its hosting, and keeps the list for the next start" do
    with_dir do |dir|
      hosting = RecordingHosting.new
      with_service(dir, hosting) do |_service, client, settings|
        client.call("attach", {"path" => make_notebook(dir, "recipes.burl"), "name" => "kitchen"})
        hosting.calls.should eq(["serve kitchen"])
        settings.notebooks.map(&.name).should eq(["kitchen"])
      end

      again = RecordingHosting.new
      with_service(dir, again) do |_service, client, _settings|
        again.calls.should eq(["serve kitchen"])
        names(client.call("list")).should eq(["kitchen"])
      end
    end
  end

  it "detaches without touching the file, and stops serving it" do
    with_dir do |dir|
      hosting = RecordingHosting.new
      with_service(dir, hosting) do |_service, client, settings|
        file = make_notebook(dir, "recipes.burl")
        before = File.read(file)
        client.call("attach", {"path" => file})
        client.call("detach", {"name" => "recipes"})

        names(client.call("list")).should be_empty
        settings.notebooks.should be_empty
        hosting.calls.should eq(["serve recipes", "unserve recipes"])
        File.read(file).should eq(before)
      end
    end
  end

  it "pauses a notebook, reports it paused, and serves it again on resume" do
    with_dir do |dir|
      hosting = RecordingHosting.new
      with_service(dir, hosting) do |_service, client, _settings|
        client.call("attach", {"path" => make_notebook(dir, "recipes.burl")})
        client.call("pause", {"name" => "recipes"})
        client.call("list").as_a[0]["state"].as_s.should eq("paused")
        hosting.state("recipes").should be_nil

        client.call("resume", {"name" => "recipes"})
        client.call("list").as_a[0]["state"].as_s.should eq("serving")
      end
    end
  end

  it "starts without a paused notebook or one whose file is gone, and says which is which" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(make_notebook(dir, "recipes.burl"))
      settings.attach(make_notebook(dir, "paused.burl"))
      settings.attach(make_notebook(dir, "gone.burl"))
      settings.pause!("paused")
      File.delete(File.join(dir, "gone.burl"))

      hosting = RecordingHosting.new
      service = Burl::Router::Service.new(settings, hosting, File.join(dir, "r.sock"), log: nil)
      service.start
      begin
        hosting.calls.should eq(["serve recipes"])
        service.rows.map { |row| {row.name, row.state} }.should eq(
          [{"recipes", "serving"}, {"paused", "paused"}, {"gone", "missing"}])
      ensure
        service.close
      end
    end
  end

  it "reports a notebook that fails to serve as failed, and still serves the others" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(make_notebook(dir, "bad.burl"))
      settings.attach(make_notebook(dir, "good.burl"))

      hosting = RecordingHosting.new
      hosting.fail_on = "bad"
      service = Burl::Router::Service.new(settings, hosting, File.join(dir, "r.sock"), log: nil)
      service.start
      begin
        hosting.calls.should eq(["serve good"])
        bad = service.rows.find! { |row| row.name == "bad" }
        bad.state.should eq("failed")
        bad.detail.should eq("no room on the port")
        service.rows.find! { |row| row.name == "good" }.state.should eq("serving")
      ensure
        service.close
      end
    end
  end

  it "answers a refusal with the sentence that says what to change" do
    with_dir do |dir|
      with_service(dir) do |_service, client, _settings|
        file = make_notebook(dir, "recipes.burl")
        client.call("attach", {"path" => file})

        expect_raises(Burl::Router::Refused, /is already attached as recipes/) { client.call("attach", {"path" => file, "name" => "again"}) }
        expect_raises(Burl::Router::Refused, /no notebook named nope is attached/) { client.call("detach", {"name" => "nope"}) }
        expect_raises(Burl::Router::Refused, /this command needs "path"/) { client.call("attach") }
        expect_raises(Burl::Router::Refused, /"restart" is not a router command/) { client.call("restart") }
        # The refusals changed nothing.
        names(client.call("list")).should eq(["recipes"])
      end
    end
  end

  it "refuses a line that is not JSON, and a request over the limit, and goes on answering" do
    with_dir do |dir|
      with_service(dir) do |service, client, _settings|
        UNIXSocket.open(service.socket_path) do |socket|
          socket << "this is not json\n"
          JSON.parse(socket.gets.not_nil!)["error"].as_s.should contain("one JSON object on a line")
        end
        UNIXSocket.open(service.socket_path) do |socket|
          socket << "{\"cmd\":\"" << "a" * (Burl::Router::Control::MAX_LINE + 10) << "\"}\n"
          JSON.parse(socket.gets.not_nil!)["error"].as_s.should contain("over #{Burl::Router::Control::MAX_LINE} bytes")
        end
        names(client.call("list")).should be_empty
      end
    end
  end

  it "makes the socket the user's alone" do
    with_dir do |dir|
      with_service(dir) do |service, _client, _settings|
        File.info(service.socket_path).permissions.should eq(File::Permissions.new(0o600))
        File.info(service.socket_path, follow_symlinks: false).type.socket?.should be_true
      end
    end
  end

  it "refuses to start a second service on a socket that answers" do
    with_dir do |dir|
      with_service(dir) do |service, client, _settings|
        second = Burl::Router::Service.new(Burl::Router::Settings.new(File.join(dir, "config")),
          RecordingHosting.new, service.socket_path, log: nil)
        expect_raises(Burl::Router::Refused, /a router service is already running/) { second.start }
        # The first is still the one that answers.
        names(client.call("list")).should be_empty
      end
    end
  end

  it "replaces a socket file a dead service left, and never a file that is not a socket" do
    with_dir do |dir|
      path = File.join(dir, "r.sock")
      # A stale socket: a second name for a bound socket, which stays
      # when the first is closed and has nobody listening behind it.
      live = UNIXServer.new(File.join(dir, "live.sock"))
      File.link(File.join(dir, "live.sock"), path)
      live.close
      File.info(path, follow_symlinks: false).type.socket?.should be_true

      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      service = Burl::Router::Service.new(settings, RecordingHosting.new, path, log: nil)
      service.start
      begin
        names(Burl::Router::Control::Client.new(path, 2.seconds).call("list")).should be_empty
      ensure
        service.close
      end

      File.write(path, "mine")
      refused = Burl::Router::Service.new(settings, RecordingHosting.new, path, log: nil)
      expect_raises(Burl::Router::Refused, /is not a socket, so the router will not replace it/) { refused.start }
      File.read(path).should eq("mine")
    end
  end

  it "refuses a socket path too long for a socket before it touches anything" do
    with_dir do |dir|
      long = File.join(dir, "a" * Burl::Router::SocketPath::LIMIT)
      service = Burl::Router::Service.new(Burl::Router::Settings.new(File.join(dir, "config")),
        RecordingHosting.new, long, log: nil)
      expect_raises(Burl::Router::Refused, /bytes, and this system allows/) { service.start }
      Dir.children(dir).should be_empty
    end
  end
end

describe Burl::Router::Control::Client do
  it "says no service is answering when there is no socket, and when the socket is stale" do
    with_dir do |dir|
      client = Burl::Router::Control::Client.new(File.join(dir, "r.sock"), 1.second)
      expect_raises(Burl::Router::Control::Down, /no router service is answering at/) { client.call("list") }

      live = UNIXServer.new(File.join(dir, "live.sock"))
      File.link(File.join(dir, "live.sock"), File.join(dir, "r.sock"))
      live.close
      expect_raises(Burl::Router::Control::Down, /no router service is answering at/) { client.call("list") }
    end
  end

  it "says a service is slow when something accepts and does not answer" do
    with_dir do |dir|
      path = File.join(dir, "r.sock")
      server = UNIXServer.new(path)
      spawn do
        # Accepts, reads nothing, answers nothing, and keeps the socket open.
        held = server.accept?
        sleep 1.second
        held.try(&.close)
      end
      begin
        client = Burl::Router::Control::Client.new(path, 100.milliseconds)
        expect_raises(Burl::Router::Control::Slow, /did not answer within/) { client.call("list") }
      ensure
        server.close
      end
    end
  end

  # Plan 1702: the window's Receiving tick. The choice is saved, shown in
  # the list, and the notebook is served again so the new choice is what
  # it answers with.
  it "sets a notebook's receive choice, lists it, and serves the notebook again" do
    with_dir do |dir|
      hosting = RecordingHosting.new
      with_service(dir, hosting) do |_service, client, settings|
        client.call("attach", {"path" => make_notebook(dir, "recipes.burl")})
        client.call("list").as_a[0]["receive"].as_bool.should be_false

        reply = client.call("set-receive", {"name" => "recipes", "on" => "true"})
        reply["receive"].as_bool.should be_true
        settings.find("recipes").not_nil!.receive.should be_true
        client.call("list").as_a[0]["receive"].as_bool.should be_true
        hosting.calls.last(2).should eq(["unserve recipes", "serve recipes"])

        client.call("set-receive", {"name" => "recipes", "on" => "false"})["receive"].as_bool.should be_false
        client.call("list").as_a[0]["receive"].as_bool.should be_false
      end
    end
  end

  it "does not serve a paused notebook when its receive choice changes" do
    with_dir do |dir|
      hosting = RecordingHosting.new
      with_service(dir, hosting) do |_service, client, _settings|
        client.call("attach", {"path" => make_notebook(dir, "recipes.burl")})
        client.call("pause", {"name" => "recipes"})
        client.call("set-receive", {"name" => "recipes", "on" => "true"})
        client.call("list").as_a[0]["state"].as_s.should eq("paused")
        hosting.state("recipes").should be_nil
      end
    end
  end

  it "refuses set-receive for an unknown notebook and for an answer that is not true or false" do
    with_dir do |dir|
      with_service(dir) do |_service, client, settings|
        client.call("attach", {"path" => make_notebook(dir, "recipes.burl")})
        expect_raises(Burl::Router::Refused, /no notebook named ghost is attached/) do
          client.call("set-receive", {"name" => "ghost", "on" => "true"})
        end
        expect_raises(Burl::Router::Refused, /"on" must be true or false/) do
          client.call("set-receive", {"name" => "recipes", "on" => "maybe"})
        end
        expect_raises(Burl::Router::Refused, /needs "on"/) { client.call("set-receive", {"name" => "recipes"}) }
        settings.find("recipes").not_nil!.receive.should be_false
      end
    end
  end
end

# The accept loop hands each connection to its own fiber. A fiber made with a
# block reads the loop's variable when it starts, so two connections already
# waiting when the loop wakes (the window and a terminal verb at once) left one
# socket handled twice and the other never read. These make every connection
# before anything yields, so the accept fiber meets them queued.
#
# `with_service` yields straight after `start`, which only spawns the accept
# fiber: nothing here parks until the first read.

# Connects once per line first, writes every request, then reads each reply.
# A reply that never comes is nil (the read times out).
private def queued_replies(socket : String, lines : Array(String)) : Array(String?)
  sockets = lines.map { UNIXSocket.new(socket) }
  begin
    sockets.zip(lines) do |client, line|
      client << line << '\n'
      client.flush
    end
    sockets.map do |client|
      client.read_timeout = 1.second
      begin
        client.gets
      rescue IO::TimeoutError
        nil
      end
    end
  ensure
    sockets.each(&.close)
  end
end

describe "Burl::Router::Service control connections queued together" do
  it "answers every one of two requests queued before the accept fiber runs" do
    with_dir do |dir|
      with_service(dir) do |_service, _client, _settings|
        replies = queued_replies(File.join(dir, "r.sock"), [%({"cmd":"list"}), %({"cmd":"list"})])
        replies.compact.size.should eq(2)
        replies.each { |reply| reply.not_nil!.should start_with(%({"ok":true)) }
      end
    end
  end

  it "does each of two queued attaches once" do
    with_dir do |dir|
      hosting = RecordingHosting.new
      with_service(dir, hosting) do |_service, client, settings|
        first = make_notebook(dir, "first.burl")
        second = make_notebook(dir, "second.burl")
        replies = queued_replies(File.join(dir, "r.sock"), [
          %({"cmd":"attach","path":#{first.to_json}}),
          %({"cmd":"attach","path":#{second.to_json}}),
        ])
        replies.compact.size.should eq(2)
        hosting.calls.sort.should eq(["serve first", "serve second"])
        client.call("list").as_a.map(&.["name"].as_s).sort.should eq(["first", "second"])
      end
    end
  end

  it "answers a stop and a list queued together, and fires on_stop once" do
    with_dir do |dir|
      with_service(dir) do |service, _client, _settings|
        stops = 0
        service.on_stop = -> { stops += 1; nil }
        replies = queued_replies(File.join(dir, "r.sock"), [%({"cmd":"stop"}), %({"cmd":"list"})])
        replies.compact.size.should eq(2)
        replies[0].not_nil!.should contain(%("stopping":true))
        sleep 100.milliseconds
        stops.should eq(1)
      end
    end
  end
end
