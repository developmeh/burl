# FIRST, before `spec` (plan 281, STICKYRACE): `require "spec"` runs
# `Spec.cli.main(ARGV)` at top level, and `--junit_output` makes that
# create its file -- a `File.open`, so a `Fiber.syscall`, so a moment the
# 1.21 monitor may hand the main thread's scheduler to a pool thread
# (`StickyMain`'s header). Recorded after it, `StickyMain.record!` found
# itself on that pool thread and refused: 4 of 6 UI baselines under
# `crystal spec --junit_output` at box load 37. Recorded here, the
# guard is in place before anything opens a file, as it is in ui.cr.
# Every spec file requires this file first; `sticky_main_spec.cr`
# checks that it does.
require "../src/burl_ui/sticky_main"
require "spec"
require "file_utils"
require "burl-backend/burl"

# `EditController` mutates real data through `Burl::Notes`, so its specs
# need an actual `.burl` file (same reasoning as backend/spec/spec_helper.cr's
# own `with_test_db`).
def with_test_db(&)
  path = File.tempname("burl-ui-spec", ".burl")
  db = Burl::Database.create(path)
  begin
    yield db
  ensure
    db.close
    File.delete(path) if File.exists?(path)
  end
end

# A real directory, for a spec whose subject reads or writes one.
#
# **It was deleted and is back, for a different caller.** `2c2a186` moved
# `FileBrowser` into `raylib-widgets` and took this with it, because the
# browser was its only user and stubbing a filesystem out from under a
# *file* browser would have left the only interesting part untested.
# `ShaderTrust::Store` and `ShaderLog` want the same thing for the same
# reason -- both are files on disk outside the `.burl` (ADR-0023 §5), and
# a store that never touched a filesystem would be asserting a Hash.
#
# Same shape as `with_test_db` above: make the fixture, hand it to the
# block, remove it in an `ensure` so a failing expectation still cleans
# up after itself.
def with_test_dir(&)
  path = File.tempname("burl-ui-spec-dir")
  Dir.mkdir_p(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path) if Dir.exists?(path)
  end
end

require "./support/child_modes"
require "./support/leak_guard"
