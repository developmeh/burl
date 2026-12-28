require "../spec_helper"
require "../../src/burl_ui/*"

# Helpers for the specs that drive a real `App` with no window, kept in
# one file and required by every spec that uses them. Every `ui/spec`
# file compiles into one binary, so two files reopening `App` with a def
# of the same name and parameter list leave only the copy loaded last,
# and a one-file run cannot show which (`checks.burl-spec-clash`).
class Burl::UI::App
  def spec_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  # The recipe on screen, accepted as a person accepts it: the accept panel
  # opened, scrolled to its end, its accept pressed. Only this recipe, with
  # the verb notes it reaches, is accepted: the window still asks before a
  # first run of every other one. True when the recipe is accepted.
  def spec_accept_recipe! : Bool
    return false unless recipe_run_bar?
    recipe_accept!
    recipe_accept_scroll!(1_000_000) # to its end, as a person scrolls
    recipe_accept_confirm! if recipe_run_state.try(&.panel.accept?)
    recipe_accepted?
  end

  # The window with no write queue (ADR-0074): what a notebook whose queue
  # file cannot be added, or one another window holds, gets. The specs
  # written before the queue pin that path: a write under a held lock is
  # refused and retried, as it was. Returns the app, for `.tap`.
  def spec_without_queue! : self
    detach_queue!(@db)
    self
  end

  # Through `#run_script`, one step at a time, not `#run_script_step`: the
  # former is the script path the render harness takes, and its per-step
  # compare is what marks the saver for a verb's edit. Calling the step
  # alone skips it, and a paste then looked lost to the gate (measured --
  # an artefact of the harness, not of burl).
  def spec_step(step : String) : Nil
    run_script(step)
  end

  def spec_run_script_step(step : String) : Nil
    run_script_step(step)
  end

  def spec_actions : RaylibCompose::ActionTable
    @actions
  end

  def spec_detect_external_change! : Nil
    detect_external_change!
  end

  def spec_save_or_compact! : Nil
    save_or_compact!
  end

  # A key row's action, the way a frame runs it after `Keymap#dispatch`.
  def spec_fire_key!(row : Burl::Keys::Binding) : Nil
    fire!(row)
  end

  def spec_context_menu_action!(action : String) : Nil
    dispatch_context_menu_action(action)
  end

  # Selects a note whose row may be under a collapsed parent, such as the
  # Deleted section, by opening the parents first. `#spec_select!` alone
  # leaves the selection where it was for a row that is not drawn.
  def spec_reveal_select!(id : Int64) : Nil
    @tree.reveal(id)
    @tree.select_item(id)
  end

  # The actions of the context menu as it would open on the selection.
  def spec_context_menu_actions : Array(String)
    context_menu_entries.map(&.action)
  end

  # The footer's status line, or nil.
  def spec_status : String?
    link_status_text
  end

  # The saved views the band draws from.
  def spec_view_note_ids : Array(Int64)
    @view_notes.map(&.id)
  end

  # The notes the tree holds, drawn or under a collapsed parent.
  def spec_tree_ids : Array(Int64)
    @tree.items.map(&.id)
  end

  # The notes drawn as rows, in order: what a person can see in the tree.
  def spec_row_ids : Array(Int64)
    @tree.visible_rows.map(&.item.id)
  end

  # The number a section row draws after its title, or nil for a note
  # that is not a section.
  def spec_section_count(id : Int64) : Int32?
    section_count_for(@tree.items.find { |n| n.id == id }.not_nil!)
  end

  def spec_undo! : Nil
    @ctl.undo
  end

  # A view's `x`, as `#handle_views_band_click` runs it once its hit test
  # has found the zone, which needs a window.
  def spec_views_x!(id : Int64) : Nil
    with_action_input("views:x") { delete_view!(id) }
  end
end
