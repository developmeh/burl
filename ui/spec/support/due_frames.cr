require "./app_helpers"

# A due check reads what is due off the window and lands one run a frame
# (`app_recipe_due.cr`), so a spec that asks for one drives it to its end.
class Burl::UI::App
  # From the frame that asks to the one that says what ran. It stops at a
  # list the window works off the frame, as the check does.
  def due_frames! : Nil
    run_due_recipes!
    100.times do
      @jobs.drain
      break unless due_landing?
      run_due_recipes!
    end
  end
end
