require "raylib-compose/thin_lines"

module Burl
  module UI
    # The thin-line arithmetic moved into the composition kit with #571
    # slice 1, because the kit's renderer adapter draws a panel's outline
    # and cannot reach back into burl for it. An alias rather than a
    # forwarding module, so there is still exactly one copy and every
    # `ThinLines.` call site in burl reads as it did. See
    # `raylib-compose/src/raylib-compose/thin_lines.cr` for the arithmetic and
    # its history.
    alias ThinLines = RaylibCompose::ThinLines
  end
end
