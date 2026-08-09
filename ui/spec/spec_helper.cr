require "spec"
require "../src/burl_ui/tree_view"

def fixture_note(id : Int64, parent_id : Int64?, sort_key : Float64, title : String) : Burl::Note
  Burl::Note.new(
    id: id,
    parent_id: parent_id,
    sort_key: sort_key,
    title: title,
    body: "",
    icon: nil,
    created_at: "2026-08-08T00:00:00.000Z",
    updated_at: "2026-08-08T00:00:00.000Z",
  )
end

# `EditController` mutates real data through `Burl::Notes`, so its specs
# need an actual `.burl` file (same reasoning as backend/spec/spec_helper.cr's
# own `with_test_db`) rather than the bare `Note` structs `fixture_note`
# builds for `TreeView`'s specs, which never touch a database.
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
