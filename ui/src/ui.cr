require "raylib-cr"
require "raylib-cr/raygui"

Raylib.init_window(800, 450, "burl")
Raylib.set_target_fps(60)

until Raylib.close_window?
  Raylib.begin_drawing
  Raylib.clear_background(Raylib::RAYWHITE)
  Raylib.draw_text("burl: not yet implemented", 190, 200, 20, Raylib::BLACK)
  Raylib.end_drawing
end

Raylib.close_window
