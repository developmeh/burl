# The UI-composition kit (#571): the protocols a consumer composes its
# screen from, with raylib kept behind one adapter.
#
# This file requires the protocol and nothing that names a renderer. The
# raylib adapter is `raylib-compose/raylib_adapter`, required on its own by
# the consumer that draws.
require "./raylib-compose/geometry"
require "./raylib-compose/role"
require "./raylib-compose/thin_lines"
require "./raylib-compose/canvas"
require "./raylib-compose/input"
require "./raylib-compose/placement"
require "./raylib-compose/panel"
require "./raylib-compose/surface"
require "./raylib-compose/action_table"
require "./raylib-compose/generational_cache"
