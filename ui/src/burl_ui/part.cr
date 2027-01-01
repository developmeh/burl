module Burl
  module UI
    # Which part of App a file belongs to, written above each `class App`:
    # `@[Part("identity")]`, or "window" for code that is in no part yet. A
    # part owns the state its files declare.
    annotation Part
    end
  end
end
