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

# `FileBrowser` reads a real directory (it is a *file* browser -- stubbing
# the filesystem out would leave the only interesting part untested), so
# its specs need a real one. Same shape as `with_test_db` above: make the
# fixture, hand it to the block, delete it in an `ensure` so a failing
# expectation still cleans up after itself.
def with_test_dir(&)
  path = File.tempname("burl-ui-spec-dir")
  Dir.mkdir_p(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path) if Dir.exists?(path)
  end
end
