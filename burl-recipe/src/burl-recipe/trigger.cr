module BurlRecipe
  # The `Trigger:` line of a recipe: the note whose notes set it off (plan
  # 430, slice TRIGGER).
  module Trigger
    # The note the recipe watches, or nil.
    def self.ref_of(note : NoteModule) : BurlMd::WikiLinks::Ref?
      nil
    end
  end
end
