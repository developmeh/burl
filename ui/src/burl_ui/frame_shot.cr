require "raylib-cr"
require "raylib-cr/rlgl"
require "./app"

module Burl
  module UI
    # The screenshot a harness run takes (`BURL_UI_SCREENSHOT`), read the
    # way GL defines it, and refused when the window could not make its
    # fonts.
    #
    # **The frame is read before the swap.** What the window holds after
    # `Raylib.end_drawing` is the back buffer, which GL leaves undefined
    # once it has been swapped, so a read there can return a blank frame
    # (burl-router's window did, router-render-black-3). `#before_swap`
    # is handed to `Composite#frame`, which runs it inside the open draw,
    # after raylib's batch is flushed. A pass that drew nothing, a
    # minimized window, has no frame to read and `#write!` reads the
    # screen as it always did.
    #
    # **A window with no font texture is not photographed.** About one
    # start in a hundred, GL could not create a texture in burl-router's
    # window ("WARNING: TEXTURE: Failed to load texture"), and every frame
    # after was black however often it was drawn. A screenshot run that
    # finds one stops with `TEXTURE_LOST_EXIT`, and `harness.sh` starts it
    # again from the scenario's own state. A person's window is never
    # stopped: it keeps its fallback.
    #
    # `BURL_UI_TEST_TEXTURE` names a file; while it exists, a start deletes
    # it and acts as though a texture were lost. It tests the retry, not
    # GL.
    class FrameShot
      TEXTURE_LOST_EXIT = 75

      getter path : String?

      def initialize(@path : String?, @frames : Int32, app : App)
        @taken = [] of Raylib::Image
        stop_for_lost_texture!(app) if @path
      end

      # True from the frame the screenshot is due, as `app.frame` counts
      # it: the frame number is already this frame's once the loop has
      # run `app.update`.
      def due?(frame : Int32) : Bool
        !@path.nil? && frame >= @frames
      end

      def before_swap(frame : Int32) : Proc(Nil)?
        return nil unless due?(frame)
        -> {
          RLGL.draw_render_batch_active
          @taken << Raylib.load_image_from_screen
          nil
        }
      end

      # Writes the frame by its basename: the run has already changed into
      # the directory the screenshot belongs in.
      def write! : Nil
        name = File.basename(@path.not_nil!)
        if image = @taken.first?
          Raylib.export_image?(image, name)
          Raylib.unload_image(image)
        else
          Raylib.take_screenshot(name)
        end
      end

      private def stop_for_lost_texture!(app : App) : Nil
        lost_file = ENV["BURL_UI_TEST_TEXTURE"]?.presence
        lost = !lost_file.nil? && File.exists?(lost_file)
        File.delete(lost_file.not_nil!) if lost
        fonts = [Raylib.get_font_default, app.font, app.bold_font, app.oblique_font, app.bold_oblique_font]
        return unless lost || fonts.any? { |font| font.texture.id == 0 }
        STDERR.puts "burl: GL could not create a font texture; this screenshot run is stopped so it can start again (exit #{TEXTURE_LOST_EXIT})"
        exit TEXTURE_LOST_EXIT
      end
    end
  end
end
