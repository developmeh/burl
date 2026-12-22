require "./app"
require "./app_recipe_run"

module Burl
  module UI
    class App
      # **A run by hand and the write lock** (plan 2623 slice 5b, R1, R2 and
      # R9). A run's steps are never entries of the window's queue: one kept
      # there would land later with the run not knowing it wrote. Each step's
      # verb writes as one, so a step the lock refuses, or one that changes
      # waiting hold back, is refused, and the footer says why
      # (`recipe_schedule_verbs_spec.cr` has every verb).
      #
      # `block` runs steps of `run`. When one raises, the run is paused
      # before it, the first step as any later one: the panel never says
      # "done" over steps that did not run, continue goes on from there, and
      # what was written can be undone.
      private def recipe_steps!(state : RecipeRunState, run : Burl::Recipe::Run, &) : Nil
        begin
          yield
        rescue ex
          run.interrupted!
          recipe_after_steps!(state)
          # A wait behind earlier changes is the same lock's refusal.
          raise ex.is_a?(Burl::QueueAhead) ? Burl::WriteRefused.new(ex) : ex
        end
        recipe_after_steps!(state)
      end
    end
  end
end
