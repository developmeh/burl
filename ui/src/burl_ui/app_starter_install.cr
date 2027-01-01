require "./app"
require "./starter_shaders"
require "./sticker_shaders"

module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 1857 DECOR-STARTERS: copies burl's own starter shader `name`
      # (`StarterShaders::ALL`) into this file's `shaders` table, as the
      # bind panel's Bind does for a starter row. True when it was copied.
      #
      # **It grants no trust** (Paul, 2026-11-26, on the follow-up to item 1:
      # "no new grant; the banner shows after Bind and the person presses
      # Enable"). It is `#commit_authored_shader!`'s create-only path and
      # nothing else, so ADR-0024 section 3 and ruling m1 stand untouched:
      # the file's trust carries to the new digest only when the file was
      # trusted just before the write, and a file that was never trusted,
      # an empty one included, stays untrusted and shows the Enable banner.
      # A name the file already has is refused and left alone, and a name
      # that is not a starter writes nothing. Both say why in the footer.
      def install_starter!(name : String) : Bool
        source = StarterShaders::ALL[name]? || StickerShaders::ALL[name]? ||
                 return authored_refuse!("shader not added: #{name} is not one of burl's starter shaders")
        commit_authored_shader!(name, source, create_only: true)
      end
    end
  end
end
