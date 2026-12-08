require "./spec_helper"
require "../src/burl/router"

# Plan 1629, SLICE ROUTER-2: the router's list of attached notebooks.
# Attaching reads the file's header and nothing else of it, and nothing
# here ever changes an attached notebook.

private def with_dir(&)
  dir = File.tempname("burl-router-spec")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# A closed notebook, in the current format.
private def make_notebook(dir : String, file : String = "recipes.burl") : String
  path = File.join(dir, file)
  Burl::Database.create(path).close
  path
end

private def refused_with(pattern : Regex, &)
  expect_raises(Burl::Router::Refused, pattern) { yield }
end

describe Burl::Router::Settings do
  it "is empty when there is no file, and does not make one by being read" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.notebooks.should be_empty
      File.exists?(settings.path).should be_false
    end
  end

  it "attaches a notebook under its file name made into an address" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      notebook = settings.attach(make_notebook(dir, "My Recipes.burl"))
      notebook.name.should eq("my-recipes")
      notebook.address_path.should eq("/n/my-recipes/")
      notebook.path.should eq(File.realpath(File.join(dir, "My Recipes.burl")))
      notebook.paused.should be_false
    end
  end

  it "keeps the attached notebooks, in order, for the next reader, in a file only its owner reads" do
    with_dir do |dir|
      config = File.join(dir, "config")
      settings = Burl::Router::Settings.new(config)
      settings.attach(make_notebook(dir, "recipes.burl"))
      settings.attach(make_notebook(dir, "work.burl"), "office")

      again = Burl::Router::Settings.new(config)
      again.notebooks.map(&.name).should eq(["recipes", "office"])
      again.find("office").try(&.path).should eq(File.realpath(File.join(dir, "work.burl")))
      File.info(settings.path).permissions.should eq(File::Permissions.new(0o600))
    end
  end

  it "refuses a name that cannot be part of an address, and writes nothing" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      file = make_notebook(dir)
      ["Bad Name", "-leading", "a" * 64, "", "a/b"].each do |name|
        refused_with(/cannot be part of an address/) { settings.attach(file, name) }
      end
      File.exists?(settings.path).should be_false
      # The control: a name at the limit is taken.
      settings.attach(file, "a" * 63).name.size.should eq(63)
    end
  end

  it "refuses a path that is not a file, or not a notebook this build reads" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      refused_with(/is not a file/) { settings.attach(File.join(dir, "missing.burl")) }

      text = File.join(dir, "notes.burl")
      File.write(text, "not a database")
      refused_with(/not a notebook this burl can read/) { settings.attach(text) }
      File.read(text).should eq("not a database")

      newer = make_notebook(dir, "newer.burl")
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(newer))}")
      begin
        raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"
        raw.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      ensure
        raw.close
      end
      before = File.read(newer)
      refused_with(/newer than this burl-backend/) { settings.attach(newer) }
      File.read(newer).should eq(before)

      settings.notebooks.should be_empty
    end
  end

  it "refuses a name already taken, and the same file under another name or by a link" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      first = make_notebook(dir, "recipes.burl")
      settings.attach(first)

      other = make_notebook(dir, "other.burl")
      refused_with(/a notebook named recipes is already attached/) { settings.attach(other, "recipes") }
      refused_with(/is already attached as recipes/) { settings.attach(first, "again") }

      link = File.join(dir, "link.burl")
      File.symlink(first, link)
      refused_with(/is already attached as recipes/) { settings.attach(link, "linked") }

      settings.notebooks.map(&.name).should eq(["recipes"])
    end
  end

  it "refuses a file name with no letters or digits to make an address from, and names the way out" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      file = make_notebook(dir, "---.burl")
      refused_with(/give it a name: attach .*---\.burl=NAME/) { settings.attach(file) }
      settings.attach(file, "dashes").name.should eq("dashes")
    end
  end

  it "detaches a notebook without touching its file, and pauses and resumes it" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      recipes = make_notebook(dir, "recipes.burl")
      settings.attach(recipes)
      settings.attach(make_notebook(dir, "work.burl"))
      before = File.read(recipes)

      settings.pause!("recipes").paused.should be_true
      settings.find("recipes").try(&.paused).should be_true
      settings.find("work").try(&.paused).should be_false
      settings.pause!("recipes", false).paused.should be_false

      settings.detach("recipes").name.should eq("recipes")
      settings.notebooks.map(&.name).should eq(["work"])
      File.read(recipes).should eq(before)

      refused_with(/no notebook named recipes is attached/) { settings.detach("recipes") }
      refused_with(/no notebook named nope is attached/) { settings.pause!("nope") }
    end
  end

  it "refuses to read or change a list it cannot read, and leaves it as it was" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      file = make_notebook(dir)
      Dir.mkdir_p(File.dirname(settings.path))
      File.write(settings.path, "{not json")

      expect_raises(Burl::Router::Settings::Unreadable, /could not be read/) { settings.notebooks }
      expect_raises(Burl::Router::Settings::Unreadable, /could not be read/) { settings.attach(file) }
      File.read(settings.path).should eq("{not json")

      File.write(settings.path, %({"version":2,"notebooks":[]}))
      expect_raises(Burl::Router::Settings::Unreadable, /written by a newer burl/) { settings.notebooks }

      # The control: once the file reads, the same attach works.
      File.delete(settings.path)
      settings.attach(file).name.should eq("recipes")
    end
  end

  # Plan 1702: whether a notebook takes changes back from phones is saved
  # per notebook, off until someone ticks it.
  it "keeps a notebook's receive choice, off by default, through every other change" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(make_notebook(dir, "recipes.burl"))
      settings.attach(make_notebook(dir, "garden.burl"))
      settings.find("recipes").not_nil!.receive.should be_false

      settings.receive!("recipes", true).receive.should be_true
      settings.find("recipes").not_nil!.receive.should be_true
      settings.find("garden").not_nil!.receive.should be_false

      # Pausing and resuming rewrite the notebook; neither may drop the choice.
      settings.pause!("recipes", true).receive.should be_true
      settings.pause!("recipes", false).receive.should be_true
      settings.receive!("recipes", false).receive.should be_false
    end
  end

  it "reads a router.json written before receive existed as receive off" do
    with_dir do |dir|
      config = File.join(dir, "config")
      Dir.mkdir_p(config)
      path = make_notebook(dir, "recipes.burl")
      File.write(File.join(config, "router.json"),
        %({"version":1,"notebooks":[{"name":"recipes","path":#{path.to_json},"paused":false}],"lan":false}))
      Burl::Router::Settings.new(config).find("recipes").not_nil!.receive.should be_false
    end
  end

  it "refuses to change the receive choice of a notebook that is not attached" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      refused_with(/no notebook named ghost is attached/) { settings.receive!("ghost", true) }
    end
  end
end
