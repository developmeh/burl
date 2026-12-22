# Every line of todo.txt note `id` as one a person wrote on this computer,
# for the specs about what a line does once it runs. Which lines run is
# `recipe_todo_waits_spec.cr`'s.
def spec_typed!(notes : Burl::Notes, acceptance : Burl::Recipe::Acceptance, id : Int64) : Nil
  notes.blocks.of(id).each { |block| acceptance.lines.record!(block.stable_id, block.text) }
end
