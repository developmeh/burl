require "./app"
require "./shader_cache"
require "./shader_inventory"

module Burl
  module UI
    # The App's half of the compile cache (ADR-0023 §2, ticket #121):
    # the one place a `notes.icon` name turns into a compiled GL program,
    # and the one place ADR-0023 §5's trust gate is applied to it.
    #
    # `shader_cache.cr` holds the compiling and the classifying;
    # `shader_inventory.cr` holds the single read of the `shaders` table;
    # `app_shader_offer.cr` holds the trust decision and the strip that
    # asks for it. What is here is the wiring, and it is short on purpose
    # — every interesting question is answered in one of those three.
    #
    # ## What #122 calls
    #
    # `#icon_shader(name)` for the program and `#icon_shader_failure(name)`
    # for why there is not one. Nothing else, and in particular **not**
    # `ShaderCache` directly: the trust gate is here, and a renderer
    # reaching past it would be a renderer that had quietly reintroduced
    # the vulnerability §5 exists for. It would look like it worked,
    # because it would.
    class App
      # Every shader *this* file carries, name => GLSL, refreshed by
      # `#refresh_shader_trust!` on every database swap.
      #
      # Held rather than queried per row per frame, which is the whole
      # reason it is an ivar: `#icon_shader` is on the draw path and a
      # `SELECT` per visible row per frame is the shape of mistake #65's
      # blob walk already was once.
      #
      # It is populated for an **untrusted** file too, and that is
      # correct: reading GLSL as text is not running it, the trust digest
      # is taken over exactly these bytes, and the count the offer strip
      # quotes comes from here. Nothing in this map reaches a driver
      # without passing `#shader_icons_enabled?` first.
      getter shader_sources : Hash(String, String) = {} of String => String

      # The compiled program for a `notes.icon` name, or nil.
      #
      # Nil is the ordinary answer and has four causes that the caller
      # deliberately cannot tell apart, because the response to all four
      # is the same text marker: the file is not trusted, it carries no
      # shader by that name (`Burl::Shaders#find`'s nil, and the reason
      # `notes.icon` has no foreign key), the source would not build, or
      # there is no GL context yet.
      def icon_shader(name : String) : Raylib::Shader?
        icon_shader_entry(name).try(&.shader)
      end

      # Why there is no program — `Compile`, `Link`, or nil for "there
      # was never a shader here to fail". What the icon UI (#123) puts
      # beside the shader, and the more useful half of the two, since
      # `Link` names the mistake an author is most likely to have made
      # against a vertex stage they do not control.
      def icon_shader_failure(name : String) : ShaderFailure?
        icon_shader_entry(name).try(&.failure)
      end

      # Everything this session could not build, in the order it failed.
      # The same set `ShaderLog` has on disk, for a surface that wants to
      # list them without reading a file back.
      def shader_failures : Array(ShaderCache::Entry)
        @shader_cache.failures
      end

      # **The gate, and the only place it is applied to a compile.**
      # Untrusted file, no entry, nothing reaches a driver.
      private def icon_shader_entry(name : String) : ShaderCache::Entry?
        return nil unless shader_icons_enabled?
        return nil unless source = @shader_sources[name]?
        @shader_cache.entry(name, source)
      end

      # Compiles this file's shaders now, rather than on the frame that
      # first draws one.
      #
      # Two reasons, and neither is speed. **The logfile is a count**:
      # "did three of my icons break or one" has no answer if only the
      # icons that happened to be on screen were ever attempted, and the
      # rows carrying the other two may be twelve scrolls down. And the
      # icon UI (#123) lists failures for shaders the tree is not
      # currently showing at all.
      #
      # It is not "eager on open", which ADR-0023 §5 is precisely about
      # preventing: `#shader_icons_enabled?` guards it, so an untrusted
      # file compiles nothing here or anywhere else. For a trusted file
      # this runs at the two moments the user has already said yes —
      # adopting the file, and clicking "Enable shaders".
      #
      # Safe to call before `Raylib.init_window`, which the launch path
      # does: `ShaderCache#entry` answers "not attempted" with no context
      # and caches nothing, and `ui.cr` calls this again once the window
      # is up. That second call is what actually compiles at launch.
      def warm_shader_cache! : Nil
        # Outside the guard, so the logfile names the right notebook even
        # for a session that trusts one mid-flight.
        @shader_cache.origin = @db.path
        return unless shader_icons_enabled?
        @shader_sources.each { |name, source| @shader_cache.entry(name, source) }
      end

      # Called from `ui.cr` immediately before `Raylib.close_window`.
      #
      # A GL program belongs to the context that created it, so this
      # ordering is a constraint rather than a habit — `UnloadShader`
      # after `CloseWindow` is undefined behaviour, not a late free.
      def unload_shader_cache! : Nil
        @shader_cache.unload_all
        # The 1x1 texture #122's quads are drawn over belongs to the
        # same context and dies at the same moment, so it is freed here
        # rather than through a second call `ui.cr` would have to
        # remember to make in the right order.
        unload_icon_quad_texture!
      end
    end
  end
end
