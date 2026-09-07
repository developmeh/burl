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
end
