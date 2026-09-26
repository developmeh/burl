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
  # Only the roles a panel drawn through the kit uses today. A role is
  # added when a panel needs it, which is when there is something to say
  # about what it means.
  enum Role
    # A panel's own fill, which also covers whatever it is drawn over.
    Background
    # A panel's text.
    Text
    # A panel's 1px outline.
    Border
  end
end
