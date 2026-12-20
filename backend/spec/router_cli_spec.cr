require "./spec_helper"
require "../src/burl/router"

# Plan 1629, SLICE ROUTER-2: `burl-backend router attach|detach|pause|
# resume|list`, with the service running and with it down.

private def with_router_home(&)
  dir = File.tempname("burl-router-cli")
  Dir.mkdir_p(dir)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  begin
    yield dir
  ensure
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0].not_nil!) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["BURL_ROUTER_SOCKET"] = saved[1].not_nil!) : ENV.delete("BURL_ROUTER_SOCKET")
    FileUtils.rm_rf(dir)
  end
end

private def make_notebook(dir : String, file : String) : String
  path = File.join(dir, file)
  Burl::Database.create(path).close
  path
end

class CliHosting < Burl::Router::Hosting
  getter served = [] of String

  def serve(notebook : Burl::Router::Notebook) : Nil
    @served << notebook.name
  end

  def unserve(name : String) : Nil
    @served.delete(name)
  end

  def state(name : String) : String?
    @served.includes?(name) ? "serving" : nil
  end
end

# Runs the verb and returns {exit code, stdout, stderr}.
private def run_router(argv : Array(String)) : {Int32, String, String}
  printed = IO::Memory.new
  err = IO::Memory.new
  code = Burl::Router::CLI.run(argv, printed, err)
  {code, printed.to_s, err.to_s}
end

private def router(*argv : String) : {Int32, String, String}
  run_router(argv.to_a)
end

class CompactHosting < Burl::Router::Hosting
  getter asked = [] of {String?, Bool}

  def serve(notebook : Burl::Router::Notebook) : Nil
  end

  def unserve(name : String) : Nil
  end

  def state(name : String) : String?
    "serving"
  end

  def compact(name : String?, force : Bool) : Array(Burl::Router::Compacted)
    @asked << {name, force}
    [Burl::Router::Compacted.new(name || "all", "compacted", 900_i64, 400_i64, 1.5)]
  end
end

describe Burl::Router::CLI do
  describe ".split" do
    it "reads PATH=NAME, and leaves a path with an equals sign in it whole" do
      Burl::Router::CLI.split("recipes.burl=kitchen").should eq({"recipes.burl", "kitchen"})
      Burl::Router::CLI.split("recipes.burl").should eq({"recipes.burl", nil})
      Burl::Router::CLI.split("dir=x/recipes.burl").should eq({"dir=x/recipes.burl", nil})
      Burl::Router::CLI.split("a=b.burl").should eq({"a=b.burl", nil})
    end
  end

  describe "with no service running" do
    it "changes the saved list and says nothing serves it until the service starts" do
      with_router_home do |dir|
        file = make_notebook(dir, "recipes.burl")

        code, printed, _ = router("attach", "#{file}=kitchen")
        code.should eq(0)
        printed.should contain("attached kitchen at /n/kitchen/")
        printed.should contain("the router service is not running, so nothing serves it until it starts")

        code, printed, _ = router("list")
        code.should eq(0)
        printed.should match(/kitchen\s+not serving\s+v\d+\s+\/n\/kitchen\/\s+#{Regex.escape(File.realpath(file))}/)
        printed.should contain("this is the saved list")

        router("pause", "kitchen")[1].should contain("paused kitchen")
        router("list")[1].should match(/kitchen\s+paused/)
        router("resume", "kitchen")[1].should contain("resumed kitchen")
        router("detach", "kitchen")[1].should contain("detached kitchen")
        router("list")[1].should contain("no notebook is attached")
        File.exists?(file).should be_true
      end
    end

    it "marks a notebook whose file is gone" do
      with_router_home do |dir|
        file = make_notebook(dir, "recipes.burl")
        router("attach", file)
        File.delete(file)
        router("list")[1].should match(/recipes\s+missing/)
      end
    end
  end

  describe "with the service running" do
    it "sends each change to the service, which serves it at once" do
      with_router_home do |dir|
        hosting = CliHosting.new
        service = Burl::Router::Service.new(Burl::Router::Settings.new, hosting, log: nil)
        service.start
        begin
          file = make_notebook(dir, "recipes.burl")

          code, printed, _ = router("attach", file)
          code.should eq(0)
          printed.should contain("attached recipes at /n/recipes/ (serving)")
          printed.should_not contain("not running")
          hosting.served.should eq(["recipes"])

          router("list")[1].should match(/recipes\s+serving\s+v\d+\s+\/n\/recipes\//)
          router("list")[1].should_not contain("saved list")
          # A service whose hosting says nothing about the key prints nothing about it (plan 2622, HK5b).
          router("list")[1].should_not contain("key not signed")

          router("pause", "recipes")[1].should contain("paused recipes")
          hosting.served.should be_empty
          router("resume", "recipes")
          hosting.served.should eq(["recipes"])
          router("detach", "recipes")[1].should contain("detached recipes")
          hosting.served.should be_empty
        ensure
          service.close
        end
      end
    end
  end

  describe "receive" do
    it "edits the saved list and says so when no service is running" do
      with_router_home do |dir|
        router("attach", "#{make_notebook(dir, "recipes.burl")}=kitchen")

        code, printed, _ = router("receive", "kitchen", "on")
        code.should eq(0)
        printed.should contain("kitchen receives changes from phones")
        printed.should contain("the router service is not running, so nothing serves it until it starts")
        Burl::Router::Settings.new.notebooks.first.receive.should be_true

        code, printed, _ = router("receive", "kitchen", "off")
        code.should eq(0)
        printed.should contain("kitchen does not receive changes from phones")
        Burl::Router::Settings.new.notebooks.first.receive.should be_false
      end
    end

    it "goes over the socket when a service runs, and prints its answer" do
      with_router_home do |dir|
        hosting = CliHosting.new
        service = Burl::Router::Service.new(Burl::Router::Settings.new, hosting, log: nil)
        service.start
        begin
          router("attach", "#{make_notebook(dir, "recipes.burl")}=kitchen")
          code, printed, _ = router("receive", "kitchen", "on")
          code.should eq(0)
          printed.should contain("kitchen receives changes from phones")
          printed.should_not contain("not running")
          hosting.served.should eq(["kitchen"])
          Burl::Router::Settings.new.notebooks.first.receive.should be_true
        ensure
          service.close
        end
      end
    end

    it "refuses a name that is not attached, in one sentence, with and without a service" do
      with_router_home do |_dir|
        code, _, err = router("receive", "ghost", "on")
        code.should eq(1)
        err.lines.size.should eq(1)
        err.should contain("no notebook named ghost is attached")

        service = Burl::Router::Service.new(Burl::Router::Settings.new, CliHosting.new, log: nil)
        service.start
        begin
          code, printed, err = router("receive", "ghost", "off")
          code.should eq(1)
          printed.should eq("")
          err.lines.size.should eq(1)
          err.should contain("no notebook named ghost is attached")
        ensure
          service.close
        end
      end
    end

    it "wants a name and on or off" do
      with_router_home do |_dir|
        router("receive", "kitchen")[0].should eq(1)
        code, _, err = router("receive", "kitchen", "maybe")
        code.should eq(1)
        err.should contain("usage:")
      end
    end
  end

  describe "compact" do
    it "asks the running router, and prints what each notebook took" do
      with_router_home do |dir|
        hosting = CompactHosting.new
        service = Burl::Router::Service.new(Burl::Router::Settings.new, hosting, log: nil)
        service.start
        begin
          router("attach", make_notebook(dir, "recipes.burl"))
          code, printed, _ = router("compact", "recipes")
          code.should eq(0)
          printed.should eq("recipes: compacted, 900 -> 400 bytes, 1.5 s\n")
          router("compact", "--force")[0].should eq(0)
          hosting.asked.should eq([{"recipes", false}, {nil, true}])
        ensure
          service.close
        end
      end
    end

    it "says plainly, and exits 1, when no router is running" do
      with_router_home do |_dir|
        code, printed, err = router("compact")
        code.should eq(1)
        printed.should be_empty
        err.should contain("the router service is not running; it compacts what needs it when it stops")
      end
    end

    it "takes at most one name" do
      with_router_home do |_dir|
        router("compact", "a", "b")[0].should eq(1)
        router("compact", "--bogus")[0].should eq(1)
      end
    end
  end

  it "refuses, in one line on stderr and nothing on stdout, what it cannot do" do
    with_router_home do |dir|
      code, printed, err = router("attach", File.join(dir, "none.burl"))
      code.should eq(1)
      printed.should be_empty
      err.should contain("burl-backend: ")
      err.should contain("is not a file")

      code, _, err = router("detach", "nope")
      code.should eq(1)
      err.should contain("no notebook named nope is attached")
    end
  end

  it "prints its usage for a verb it does not have, or the wrong number of arguments" do
    with_router_home do
      [["frobnicate"], [] of String, ["attach"], ["attach", "a", "b"], ["list", "extra"], ["detach"]].each do |argv|
        code, printed, err = run_router(argv)
        code.should eq(1)
        printed.should be_empty
        err.should contain("usage: burl-backend router [--bind=ADDRESS] [--port=N]")
        err.should contain("burl-backend router attach PATH[=NAME]")
      end
    end
  end
end
