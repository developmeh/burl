require "raylib-compose/face"

module Burl
  module UI
    module Fonts
      # Which atlas a run of text is drawn from. The enum and its
      # reasoning moved to `RaylibCompose::Face` with the rest of the face
      # set (plan note 251, slice 3); this alias keeps every `Fonts::Face`
      # in burl reading as it did. Still raylib-free, so the spec build
      # reaches it (#272).
      alias Face = RaylibCompose::Face
    end
  end
end
