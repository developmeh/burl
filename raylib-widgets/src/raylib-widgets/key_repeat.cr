module RaylibWidgets
  # Key repeat for motions (burl's ticket #32), moved here from burl's
  # `App#tick_key_repeat!`/`#key_repeated?` (plan note 251, slice 2).
  #
  # `IsKeyPressed` is true for exactly one frame per physical press,
  # so every binding written against it needs the key tapped again to
  # fire again. That is right for a command (Ctrl+S, F10) and wrong
  # for a *motion* -- holding Down to walk a tree, or Backspace to
  # delete a word, are gestures where the hold is the input.
  #
  # ## Why not raylib's own
  #
  # Rolled here rather than taken from raylib's own
  # `IsKeyPressedRepeat`, which does exist in raylib 6.0 and is a
  # near-miss for two reasons. It reports GLFW's `GLFW_REPEAT`
  # events, whose delay and rate come from the *X server's* autorepeat
  # settings -- so the feel of holding Down would be whatever
  # `xset r rate` happens to say on the machine, differ between two
  # people's desktops, and be untunable from here. And the same
  # settings drive `GetCharPressed`, which is where typed characters
  # already come from, so adopting them would not even make the two
  # halves consistent unless the whole app went that way. Two
  # constants a reader can find and change are worth more than the
  # platform's opinion.
  #
  # X11's own defaults are a 660 ms delay at 25 Hz; these are
  # deliberately quicker on both counts, because every consumer of
  # this is a text or list motion rather than a game control, and
  # 660 ms of nothing happening reads as a dropped keypress.
  #
  # ## One key at a time
  #
  # Exactly one key repeats at a time -- the most recently pressed
  # one -- which is what every terminal, text field and window
  # manager does and what somebody rolling a finger from Down onto
  # Right expects.
  #
  # ## No raylib here
  #
  # This shard names no raylib, so a key is its `Int32` value and the
  # host answers the three questions raylib would: was this key pressed
  # this frame, is the held key still down, and what time is it. The
  # host passes one clock to both methods. burl passes `App#elapsed`,
  # `get_frame_time` accumulated (#268), which `BURL_UI_FRAME_TIME` can
  # hold still -- and since both sides of every comparison here are
  # stamped from that one clock, only differences matter and its offset
  # cancels.
  class KeyRepeat
    DELAY_SECONDS    = 0.35
    INTERVAL_SECONDS = 0.04

    @key : Int32?

    # Nothing repeats until a key is actually pressed, so the initial
    # instant is never read.
    def initialize
      @key = nil
      @next_at = 0.0
      @fires = false
    end

    # Once per frame, before anything dispatches. The block answers
    # whether the held key is still down.
    #
    # Splitting "has the interval elapsed" (here, once) from "did this
    # key fire" (`#repeated?`, as often as asked) is what makes the
    # query idempotent. A helper that advanced its own clock would be
    # *consumed* by the first caller, and two branches testing the same
    # key -- which burl's Alt+Left/Left pair already does -- would
    # silently disagree about whether it fired.
    def tick(now : Float64, & : Int32 -> Bool) : Nil
      @fires = false
      return unless key = @key
      # Released, or the window lost focus while it was held: stop, and
      # require a real press to start again.
      unless yield key
        @key = nil
        return
      end
      return if now < @next_at
      @fires = true
      # `now +`, not `@next_at +`: a frame that ran long should produce
      # one repeat, not a burst catching up on the ones it missed. A held
      # key is a rate request, not a debt.
      @next_at = now + INTERVAL_SECONDS
    end

    # Forget the held key, so it acts again only on a fresh press. For a
    # host whose context changes under a held key: burl calls this when
    # whatever reads its keys changes, so Down held in a menu does not go
    # on moving the selection in whatever a Return opened (plan 285
    # backlog).
    def reset : Nil
      @key = nil
      @fires = false
    end

    # "This key should act this frame" -- the drop-in replacement for a
    # key's pressed-this-frame test at any binding where holding the key
    # should keep it happening. Commands deliberately keep the plain
    # pressed test.
    def repeated?(key : Int32, pressed : Bool, now : Float64) : Bool
      if pressed
        @key = key
        @next_at = now + DELAY_SECONDS
        return true
      end
      @fires && @key == key
    end
  end
end
