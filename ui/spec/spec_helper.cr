require "spec"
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
