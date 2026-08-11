# Hand-written FFI bindings for Nuklear + raylib-nuklear.
#
# There is no Crystal shard for either (checked: no "cr-nuklear" or
# equivalent exists), and nixpkgs has no `nuklear` attribute at all, so
# both halves are ours: `ui/flake-module.nix`'s `nuklear-lib` derivation
# compiles the one translation unit a single-header C library needs into
# `libraylibnuklear.a` (exactly the shape `raygui-lib` already uses next
# to it), and this file declares the Crystal side of it.
#
# Deliberately tiny. This is the *minimum* surface that proves the pipe
# works end to end — one window, one button, real input. Other items add
# their own `fun` declarations here as they need them (a popup/context
# menu call, a scrollable list widget); nobody should try to bind all of
# nuklear.h up front. Every signature below was read out of the actual
# pinned headers, not guessed.
#
# The tree's right-click context menu (`burl_ui/app_context_menu.cr`)
# was expected to need `nk_popup_*` or `nk_contextual_*` and needed
# neither: it is a plain `nk_begin` window sized to its entries, because
# `nk_contextual_begin` insists on detecting the right-click itself (a
# second input path `BURL_UI_SCRIPT` could never drive) and
# `nk_popup_begin` requires a host window whose background would paint
# over the tree. See that file's own comment for the details. The only
# addition it needed was `nk_clear`.
#
# ## Why one library, not two
#
# `raylib-nuklear.h`'s implementation block does `#define
# NK_IMPLEMENTATION` + `#include "nuklear.h"` itself, so nuklear's own
# symbols (`nk_begin`, `nk_button_label`, ...) and raylib-nuklear's
# (`InitNuklear`, `DrawNuklear`, ...) all land in the same archive with
# external linkage. Confirmed with `nm -g --defined-only` against the
# built `.a`, not assumed. Hence a single `@[Link("raylibnuklear")]`
# covers both APIs — there is no separate `libnuklear`.
#
# ## ABI note that is easy to get wrong later
#
# `raylib-nuklear.h` defines `NK_INCLUDE_FIXED_TYPES`,
# `NK_INCLUDE_STANDARD_BOOL`, `NK_INCLUDE_STANDARD_VARARGS`,
# `NK_INCLUDE_COMMAND_USERDATA` and `NK_KEYSTATE_BASED_INPUT` *before*
# including nuklear.h. `NK_INCLUDE_STANDARD_BOOL` is the one that matters
# here: it makes `nk_bool` a C `bool` (1 byte), not `int` (4 bytes). The
# `Bool` returns below are only correct because that macro is on. If
# anyone ever compiles nuklear.h standalone without going through
# raylib-nuklear.h, these returns become wrong and will read garbage.
#
# ## Intended coexistence contract with raylib/raygui input (for the
# ## items that build the real UI on top of this)
#
# burl has no event-propagation system and doesn't want one: every widget
# is a flat, independent state machine that `App` routes to by hand (see
# `RaylibWidgets::PopupMenu`'s own doc comment). Nuklear has to fit that,
# not replace it. The intended frame shape once real UI is wired in:
#
#   1. `Nuklear.update_nuklear(ctx)` runs FIRST, before any of burl's own
#      mouse/keyboard handling. It calls `nk_input_begin`, polls raylib's
#      real input state (`nk_raylib_input_mouse`/`_keyboard` — raylib's
#      normal `IsMouseButtonDown`/`GetCharPressed` etc., the same polling
#      loop everything else here uses), and `nk_input_end`. Nuklear is
#      therefore not a separate input path; it reads the same raylib state
#      burl does, one frame at a time.
#   2. All `nk_begin`/widget/`nk_end` calls for the frame happen next,
#      because nuklear only learns what is hovered/active by running the
#      layout. This is the awkward part of an immediate-mode library
#      inside a retained-ish app: you cannot ask "did nuklear want this
#      click?" before building the frame's nuklear UI.
#   3. Whoever owns the frame then asks nuklear whether it consumed the
#      input — `nk_window_is_any_hovered` (pointer is over some nuklear
#      surface) and/or `nk_item_is_any_active` (a nuklear widget is
#      mid-interaction, e.g. a text field has focus). If either is true,
#      burl's own mouse/keyboard handling should SKIP that frame, exactly
#      the "consumed" boolean checked in z-order that HANDOFF.md's item 2
#      calls for — not a bubbling/capture system.
#   4. `Nuklear.draw_nuklear(ctx)` is called LAST inside the existing
#      `begin_drawing`/`end_drawing` bracket, after everything else the
#      app draws, so nuklear surfaces (menus, popups) sit on top.
#
# So the natural wrapper for a later item is something like
# `NuklearLayer#update -> Bool` returning "I consumed this frame's
# input", called at the top of `App#update`, plus a `#draw` called at the
# bottom of `App#draw`. That wrapper is deliberately NOT built here —
# this item ships no real UI, only the proof that the pipe works.
#
# `nk_end` MUST be called for every `nk_begin`, including when `nk_begin`
# returns false (a collapsed or closed window) — nuklear's own panel
# stack requires the pairing. Not a Crystal-side detail; it's how the C
# API works.
require "raylib-cr"

@[Link("raylibnuklear")]
lib Nuklear
  # `struct nk_context` is opaque to us on purpose: its layout depends on
  # the NK_INCLUDE_* macros above, and nothing here needs to reach inside
  # it. Everything takes/returns a pointer.
  type Context = Void

  # struct nk_rect {float x,y,w,h;} — passed by value, the same way
  # raylib-cr passes `Raylib::Rectangle` by value everywhere.
  struct Rect
    x : LibC::Float
    y : LibC::Float
    w : LibC::Float
    h : LibC::Float
  end

  # enum nk_panel_flags, nuklear.h. Explicit values rather than relying on
  # `@[Flags]` auto-numbering happening to line up.
  @[Flags]
  enum WindowFlags : UInt32
    Border         =    1 # NK_WINDOW_BORDER
    Movable        =    2 # NK_WINDOW_MOVABLE
    Scalable       =    4 # NK_WINDOW_SCALABLE
    Closable       =    8 # NK_WINDOW_CLOSABLE
    Minimizable    =   16 # NK_WINDOW_MINIMIZABLE
    NoScrollbar    =   32 # NK_WINDOW_NO_SCROLLBAR
    Title          =   64 # NK_WINDOW_TITLE
    ScrollAutoHide =  128 # NK_WINDOW_SCROLL_AUTO_HIDE
    Background     =  256 # NK_WINDOW_BACKGROUND
    ScaleLeft      =  512 # NK_WINDOW_SCALE_LEFT
    NoInput        = 1024 # NK_WINDOW_NO_INPUT
  end

  # --- raylib-nuklear: lifecycle ------------------------------------
  #
  # `InitNuklear(int fontSize)` uses raylib's own default font (its text
  # measurement callback calls `GetFontDefault`/`MeasureTextEx`), so it
  # needs no font baking and no `RAYLIB_NUKLEAR_INCLUDE_DEFAULT_FONT`.
  # It returns NULL if allocation failed. `InitNuklearEx(Font, float)`
  # exists for a custom font and is left unbound until something wants it
  # — it takes a raylib `Font` by value, which would mean redeclaring
  # that struct here.
  fun init_nuklear = InitNuklear(font_size : LibC::Int) : Context*
  # The custom-font form, which `App` uses so the file browser's text is
  # the same DejaVu face (`Burl::UI::Fonts`) as every other pixel of text
  # in the app rather than raylib's blocky built-in bitmap font -- the
  # difference is obvious the moment both are on screen at once, which is
  # exactly what a modal panel over the tree does.
  #
  # It takes raylib's `Font` *by value*, which is why binding it means
  # naming raylib-cr's own struct here; that is a plain cross-lib struct
  # reference, not a redeclaration, so there is no second definition to
  # drift out of ABI step with raylib.
  #
  # Lifetime, checked in raylib-nuklear.h rather than assumed:
  # `InitNuklearEx` copies the `Font` struct into its own allocation
  # (shallow -- it keeps the caller's `texture`/`glyphs`/`recs`
  # pointers), and `UnloadNuklear` frees only that copy, never the
  # texture. So the font handed in must outlive the context, which
  # `App`'s does (it is loaded once at startup and never unloaded), and
  # unloading the context does not damage the app's own text rendering.
  fun init_nuklear_ex = InitNuklearEx(font : Raylib::Font, font_size : LibC::Float) : Context*
  fun is_nuklear_valid = IsNuklearValid(ctx : Context*) : Bool
  fun update_nuklear = UpdateNuklear(ctx : Context*)
  fun draw_nuklear = DrawNuklear(ctx : Context*)
  fun unload_nuklear = UnloadNuklear(ctx : Context*)

  # enum nk_text_align / nk_text_alignment, nuklear.h. The composite
  # `NK_TEXT_LEFT` is `MIDDLE|LEFT`, not `LEFT` on its own -- vertical
  # centring is folded into the "alignment" every label call takes.
  @[Flags]
  enum TextAlign : UInt32
    Left     =  1 # NK_TEXT_ALIGN_LEFT
    Centered =  2 # NK_TEXT_ALIGN_CENTERED
    Right    =  4 # NK_TEXT_ALIGN_RIGHT
    Top      =  8 # NK_TEXT_ALIGN_TOP
    Middle   = 16 # NK_TEXT_ALIGN_MIDDLE
    Bottom   = 32 # NK_TEXT_ALIGN_BOTTOM
  end

  # NK_TEXT_LEFT, spelled out rather than left to the caller to compose
  # (this is the one every list row and label here wants).
  TEXT_LEFT = TextAlign::Middle | TextAlign::Left

  # --- nuklear core: one window with widgets in it ------------------
  #
  # C names kept verbatim so they map 1:1 onto nuklear.h's own docs.
  fun nk_begin(ctx : Context*, title : LibC::Char*, bounds : Rect, flags : LibC::UInt) : Bool
  fun nk_end(ctx : Context*)
  fun nk_layout_row_dynamic(ctx : Context*, height : LibC::Float, cols : LibC::Int)
  fun nk_button_label(ctx : Context*, title : LibC::Char*) : Bool
  fun nk_label(ctx : Context*, text : LibC::Char*, align : LibC::UInt)

  # --- a scrollable list (the "Open database" file browser) ---------
  #
  # A *group*, not a listbox: nuklear has no listbox widget at all. A
  # group is a nested panel inside the current window that gets its own
  # scrollbar and clips its contents, which is exactly the scrollable
  # region a file list needs -- read out of nuklear.h (`nk_group_begin`
  # at its line 2897), not guessed from the shape of other GUI toolkits.
  # `nk_list_view_begin` exists too and is the virtualised form, worth
  # revisiting only if a directory listing ever gets big enough to care.
  #
  # Pairing rule, same as `nk_begin`/`nk_end` but *stricter*:
  # `nk_group_end` must be called ONLY when `nk_group_begin` returned
  # true. That is the opposite of the window pair above (where `nk_end`
  # is unconditional), and getting it wrong corrupts nuklear's panel
  # stack rather than failing loudly.
  #
  # The group takes the space of one widget slot, so the caller sets the
  # row height with `nk_layout_row_dynamic` *before* calling this, then
  # lays rows out again inside it.
  fun nk_group_begin(ctx : Context*, title : LibC::Char*, flags : LibC::UInt) : Bool
  fun nk_group_end(ctx : Context*)

  # A selectable row: draws `str` and paints it as selected when `value`
  # points at true, toggling that value when clicked. Returns whether it
  # changed this frame.
  #
  # `value` is `nk_bool*`, which is a real C `bool*` here -- see the ABI
  # note above; `NK_INCLUDE_STANDARD_BOOL` is what makes a Crystal
  # `pointerof(some_bool)` the right thing to pass rather than a 4-byte
  # int the caller would have to fake.
  fun nk_selectable_label(ctx : Context*, str : LibC::Char*, align : LibC::UInt, value : Bool*) : Bool

  # Drops the frame's accumulated draw commands. `DrawNuklear` ends by
  # calling this itself (checked in raylib-nuklear.h, line 906), so it is
  # only needed for the case where a frame's UI was built and then *not*
  # drawn -- without it, that frame's commands would still be sitting in
  # the buffer the next time anything drew.
  fun nk_clear(ctx : Context*)

  # Ends a frame without rendering it: resets the command buffer, bumps
  # `ctx->seq`, and garbage-collects windows that were not rebuilt.
  # `DrawNuklear` calls this itself as its last statement, so a frame
  # that *is* drawn must not also call it -- this is for the one case
  # where a frame is built and then deliberately thrown away
  # (`App#draw_context_menu`, when the menu closed after its window was
  # already built). Without it, the next `nk_begin` on the same window
  # trips nuklear's own `NK_ASSERT(win->seq != ctx->seq)`, whose message
  # is literally "you forgot to actually draw the window" -- and the
  # assert is live, since `ui/flake-module.nix`'s `nuklear-lib` compiles
  # with no `-DNDEBUG`.
  fun nk_clear(ctx : Context*)

  # --- input-consumption queries (see the contract note above) -------
  fun nk_window_is_any_hovered(ctx : Context*) : Bool
  fun nk_item_is_any_active(ctx : Context*) : Bool
end
