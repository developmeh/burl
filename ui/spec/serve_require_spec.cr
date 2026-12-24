require "./spec_helper"

# The UI half of ADR-0034 §6, which #394 narrowed rather than reversed.
#
# §6 used to be established by construction: the serve tree was absent
# from the library `ui/` links, so `burl-ui` could not open a socket
# because the code was not compiled into it. #394 gave it a door on
# purpose, and the guarantee that replaces "there is no door" is
# **"there are exactly two, and a spec fails the day a third opens
# without anybody deciding to."**
#
# The CLI half lives in `backend/spec/serve_spec.cr`. This half lives
# here for a reason that is about derivations rather than tidiness:
# `checks.burl-backend-spec`'s source is narrowed to `backend/`, so a
# `File.read` from there reaching into `ui/` passes outside nix and dies
# with `File::NotFoundError` inside the sandbox. It did exactly that.
# Each half is asserted where its files are actually present.
#
# Read off the source rather than the type system, on
# `serve_spec.cr`'s own argument: a spec suite requires everything and so
# can never observe what a different binary left out.
describe "the serve tree's door into burl-ui" do
  ui_src = File.join(__DIR__, "..", "src")

  it "is opened by app_serve.cr" do
    # `app_serve.cr`, not `ui.cr` -- on `cli.cr`'s own precedent of
    # keeping the require beside the file that uses it rather than
    # hoisting it to the entrypoint. A require in the entrypoint would
    # widen every binary this shard builds; this widens one file.
    source = File.read(File.join(ui_src, "burl_ui", "app_serve.cr"))
    source.should match(/^\s*require "burl-backend\/burl\/serve"/m)
  end

  it "is opened by nothing else under ui/src" do
    # The half that makes this a gate rather than a note. A second file
    # reaching the serve tree would compile, pass every other spec, and
    # quietly make §6's amendment false -- which is the shape #351
    # recorded: two copies of one claim agreeing, and the check that
    # compared them staying green.
    openers = [] of String
    Dir.glob(File.join(ui_src, "**", "*.cr")).sort.each do |path|
      next unless File.read(path).match(/^\s*require "burl-backend\/burl\/(serve|totp)"/m)
      openers << File.basename(path)
    end
    openers.should eq(["app_serve.cr"])
  end

  # The same door carries the Serve panel's mDNS browser, a socket on UDP
  # 5353 that is open while the panel is, whether or not this machine
  # serves (plan 411, D1-2). `serve.cr` requires the discovery tree, and
  # `backend/spec/discovery_spec.cr` asserts that half. What is asserted
  # here: burl-ui reaches discovery directly for `listing`, the types the
  # panel draws, which hold no socket, and in one named place for the look a
  # window makes for a link's notebook (ADR-0034 section 6, 2026-12-24).
  it "reaches discovery directly only for the listing types and the link's look" do
    direct = [] of String
    Dir.glob(File.join(ui_src, "**", "*.cr")).sort.each do |path|
      File.read(path).scan(/^\s*require "burl-backend\/burl\/(discovery[^"]*)"/m) do |m|
        direct << "#{File.basename(path)}: #{m[1]}"
      end
    end
    direct.reject(&.ends_with?(": discovery/listing"))
      .should eq(["app_link_search.cr: discovery/notebook_look"])
  end

  # What keeps that place narrow. The look is built there alone, and begun
  # only by the arrival of a link that no window and no recent notebook
  # holds, which is a window with no notebook.
  it "builds the link's look in one file, begun by an unheld link alone" do
    built = [] of String
    begun = [] of String
    started = [] of String
    Dir.glob(File.join(ui_src, "**", "*.cr")).sort.each do |path|
      name = File.basename(path)
      source = File.read(path)
      source.scan(/NotebookLook\.new\b/) { built << name }
      source.scan(/(?<!def )begin_link_search!\(/) { begun << name }
      started << name if source.includes?("start_link_look!")
    end
    built.should eq(["app_link_search.cr"])
    begun.should eq(["app_file_menu.cr"])
    # The call that opens the socket, named nowhere else.
    started.should eq(["app_link_search.cr"])
    File.read(File.join(ui_src, "burl_ui", "app_file_menu.cr"))
      .should match(/def arrive_unheld_note_link!\(url : String\) : Nil\n(?:(?!      end\n).*\n)*?\s*begin_link_search!\(url\)/)
  end

  # And one place opens the browser: the panel's own listing, built when
  # the panel opens and closed when it shuts (`app_discovery.cr`).
  it "opens the live listing from app_discovery.cr alone" do
    callers = [] of String
    Dir.glob(File.join(ui_src, "**", "*.cr")).sort.each do |path|
      callers << File.basename(path) if File.read(path).includes?("RecentHosts.listing(")
    end
    callers.should eq(["app_discovery.cr"])
  end

  # The require lines above are not the only way in: `ui.cr` reaches
  # `burl/serve`, which requires the discovery tree, so any file under
  # ui/src can build a lister or a browser with no require of its own.
  # Each of those holds or starts a socket, so none is built here outside
  # the panel's own file. `(?<!\w)` keeps `FileBrowser.new` out.
  it "builds no Lister or Browser outside app_discovery.cr" do
    builders = [] of String
    Dir.glob(File.join(ui_src, "**", "*.cr")).sort.each do |path|
      next if File.basename(path) == "app_discovery.cr"
      File.read(path).scan(/(?<!\w)(Lister|Browser)\.new\b/) do |m|
        builders << "#{File.basename(path)}: #{m[1]}.new"
      end
    end
    builders.should be_empty
  end
end
