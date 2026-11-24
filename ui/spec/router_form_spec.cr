require "./spec_helper"
require "../src/burl_ui/router_form"

private def attach_form(path : String, name : String? = nil) : Burl::UI::RouterWindow::AttachForm
  Burl::UI::RouterWindow::AttachForm.new(path, name)
end

# The attach form of the router window (plan 1629, ROUTER-4b slice 1; frame router-2): what it
# does with a path and a name, and what it does with the service's answer. The keys and the
# mouse that drive it are raylib's and are not here; the drawing is the router-2 scenarios.
describe Burl::UI::RouterWindow::AttachForm do
  it "offers the name the file name makes, as the service would" do
    attach_form("/home/p/notes/My Recipes.burl").name.text.should eq("my-recipes")
    attach_form("/home/p/garden.burl").address.should eq("/n/garden/")
  end

  it "follows the path while the name is not edited, and stops when it is" do
    f = attach_form("/a/garden.burl")
    f.path.set("/a/work.burl")
    f.edited!
    f.name.text.should eq("work")
    f.toggle_focus!
    f.name.set("jobs")
    f.edited!
    f.focus = Burl::UI::RouterWindow::AttachForm::FOCUS_PATH
    f.path.set("/a/other.burl")
    f.edited!
    f.name.text.should eq("jobs")
  end

  it "keeps a name it was given, and has no name for a file that makes none" do
    attach_form("/a/garden.burl", "plot").name.text.should eq("plot")
    attach_form("/a/---.burl").name.text.should eq("")
    attach_form("/a/---.burl").address.should eq("")
  end

  it "sends nothing and says what is missing when it is not ready" do
    sent = [] of Hash(String, String)
    empty = attach_form("")
    empty.submit! { |args| sent << args }.should be_false
    empty.error.not_nil!.should contain("notebook file")
    nameless = attach_form("/a/---.burl")
    nameless.submit! { |args| sent << args }.should be_false
    nameless.error.not_nil!.should contain("name")
    sent.should be_empty
  end

  it "sends the path and the name it shows" do
    sent = [] of Hash(String, String)
    f = attach_form("/a/garden.burl")
    f.submit! { |args| sent << args }.should be_true
    sent.should eq([{"path" => "/a/garden.burl", "name" => "garden"}])
    f.error.should be_nil
  end

  it "keeps the service's sentence when it refuses, and clears it on the next edit" do
    f = attach_form("/a/garden.burl")
    f.submit! { |_| raise Burl::Router::Refused.new("a notebook named garden is already attached") }.should be_false
    f.error.should eq("a notebook named garden is already attached")
    f.edited!
    f.error.should be_nil
  end

  it "says so, in the form, when no service answers or it is too slow" do
    down = attach_form("/a/garden.burl")
    down.submit! { |_| raise Burl::Router::Control::Down.new("no router service is answering at /x") }.should be_false
    down.error.should eq("no router service is answering at /x")
    slow = attach_form("/a/garden.burl")
    slow.submit! { |_| raise Burl::Router::Control::Slow.new("did not answer in 5 s") }.should be_false
    slow.error.should eq("did not answer in 5 s")
  end

  it "does not catch what is not the service's answer" do
    f = attach_form("/a/garden.burl")
    expect_raises(Exception, "a bug") { f.submit! { |_| raise "a bug" } }
  end

  describe "Choose..." do
    it "opens the browser in the directory of the typed path, or where it is told when that is no directory" do
      with_notebooks do |dir|
        f = attach_form(File.join(dir, "garden.burl"))
        f.browser.should be_nil
        f.choose!("/")
        f.browser.not_nil!.directory.should eq(File.expand_path(dir))
        g = attach_form("/no/such/place/x.burl")
        g.choose!(dir)
        g.browser.not_nil!.directory.should eq(File.expand_path(dir))
        attach_form("").tap(&.choose!(dir)).browser.not_nil!.directory.should eq(File.expand_path(dir))
      end
    end

    it "lists notebooks and folders, and a pick fills the path and the name beside it, and closes the browser" do
      with_notebooks do |dir|
        f = attach_form("")
        f.choose!(dir)
        names = f.browser.not_nil!.entries.map(&.name)
        names.should eq(["..", "shelf", "garden.burl", "recipes.burl"])
        f.browser.not_nil!.select_index(names.index!("recipes.burl"))
        f.pick!.should be_true
        f.path.text.should eq(File.join(File.expand_path(dir), "recipes.burl"))
        f.name.text.should eq("recipes")
        f.address.should eq("/n/recipes/")
        f.browser.should be_nil
        f.focus.should eq(Burl::UI::RouterWindow::AttachForm::FOCUS_PATH)
      end
    end

    it "goes into a folder on a pick, and stays open with the path untouched" do
      with_notebooks do |dir|
        f = attach_form("/a/garden.burl")
        f.choose!(dir)
        f.browser.not_nil!.select_index(1)
        f.pick!.should be_false
        f.browser.not_nil!.directory.should eq(File.join(File.expand_path(dir), "shelf"))
        f.path.text.should eq("/a/garden.burl")
      end
    end

    it "keeps a name the person typed, and closing the browser changes nothing" do
      with_notebooks do |dir|
        f = attach_form("/a/garden.burl", "plot")
        f.choose!(dir)
        f.close_browser!
        f.browser.should be_nil
        f.path.text.should eq("/a/garden.burl")
        f.name.text.should eq("plot")
        f.choose!(dir)
        f.browser.not_nil!.select_index(f.browser.not_nil!.entries.map(&.name).index!("recipes.burl"))
        f.pick!
        f.name.text.should eq("plot")
      end
    end

    it "says what it shows in place of the directory when told to (a scenario's fixture)" do
      with_notebooks do |dir|
        f = attach_form("")
        f.choose!(dir)
        f.browser_label.should be_nil
        f.browser_label = "~/notes"
        f.browser_label.should eq("~/notes")
      end
    end
  end
end

# A directory holding two notebooks, a folder and a file that is not a notebook.
private def with_notebooks(&)
  dir = File.tempname("burl-router-choose")
  Dir.mkdir_p(File.join(dir, "shelf"))
  %w[garden.burl recipes.burl notes.txt].each { |file| File.write(File.join(dir, file), "") }
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end
