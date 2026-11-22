require "./spec_helper"

# What the router window may not reach (plan 1629, ROUTER-4a; ADR-0058,
# ADR-0034 §6 amended 2026-11-21). The window links `burl-backend/burl`,
# the base graph burl-ui links too, so "does not link the serve tree"
# cannot be read off one require: it is read off every file the window is
# built from, against this list of what is forbidden.
#
#   * the serve tree: `burl-backend/burl/serve` and anything under it, and
#     `totp` (the door `serve_require_spec.cr` already guards);
#   * the router's own server side: `router` (which requires all of it),
#     `router/service`, `router/hosts`, `router/run` and `router/cli`. The
#     window speaks to the service over the socket; it is not one;
#   * the application: `app*.cr` of `ui/src/burl_ui`, which is burl-ui's
#     and links the serve tree through `app_serve.cr`.
#
# Allowed, by contrast: `router/control`, `router/settings` and
# `router/socket_path`, the client side.
FORBIDDEN_REQUIRE = /^\s*require\s+"(burl-backend\/burl\/(serve(\/[^"]*)?|totp|router|router\/(service|hosts|run|cli))|\.\/(burl_ui\/)?app[a-z_]*|\.\.\/(src\/)?burl_ui\/app[a-z_]*)"/

# The requires in `source` that the router window may not make.
private def forbidden_requires(source : String) : Array(String)
  source.lines.compact_map { |line| line.strip if line.matches?(FORBIDDEN_REQUIRE) }
end

describe "what the router window is built from" do
  ui_src = File.join(__DIR__, "..", "src")
  # The window's own files, and the shared files they pull in beyond the
  # widget shards (a forbidden require in one of those reaches the window).
  own = ([File.join(ui_src, "router.cr")] + Dir.glob(File.join(ui_src, "burl_ui", "router_*.cr")).sort)
  shared = %w[theme palette chrome fonts settings].map { |name| File.join(ui_src, "burl_ui", "#{name}.cr") }

  it "has the window's files to read" do
    # Absence control: an empty list would make every example below pass.
    own.map { |path| File.basename(path) }.should contain("router.cr")
    own.map { |path| File.basename(path) }.should contain("router_state.cr")
    own.map { |path| File.basename(path) }.should contain("router_draw.cr")
  end

  it "requires nothing of the serve tree, the router's server side or the application" do
    (own + shared).each do |path|
      forbidden_requires(File.read(path)).should eq([] of String), "#{File.basename(path)} reaches what the router window may not"
    end
  end

  # The control: the same reading, applied to the real file with one
  # forbidden require added, must find it. Without it a matcher that
  # matched nothing would pass the example above.
  it "finds a forbidden require added to a real file" do
    real = File.read(File.join(ui_src, "router.cr"))
    forbidden_requires(real).should be_empty
    [
      %(require "burl-backend/burl/serve"),
      %(require "burl-backend/burl/serve/host"),
      %(require "burl-backend/burl/totp"),
      %(require "burl-backend/burl/router"),
      %(require "burl-backend/burl/router/service"),
      %(require "burl-backend/burl/router/hosts"),
      %(require "burl-backend/burl/router/run"),
      %(require "./burl_ui/app"),
      %(require "./burl_ui/app_serve"),
    ].each do |added|
      forbidden_requires("#{real}\n#{added}\n").should eq([added])
    end
  end

  it "does not mistake the client side for the server side" do
    %w[control settings socket_path].each do |part|
      forbidden_requires(%(require "burl-backend/burl/router/#{part}")).should be_empty
    end
  end
end
