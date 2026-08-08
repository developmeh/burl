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
