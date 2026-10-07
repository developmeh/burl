module RaylibCompose
  # What a panel paints with. A panel names a role and never a colour;
  # the canvas resolves the role against whatever scheme is live, so a
  # theme change reaches every panel without one of them knowing it
  # happened.
  #
  # An enum rather than strings so a canvas's resolver is an exhaustive
  # `case` (ADR-0047): a role added here fails to compile in every
  # adapter that has not said what it looks like.
  #
  # Only the roles a surface drawn through the kit uses today. A role is
  # added when a surface needs it, which is when there is something to
  # say about what it means. Two roles may resolve to one colour in a
  # given scheme (burl's `Border` and `Label` both do); they stay two
  # because they mean two things, and a theme may split them.
  enum Role
    # A panel's own fill, which also covers whatever it is drawn over.
    Background
    # Body text: what a panel shows, as opposed to its chrome.
    Text
    # A panel's 1px outline.
    Border
    # A 1px rule dividing one surface from another.
    Rule
    # Chrome's own text: a status line, a caption, a value.
    Label
    # A control that is present but not active.
    Hint
    # A control that is active, drawn over `Highlight`.
    Ink
    # The fill behind the active one of a set.
    Highlight
    # Chrome text that says something failed: a refused write in the
    # footer's status zone (burl's plan 185, frame R7).
    Error
  end
end
