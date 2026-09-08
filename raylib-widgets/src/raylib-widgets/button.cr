module RaylibWidgets
  # A clickable rectangle with a label and a *named* action -- the
  # smallest widget in this shard, and the one every surface here was
  # otherwise reinventing.
  #
  # It is built to `PopupMenu`'s two rules, which are the whole design
  # and are not negotiable:
  #
  #   * **No opinion about input.** Nothing in this file asks raylib (or
  #     anything else) whether a mouse button is down. The owner polls
  #     the press it already polls and hands the coordinates in. A widget
  #     that detected its own click would open a second input path into
  #     the same gesture -- one a scripted step could never drive,
  #     because a script has no real X11 press to offer it. burl's
  #     `BURL_UI_SCRIPT` is that script and ADR-0018 is that bar.
  #
  #   * **An action is a name, not a callback.** `action` is an opaque
  #     `String` the owner looks up in its own table of named actions
  #     (burl's `App#build_actions`). A button therefore cannot do
  #     anything a keyboard user or a scripted step cannot, and this
  #     class holds no `Proc` reaching back into application state it has
  #     no business knowing about.
  #
  # What is left is geometry plus a little state, which is exactly what
  # makes it testable with `crystal spec` and no GPU.
  #
  # ## What it deliberately does not know
  #
  # Colours, fonts, corner radii, icons, and images. The owner draws,
  # with its own palette, the way it already draws `PopupMenu`'s rows.
  #
  # That includes the one case that looks like it wants an exception.
  # burl's rich-text toolbar has two buttons whose *face is a colour
  # swatch* rather than a label, and the private record this class
  # replaced carried the colour itself (`ToolbarButton.new("",
  # "rich-color-red", RICH_RED)`). Adding a `swatch` field here was
  # rejected: a swatch is a palette fact, palettes live on the owner's
  # side of this boundary, and an `RGB` triple in this file would be the
  # first raylib-shaped thing in a shard whose whole claim is that it has
  # none. The owner already has a key it can hang a palette off -- the
  # action name, which is unique by construction because it is a
  # dispatch key -- so the swatch lookup is one hash on the burl side and
  # this class stays a rectangle with a name. An empty `label` is not a
  # special case here at all; it simply means the owner is drawing
  # something other than text into the bounds.
  #
  # ## The four states, and which of them an owner has to use
  #
  # `enabled` is the only one with a hit-testing consequence, and it is
  # `PopupMenu::Entry#clickable` by another name and for the same reason:
  # a disabled button still occupies its slot and is still drawn (greyed,
  # by the owner), because a control that vanishes when it cannot be used
  # makes the row it was in jump. What it must never do is resolve to an
  # action.
  #
  # `toggled` is the odd one and is described at its own declaration: it
  # is a *report about the button's subject* rather than anything about
  # the pointer, so it has no hit-testing consequence (a lit button must
  # stay clickable -- ADR-0020's "pressing a lit button clears") and it
  # survives both of the state-dropping paths below.
  #
  # `hovered` and `pressed` are presentation state the owner may feed and
  # may draw, and burl currently does neither -- see `#hover` and
  # `#press`. They are here rather than left out because the two-phase
  # gesture (press here, release here, act only if both) is the thing a
  # button means that a menu row does not, and an owner that wants it
  # should not have to keep the half-finished press somewhere else.
  # `#click` is the one-phase form, and it is what a `click:x:y` script
  # step and burl's `App#handle_click` actually use.
  class Button
    record Bounds, x : Int32, y : Int32, w : Int32, h : Int32 do
      def contains?(px : Int32, py : Int32) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end
    end

    # A button that has not been placed yet. Zero-sized rather than
    # nullable bounds, so `#contains?` answers "no" for every point --
    # an unplaced button is unreachable, which is the honest reading and
    # spares every consumer a nil check on the hot path.
    UNPLACED = Bounds.new(0, 0, 0, 0)

    # What the button's *subject* currently is -- the third state, and
    # the only one in this class with three values rather than two.
    #
    # ADR-0020 is what it is for and what forces the third value: a rich
    # toolbar button reports the **effective** style, and "a selection
    # whose runs disagree -> indeterminate, drawn as neither on nor off
    # (a mixed selection is not 'off', and saying 'off' would make one
    # press wipe styling the user cannot see)". A two-valued toggle
    # would have to pick a lie.
    enum Toggle
      Off
      On
      # Neither, and **not** a placeholder for "not known yet". An owner
      # that has not worked out the answer leaves the button `Off`; this
      # value means the answer *is* "the subject disagrees with itself".
      Indeterminate
    end

    getter label : String
    getter action : String
    getter bounds : Bounds
    getter? enabled : Bool
    getter? hovered : Bool
    getter? pressed : Bool

    # Set by the owner, every frame, from whatever it is the button is
    # about. **This class never derives it**, for the reason at the top
    # of the file: deciding whether a selection's runs agree about bold
    # needs the text, and this shard knows nothing about any. It is the
    # same relationship `hovered` and `pressed` have -- the owner reads
    # the world, the widget remembers the answer and the owner draws it
    # -- with three values instead of two.
    #
    # Crystal gives an enum its own predicates, so a drawer asks
    # `button.toggled.on?` / `.indeterminate?` and there is no boolean
    # anywhere for the third state to be flattened into.
    property toggled : Toggle

    # `width`/`height` rather than a `Bounds`, because a button's size is
    # a property of the button (its label has to fit) while its position
    # is a property of the layout that contains it -- `ButtonRow#place`
    # sets the x and y and leaves the size alone.
    def initialize(@label : String, @action : String,
                   width : Int32 = 0, height : Int32 = 0,
                   @enabled : Bool = true)
      @bounds = Bounds.new(0, 0, width, height)
      @hovered = false
      @pressed = false
      @toggled = Toggle::Off
    end

    def width : Int32
      @bounds.w
    end

    def height : Int32
      @bounds.h
    end

    # Move (and optionally resize) the button. Called once per frame by
    # an owner whose layout depends on the window, which is every owner
    # burl has: geometry recomputed from live state each frame cannot go
    # stale, and a hit test run *before the first frame* -- which is
    # exactly when `BURL_UI_SCRIPT` replays its steps -- still needs
    # somewhere to have put the rectangle. Owners in that position place
    # from a pure function of state rather than from a draw.
    def place(x : Int32, y : Int32,
              width : Int32 = @bounds.w, height : Int32 = @bounds.h) : Nil
      @bounds = Bounds.new(x, y, width, height)
    end

    def place(bounds : Bounds) : Nil
      @bounds = bounds
    end

    # Disabling clears the presentation state as well as the hit test.
    # A button that greys out under a pointer that was over it would
    # otherwise stay drawn as hovered for as long as the pointer did not
    # move, which is a highlight on a control that no longer responds.
    #
    # **`toggled` deliberately survives**, and the difference is what it
    # is a fact *about*. `hovered` and `pressed` describe a pointer that
    # has gone away; `toggled` describes the document. A greyed-out **B**
    # over a bold selection is still correctly lit -- the style has not
    # stopped being bold because the button stopped being pressable --
    # and clearing it here would make a disabled button lie about the
    # thing it reports.
    def enabled=(value : Bool) : Nil
      @enabled = value
      unless value
        @hovered = false
        @pressed = false
      end
    end

    # Is `(px, py)` on a button that can be clicked? False for a
    # disabled button, so no caller has to ask both questions.
    def hit?(px : Int32, py : Int32) : Bool
      @enabled && @bounds.contains?(px, py)
    end

    # The one-phase resolution, and the shape `PopupMenu#click` already
    # set: the action if the click landed on this button, `nil`
    # otherwise. This is what an owner routing a single "a click
    # happened at (x, y)" event calls -- a real press and a scripted
    # `click:x:y` alike, which is the property that keeps them one code
    # path.
    #
    # Clears `pressed`, so a click cannot leave a button latched down.
    def click(px : Int32, py : Int32) : String?
      @pressed = false
      return nil unless hit?(px, py)
      @action
    end

    # --- the two-phase gesture ----------------------------------------
    #
    # Fed by an owner that polls the pointer every frame. Every one of
    # these takes coordinates rather than reading them, for the reason
    # at the top of this file.
    #
    # burl feeds none of them today and draws neither state, which is a
    # decision worth recording rather than a gap: its render check
    # compares exact pixels against committed goldens, and the harness
    # does not place the pointer -- so a hover highlight would make every
    # golden depend on wherever Xvfb happened to leave the mouse. The
    # states are specced here and cost nothing until a surface wants
    # them.

    # Set the hover state from a pointer position. Returns whether this
    # button is now hovered, so an owner drawing a whole row can use the
    # answer directly.
    def hover(px : Int32, py : Int32) : Bool
      @hovered = hit?(px, py)
    end

    # Begin a press. Returns whether this button took it -- an owner
    # routing a press to several buttons stops at the first `true`.
    def press(px : Int32, py : Int32) : Bool
      @pressed = hit?(px, py)
    end

    # Finish a press. The action only when the press *and* the release
    # both landed on this button, which is the escape hatch every real
    # button has: press, notice it was the wrong one, drag off, let go,
    # nothing happens.
    def release(px : Int32, py : Int32) : String?
      was_pressed = @pressed
      @pressed = false
      return nil unless was_pressed && hit?(px, py)
      @action
    end

    # Drop any half-finished gesture -- what an owner calls when the
    # surface closes, the mode changes, or the window loses focus, all
    # of which end a press that will never get its release.
    #
    # **Not `toggled`, for `#enabled=`'s reason**: it is not a gesture,
    # half-finished or otherwise. The owner recomputes it from the
    # document every frame, so the honest thing for a surface that is
    # closing is to leave the last true answer in place rather than to
    # assert `Off`, which is a claim rather than an absence.
    def clear_state : Nil
      @hovered = false
      @pressed = false
    end
  end

  # Buttons laid out left to right from one origin, sharing a height and
  # a gap.
  #
  # A row rather than a general container because that is what both of
  # burl's toolbars are and because horizontal is where the arithmetic
  # is actually annoying: each button's x depends on every width before
  # it, which is precisely the sum three separate call sites would each
  # get subtly differently. Vertical stacking is `PopupMenu`'s job and it
  # already does it.
  #
  # Widths stay per-button (`Button#width`), so a row of uniform 22px
  # squares and a row of `Unwrap`/`Apply` labels are the same object with
  # different members rather than two layout modes.
  class ButtonRow
    getter buttons : Array(Button)
    getter x : Int32
    getter y : Int32
    getter gap : Int32
    getter height : Int32

    def initialize(@buttons : Array(Button) = [] of Button,
                   @gap : Int32 = 4, @height : Int32 = 0)
      @x = 0
      @y = 0
    end

    # Put the row at `(x, y)` and lay its members out. Every button is
    # given the row's height when the row has one, so a row is one band
    # and not a ragged edge; a row constructed with `height: 0` leaves
    # each button whatever height it was built with.
    def place(x : Int32, y : Int32) : Nil
      @x = x
      @y = y
      cursor = x
      @buttons.each do |button|
        h = @height > 0 ? @height : button.height
        button.place(cursor, y, button.width, h)
        cursor += button.width + @gap
      end
    end

    # How wide the row is, gaps included and no trailing gap. Zero for an
    # empty row rather than a negative gap, which is what the naive sum
    # produces and what a caller centring the row would then be handed.
    def width : Int32
      return 0 if @buttons.empty?
      @buttons.sum(&.width) + @gap * (@buttons.size - 1)
    end

    def bounds : Button::Bounds
      h = @height > 0 ? @height : (@buttons.max_of?(&.height) || 0)
      Button::Bounds.new(@x, @y, width, h)
    end

    # The button under `(px, py)`, or nil -- skipping disabled ones, the
    # same way `PopupMenu#index_at` skips its non-clickable rows.
    def button_at(px : Int32, py : Int32) : Button?
      @buttons.find(&.hit?(px, py))
    end

    # The action of the button a click at `(px, py)` landed on, or nil.
    # Unlike `PopupMenu#click` this has no dismissal to perform: a
    # toolbar is part of its pane rather than a floating surface, so a
    # click that misses every button is simply a click this row did not
    # want -- and the owner is expected to carry on routing it, which is
    # what makes "nil" and "handled" distinguishable at the call site.
    def click(px : Int32, py : Int32) : String?
      action = nil.as(String?)
      @buttons.each do |button|
        found = button.click(px, py)
        action ||= found
      end
      action
    end

    def hover(px : Int32, py : Int32) : Button?
      @buttons.each { |b| b.hover(px, py) }
      @buttons.find(&.hovered?)
    end

    def press(px : Int32, py : Int32) : Bool
      @buttons.each { |b| b.press(px, py) }
      @buttons.any?(&.pressed?)
    end

    def release(px : Int32, py : Int32) : String?
      action = nil.as(String?)
      @buttons.each do |b|
        found = b.release(px, py)
        action ||= found
      end
      action
    end

    def clear_state : Nil
      @buttons.each(&.clear_state)
    end
  end
end
