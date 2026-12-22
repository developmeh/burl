# Every line of todo.txt note `id` as one a person typed in this window, for
# the specs about what a due line does once it runs.
# `todo_waits_app_spec.cr` has which lines run.
def spec_typed_lines!(notes : Burl::Notes, db : Burl::Database, id : Int64) : Nil
  lines = Burl::Recipe::Acceptance.new(db.db, notes).lines
  notes.blocks.of(id).each { |block| lines.record!(block.stable_id, block.text) }
end
