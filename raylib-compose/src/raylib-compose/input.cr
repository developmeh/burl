module RaylibCompose
  # This frame's input, as a panel's `#update` reads it.
  #
  # A value rather than a renderer to query, so a panel's update is a
  # function of it and a spec can hand one in. `RaylibInput.poll` is the
  # adapter that fills one from raylib.
  #
  # Only what a panel drawn through the kit reads today: an input is
  # added when a panel needs it.
  record Input,
    # Escape went down this frame.
    escape_pressed : Bool,
    # The primary button went down this frame.
    left_pressed : Bool,
    # Wheel movement this frame, in notches; positive is away from the
    # user.
    wheel : Float32,
    # The pointer, in window pixels.
    mouse_x : Int32,
    mouse_y : Int32
end
