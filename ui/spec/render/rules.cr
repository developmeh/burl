# Region rules for the headless render harness (ADR-0013).
#
# Reads the render manifest (what the draw loop says it drew) and the
# rendered frame (what actually reached the framebuffer), and checks
# rules that span the two.
#
# The split matters. The manifest alone proves intent, not display: text
# drawn in the background colour, a row clipped by its panel, something
# drawn over it afterwards, or a font that failed to rasterise all pass a
# purely structural check while the screen shows nothing. Exact-pixel
# goldens catch those but say only "175 pixels differ" and break on any
# rasterisation drift. Rules keyed to the manifest's own rectangles catch
# the same class and say which row is blank -- and, because they assert
# properties of a region rather than its exact contents, they survive a
# mesa or font bump that would invalidate every golden.
#
# Deliberately no raylib dependency: this is CPU-side image inspection,
# so it builds and runs without a GPU, a display, or the raylib-cr
# vendoring the UI package needs. The frame arrives as a PPM because the
# harness already has ImageMagick to convert it, and P6 is a dozen lines
# to parse against Crystal's stdlib having no PNG decoder.
#
# Usage: render-rules <manifest.json> <frame.ppm> [expectations.rules]

require "json"

record RGB, r : UInt8, g : UInt8, b : UInt8 do
  def self.from_json_array(any : JSON::Any) : RGB
    a = any.as_a
    RGB.new(a[0].as_i.to_u8, a[1].as_i.to_u8, a[2].as_i.to_u8)
  end

  # `#rrggbb`, as the manifest's `adapted` lines write a color.
  def self.hex(value : String) : RGB
    RGB.new(value[1, 2].to_u8(16), value[3, 2].to_u8(16), value[5, 2].to_u8(16))
  end

  def to_s(io)
    io << "rgb(" << r << "," << g << "," << b << ")"
  end
end

# A rendered frame, addressable by pixel.
class Frame
  getter width : Int32
  getter height : Int32

  def initialize(@width, @height, @pixels : Bytes)
  end

  # Minimal P6 reader. Netpbm allows comments anywhere in the header and
  # any whitespace between tokens, so the header is tokenised rather than
  # matched against one expected layout.
  def self.load_ppm(path : String) : Frame
    bytes = File.open(path, "rb") { |f| f.getb_to_end }
    pos = 0

    next_token = -> do
      loop do
        while pos < bytes.size && bytes[pos].unsafe_chr.ascii_whitespace?
          pos += 1
        end
        break unless pos < bytes.size && bytes[pos] == '#'.ord
        while pos < bytes.size && bytes[pos] != '\n'.ord
          pos += 1
        end
      end
      start = pos
      while pos < bytes.size && !bytes[pos].unsafe_chr.ascii_whitespace?
        pos += 1
      end
      String.new(bytes[start, pos - start])
    end

    magic = next_token.call
    raise "#{path}: expected a P6 PPM, got #{magic.inspect}" unless magic == "P6"
    width = next_token.call.to_i
    height = next_token.call.to_i
    maxval = next_token.call.to_i
    raise "#{path}: only 8-bit PPM is supported (maxval #{maxval})" unless maxval == 255
    # Exactly one whitespace byte separates the header from the raster.
    pos += 1

    expected = width * height * 3
    actual = bytes.size - pos
    raise "#{path}: truncated raster (#{actual} bytes, expected #{expected})" if actual < expected

    new(width, height, bytes[pos, expected])
  end

  def at(x : Int32, y : Int32) : RGB
    i = (y * @width + x) * 3
    RGB.new(@pixels[i], @pixels[i + 1], @pixels[i + 2])
  end

  def in_bounds?(x, y)
    x >= 0 && y >= 0 && x < @width && y < @height
  end

  # Fraction of pixels in the rectangle that are not the given colour.
  # Zero means nothing was drawn there; near one means the region is
  # solid something-else (a filled block, or every glyph rendered as
  # tofu).
  # The right-most x in the rectangle that has any non-background pixel,
  # or nil when the whole rectangle is background.
  #
  # Written for `body_right_margin` (burl ticket #209), which is a
  # question about a *margin* and so is a question about where ink stops
  # rather than how much of it there is. The scan runs right-to-left per
  # row and stops at the first hit, so the common case -- a row whose
  # text ends well before the edge -- costs the width of the gutter and
  # not the width of the pane.
  def rightmost_ink(x, y, w, h, background : RGB) : Int32?
    right = nil
    (y...(y + h)).each do |py|
      (x + w - 1).downto(x) do |px|
        next unless in_bounds?(px, py)
        next if at(px, py) == background
        right = px if right.nil? || px > right.not_nil!
        break
      end
    end
    right
  end

  def ink_ratio(x, y, w, h, background : RGB) : Float64
    total = 0
    inked = 0
    (y...(y + h)).each do |py|
      (x...(x + w)).each do |px|
        next unless in_bounds?(px, py)
        total += 1
        inked += 1 unless at(px, py) == background
      end
    end
    return 0.0 if total.zero?
    inked / total.to_f
  end

  def most_common(x, y, w, h) : RGB
    counts = Hash(RGB, Int32).new(0)
    (y...(y + h)).each do |py|
      (x...(x + w)).each do |px|
        counts[at(px, py)] += 1 if in_bounds?(px, py)
      end
    end
    counts.max_by { |_, n| n }[0]
  end

  # The pixel in the rectangle furthest from `from`, by summed channel
  # distance: a control's ink when `from` is its fill. Furthest rather
  # than darkest so the answer does not depend on the theme being light.
  # Anti-aliased glyph edges sit between ink and fill, so a glyph's
  # solid core wins; the first such pixel in reading order breaks a tie.
  def farthest(x, y, w, h, from : RGB) : RGB
    best = from
    best_d = -1
    (y...(y + h)).each do |py|
      (x...(x + w)).each do |px|
        next unless in_bounds?(px, py)
        p = at(px, py)
        d = (p.r.to_i - from.r.to_i).abs + (p.g.to_i - from.g.to_i).abs + (p.b.to_i - from.b.to_i).abs
        if d > best_d
          best, best_d = p, d
        end
      end
    end
    best
  end
end

# One half of the tree's drop visual: which row it describes, and the
# `y` it was actually drawn at (#508). The line half also carries the
# `x` it starts at and the `depth` it stands for (#139); the parent
# half, an outline across the whole row, has neither.
record DragTargetHalf, row : Int32, y : Int32, x : Int32? = nil, depth : Int32? = nil

# The drop visual a frame drew. Either half is nil when that half was not
# drawn -- a drop at root outlines no parent, and either is skipped when
# its row has scrolled out of the visible window -- and both nil is the
# ordinary "no drag in progress" frame, which is 385 of them.
record DragTarget, line : DragTargetHalf?, parent : DragTargetHalf?

record Row,
  index : Int32,
  depth : Int32,
  marker : String,
  title : String,
  text : String,
  selected : Bool,
  rendered_as : String,
  text_bbox : Array(Int32),
  band_bbox : Array(Int32),
  # The expansion marker's own rectangle (ADR-0023 §4, ticket #120), or
  # `nil` for a row that drew no marker -- a find result, or a row whose
  # band is a rename text box. Nilable rather than defaulted because
  # "this row has no slot" is a thing a rule should be able to fail on
  # by name.
  slot_bbox : Array(Int32)?,
  # What the note wears in `notes.icon` (ADR-0023 §4, ticket #123), or
  # `""` for the default -- which is every note in every fixture here.
  #
  # Not nilable, unlike `slot_bbox` directly above, because the manifest
  # emits it unconditionally: a missing slot is a structural fact about
  # three kinds of row, where "no icon" is an ordinary *value* and the
  # one worth being able to assert for the overwhelmingly common case.
  icon : String,
  # What the frame put in the slot (ADR-0023 §3, ticket #122):
  # "marker", "glyph", "shader", or "none" for a row with no slot.
  slot_paint : String,
  # How many notes a section row stands for (#538), or `nil` for a row
  # that is not the Archive section. Most rows, and a per-fixture fact
  # rather than a corpus-wide one -- a scenario that seeds a section has
  # one such row and one that seeds none has zero, so no count belongs
  # in this sentence.
  #
  # Nilable rather than defaulted, on `slot_bbox`'s reasoning above and
  # deliberately not `icon`'s: "this row has no count" is a structural
  # fact a rule should be able to fail on **by name**, where a default of
  # `0` would let `row 3 count 0` pass against an ordinary note that has
  # no section behind it at all.
  section_count : Int32?,
  # The note id the row drew at the pane's right edge (#354), nil when
  # it drew none. `note_id_reported` is false only for a manifest
  # written before the field existed, so `row N id none` cannot pass
  # against a frame that never said.
  note_id : NoteIdInfo? = nil,
  note_id_reported : Bool = false

# A tree row's note id as drawn (#354): the text, its `[x, y, w, h]`,
# `"hint"` or `"row"` for its ink, and the x the title is cut at.
record NoteIdInfo,
  text : String,
  bbox : Array(Int32),
  ink : String,
  clip_x : Int32

# One `[[link]]` the body pane drew, as the manifest reports it
# (ticket #17): what it points at, and where its glyphs went.
# `dangling` is #97: whether burl drew it as pointing at no note.
# Every format records it, not only richtext, so a rule can assert that
# the editing view is late in markdown the same way it is in richtext.
record BodyLink, target : String, bbox : Array(Int32), dangling : Bool = false

# One link an embed card drew (plan 188): its target and whether it was
# drawn dangling. No box: a live one is in `body_links` too since slice 3.
record CardLink, target : String, dangling : Bool

# One citation marker the body pane drew (plan 188, slice 6): its number
# and whether it was drawn dangling. Not a link, so not in `body_links`.
record CitationMarker, number : Int32, dangling : Bool

# One inline image the body pane drew, as the manifest reports it (#87):
# which attachment, what became of it, and where the rectangle went.
#
# `state` is `"drawn"` for a thumbnail, `"drawing"` for an SVG whose raster
# is still being made off the frame (lane-svgbudget), and one of
# `ImageFailure`'s labels otherwise -- `not attached`, `file missing`, `not
# an image`. It is the field this record exists for. A golden can see a
# picture; what it cannot see is the difference between an image reference
# that failed and said nothing and a body with no image reference in it at
# all, because both of those are a paragraph of text.
record BodyImage, name : String, state : String, bbox : Array(Int32)

# #93's attachment chip. No bbox, unlike `BodyImage`: a chip's size is a
# function of its own label and answers no question a scenario asks,
# while an image's proves the scale setting reached the drawing (#262).
record BodyChip, name : String, state : String

record Region, name : String, bbox : Array(Int32) do
  def contains?(x : Int32, y : Int32) : Bool
    bx, by, bw, bh = bbox
    x >= bx && y >= by && x < bx + bw && y < by + bh
  end
end

# The tree row tooltip this frame drew, or none (plan 285, BUG TOOLTIP):
# the row it belongs to, the lines it wrapped the title into, and its box.
record TreeTooltipInfo, row : Int32, title : String, lines : Array(String), bbox : Array(Int32)

# The changes view's author card (plan 411, ID1-NAMES): its tone and lines,
# and its box.
record AuthorCardInfo, tone : String, lines : Array(String), bbox : Array(Int32),
  rows : Array({String, Int32, Int32}), detail_tone : String? = nil

# The floating panel a frame has up, exactly as it claims to be (#191,
# #256) -- and with none of the border slack the `Region` of the same
# name carries.
#
# A region is a *licence to draw* and the "no ink outside" invariant
# reads their union, which is why a panel hanging past the footer has
# never failed anything: the footer is a region too, so the spill lands
# somewhere legal. This is the panel on its own, so the invariant below
# can ask whether it *fits* rather than whether it landed on paper.
record Overlay, name : String, bbox : Array(Int32) do
  def x : Int32
    bbox[0]
  end

  def y : Int32
    bbox[1]
  end

  def w : Int32
    bbox[2]
  end

  def h : Int32
    bbox[3]
  end
end

class Manifest
  # A drawn context section (`context_calls` and its two siblings) as
  # its header followed by its rows, or nil for a JSON null or a manifest
  # that predates the field.
  def self.drawn_section(any : JSON::Any?) : Array(String)?
    return nil unless any && (h = any.as_h?)
    [h["header"].as_s] + h["rows"].as_a.map(&.as_s)
  end

  getter window_w : Int32, window_h : Int32
  # `App#content_h`, required: a manifest without it is from a binary that
  # predates #572, and the overlay invariant has nothing honest to compare
  # against, so the parse fails rather than falling back to the footer.
  getter content_h : Int32
  # Raylib's pointer on the photographed frame (plan 285 HARNESSPOINTER);
  # nil from a binary that did not write it.
  getter pointer : {Int32, Int32}?
  getter panel : Array(Int32)
  getter background : RGB, highlight : RGB
  # The selected tree row's fill: `highlight`, except while the reading
  # view has the keys and the row is dimmed (#476). Falls back to
  # `highlight` for a manifest that predates it.
  getter tree_highlight : RGB
  getter selected : Int32
  getter rows : Array(Row)
  getter regions : Array(Region)
  # How many of `regions`' leading entries are layout regions
  # (`App#frame_layout_region_count`), or nil for a manifest written
  # before the field. `#coverings` refuses to judge a partly covered
  # region on such a manifest rather than guess which kind it is.
  getter layout_regions : Int32?
  # The one floating panel this frame has up, or nil -- for no panel,
  # and for a manifest that predates the field. Both read as "nothing to
  # measure", which for the older ones is the honest answer: they were
  # recorded before anything measured a popup against its window.
  getter overlay : Overlay?
  # The command lines the app asked its launcher to start, in order, as
  # `command arg...` (`Platform.requested`); empty for a manifest that
  # predates the field.
  getter launch_requests : Array(String) = [] of String
  # The tree tooltip, or nil for none and for a manifest that predates it.
  getter tree_tooltip : TreeTooltipInfo?
  # The todo.txt dates this frame drew a wave under, and the sentence in the
  # box that is open over one (note 2910). Empty for an older manifest.
  getter bad_dates : Array(String) = [] of String
  getter bad_date_box : String?
  getter author_card : AuthorCardInfo?
  getter mode : String
  getter body_lines : Int32
  getter body_text : String
  # The guidance editor's buffer while `Mode::EditGuidance` is up, and
  # empty otherwise -- what the box is being edited to say, before it is
  # written. See the `guidance_edit` rule.
  getter guidance_edit : String
  # Every caret the guidance box drew, `{row, col}` (row from the top of
  # the block); nil for a manifest older than the field. See the
  # `guidance_carets` rule.
  getter guidance_carets : Array({Int32, Int32})?
  # The text the *structured* view laid out, line by line (#309), or
  # empty for a frame that drew none -- the editing view, the plain
  # path, and every manifest recorded before the field existed. All
  # three meant the same thing: there is no read-only rendering here to
  # compare against.
  getter body_drawn : String
  # The rows of that rendering drawn past the pane's right edge, as
  # `{row, extent, width}` (lane-wrapdrop). Nil for a manifest that
  # predates the field -- NOT empty: empty is the answer "every row fits",
  # and a manifest that never measured must not be able to give it.
  getter body_rows_past_pane : Array({Int32, Int32, Int32})?
  # Which `notes.format` the body pane drew under (ticket #2). Empty for
  # a manifest that predates format switching, and for any frame with no
  # note selected -- which is what those frames meant.
  getter format : String
  # The selected note's `notes.extension` (ticket #160). Empty for a
  # manifest that predates the field, for every note that has never been
  # given one, and for any frame with no note selected -- which is what
  # all three of those frames meant.
  getter extension : String
  # The selected note's `notes.view` (ticket #325): which rendering the
  # body pane drew under, as distinct from which format it read. Empty
  # for a manifest that predates the field, for every note in its
  # format's own rendering, and for any frame with no note selected --
  # which is what all three of those frames meant.
  getter view : String
  # The quadrant #325's drag would drop into right now, or the empty
  # string when no drag is in progress -- and for any manifest that
  # predates the field.
  getter matrix_drag : String
  # Plan 1009's boards as drawn, and the line under one mid-drag; empty
  # for a manifest that predates them.
  getter boards : String
  getter board_drag : String
  # The tree drop target this frame *drew*, or `nil` when the manifest
  # has no `drag_target` key at all -- which means a burl predating #508
  # wrote it, not that nothing was drawn. #508.
  #
  # **Those two are different and this type is what keeps them apart.**
  # A frame with no drag in progress is a present `DragTarget` with both
  # halves nil; a frame nobody measured is nil here. Collapsing them
  # would let `drag_target none` pass against a binary that never emitted
  # the field, which is #205's shape -- an assertion that cannot fail
  # reading as an assertion that held.
  #
  # The drawn `y`, not the row the model resolved, and the whole value of
  # the field is in that choice -- see its note in `app_manifest.cr`.
  getter drag_target : DragTarget?
  # The tree row drawn raised by a hold this frame (Open 365), or nil;
  # `tree_lifted_present` is false for a manifest written before the
  # field existed, which `lifted none` must refuse rather than pass --
  # the same line `drag_target` draws above.
  getter tree_lifted : Int32?
  getter tree_lifted_present : Bool
  # The carried copy's drawn top-left and the pointer it was drawn for
  # (Open 365), or nil; `drag_copy_present` false for a manifest that
  # predates the field.
  getter drag_copy : {Int32, Int32, Int32, Int32}?
  getter drag_copy_present : Bool
  # Where each of #332's four quadrants is scrolled to, exactly as the
  # manifest spells it -- `"do 0 schedule 0 delegate 3 drop 0"`. Empty
  # for a manifest that predates the field.
  getter matrix_scroll : String
  # Which month #374's calendar is showing, as `"2026-09"`. Empty for a
  # manifest that predates the field.
  getter calendar_month : String
  # How far #374's agenda is scrolled, in rows. `-1` for a manifest that
  # predates the field, which is distinguishable from the `0` that means
  # "the agenda fits" -- `context_scroll`'s distinction and its reason.
  getter calendar_scroll : Int32
  # How far #327's CONTEXT column is scrolled, in pixels. `-1` for a
  # manifest that predates the field, which is distinguishable from the
  # `0` that means "the column fits" -- the distinction `matrix_scroll`
  # makes with `""` and for the same reason.
  getter context_scroll : Int32
  getter settings_guidance_message : String
  getter settings_guidance_button : String
  getter settings_recipe_timer_message : String
  getter settings_recipe_timer_button : String
  # The sentence the guidance box draws above its text, "" for none,
  # and how the note's lines stand against its stored text. See the
  # `guidance_notice` and `guidance_standing` rules.
  getter guidance_notice : String
  getter guidance_standing : String
  # The guidance box while its text waits (REVIEW 3132): whether it draws
  # the text as written, each row it drew, and the line at its foot.
  getter guidance_waiting : Bool
  getter guidance_box_rows : Array(String)
  getter guidance_below : String
  getter guidance_scroll_offset : Int32
  getter guidance_scroll_total : Int32
  getter guidance_scroll_visible : Int32
  # `notes.rich_spans` as the app would write it (ticket #62). Empty for
  # a manifest that predates the field, and for every note that has
  # never been styled -- which is what those frames meant.
  getter rich_spans : String

  # What the four rich-text toolbar buttons report, as
  # `bold:on italic:mixed color-red:off color-blue:off` (#102). Empty
  # whenever the strip is not drawn -- which is not the same claim as a
  # strip whose buttons are all off, and the rule arm keeps them apart.
  getter rich_toolbar : String

  # The style QUEUED at the caret, as `bold=on` / `bold=off italic=on` /
  # `color=clear` (#102). Empty when nothing is queued -- which is every
  # frame but the one between a toolbar press with no selection and the
  # next thing the caret does.
  getter rich_pending : String
  # The footer bar's three text zones, as drawn. Empty strings for a
  # manifest that predates the footer, which is what those frames meant.
  getter footer_file : String
  getter footer_save : String
  getter footer_chip : String
  # How many times a refused write kept text while the notebook was away.
  getter away_keeps : Int32
  # What was at the session's path when the manifest was written:
  # `untitled.burl in-memory 34 B`, or `absent` for the size. Empty for
  # a manifest that predates it.
  getter session_file : String
  # The CONTEXT column's backlink rows, as drawn. Empty for a manifest
  # that predates the column, which is what those frames meant.
  getter backlinks : Array(String)
  # The heading above the text, root first, as drawn. Empty for a
  # manifest that predates it, or while it is not shown.
  getter path_row : Array(String)
  # The history panel (plan 285 HV2): the column's side, the HISTORY
  # side's rows as drawn, and the band over an old version.
  getter context_side : String
  getter history : Array(String)
  getter history_band : String
  getter searches : Array(String)
  getter filters : Array(String)
  getter views : Array(String)
  # Its ATTACHMENTS rows, as drawn -- `outline.md (1.2 KB)`, size
  # suffix included, since the suffix is half of what the row asserts.
  # Empty for a manifest that predates D5, which is what those frames
  # meant (that section drew `(none)` for every note back then).
  getter attachments : Array(String)
  getter svg_reoffers : Array(String)
  # How many times the app read an SVG's references for those rows,
  # over the whole run (burl-ff's finding A). -1 when not recorded.
  getter svg_reoffer_scans : Int32
  # Its LINKS OUT rows, as drawn -- resolved titles first, then any
  # dangling link text with its `(new)` suffix. Empty for a manifest
  # that predates D7, which is what those frames meant (that section
  # drew `(none)` for every note until ticket #1).
  getter links_out : Array(String)
  # Plan 430, VERBLINKS: CALLS, USED BY and a fence's CALLS, each the
  # header and rows the frame drew, or nil when it drew no such section.
  getter context_calls : Array(String)?
  getter context_used_by : Array(String)?
  getter context_fence_calls : Array(String)?
  # GUIDANCE's rows as drawn, markers included (plan 412, F1b).
  getter guidance_rows : Array(String)
  # Its CITATIONS rows, as drawn (plan note 188, slice 6): `1  A nested
  # note`, a missing line's with `(line missing)`. Empty where the
  # section is not drawn, and for a manifest that predates it.
  getter citations : Array(String)
  # Decorate mode (plan 186 slice 9): see `#decorate_manifest`.
  getter decorate_current : String
  getter decorate_picked : String
  getter decorate_line : String
  getter decorate_chain : Array(String)
  getter bind_rows : Array(String)
  getter bind_selected : Int32
  # DM5b/DM5c: the shader the selection previews ("" for none), and how many
  # shader rows wear "not trusted - preview off".
  getter bind_preview : String
  getter bind_hints : Int32
  # Plan 1857 G5: the bind panel's reach row, "64 own 64", "0 grayed: <hint>",
  # "0 grayed", or "none" when the panel shows no row.
  getter bind_reach : String
  getter bindings : Hash(String, String)
  # Plan 1857 G2: each ground the frame drew, as "<region> <shader> <x> <y>
  # <w> <h>", and the bind panel's line under "current:" ("none" when it
  # drew none, nil while the panel is not up). See `#ground_manifest`.
  getter grounds : Array(String)
  getter bind_paints : String?
  # Plan 1857 TEXT-ADAPT: the Text contrast ratio text over grounds was
  # drawn under (nil when off), and each line drawn in a changed color.
  # See `App#text_adapt_manifest`.
  getter text_adapt : Float64?
  getter adapted : Array(String)
  # The shader editor (plan 186 slice 10): see `#shader_editor_manifest`.
  # `""` for the name and `"closed"` for compiled while it is not open.
  getter shader_editor_name : String
  getter shader_compiled : String
  getter shader_marked : Array(Int32)
  getter shader_dirty : Bool
  getter shader_log : Array(String)
  # Its ANNOTATIONS rows, as drawn (plan 185 slice 3), and the header
  # button's label (`""` with none). Empty for a manifest that predates them.
  getter annotations : Array(String)
  getter annotations_toggle : String
  # How far the body pane is scrolled, in rows; -1 for a manifest that
  # predates the field.
  getter body_scroll : Int32
  # Its TASKS count row, as drawn (ticket #293) -- `3 open - 4 done`.
  # Empty on every frame where the section is not drawn, which is every
  # frame whose note has no task in either grammar, and for any manifest
  # that predates the field -- which is what those frames meant, since
  # nothing counted tasks in this column before #293.
  getter task_counts : String
  # Whether that section's show/hide-completed filter was hiding this
  # note's finished tasks (ticket #296) -- `hidden`, `shown`, or empty
  # on every frame with no such button on it. Empty for any manifest
  # that predates the field too, which is what those frames meant: burl
  # showed every task in the file until #296, so there was no filter to
  # be in either position.
  getter completed_tasks : String
  # Its TODO section's four row labels, as drawn (ticket #182) --
  # `PRIORITY`, `DUE`, `PROJECT`, `CONTEXT`, each with the `1/3` scope
  # qualifier the line's own tag count gives it. Empty on every frame
  # where the section is not drawn, which is every frame outside
  # `EditBody` on a todo.txt note, and for any manifest that predates
  # the field.
  getter todo_labels : Array(String)
  # Its two tag rows, as drawn (ticket #183) -- `+family +urgent`, or
  # `+family (3)` where the column could not hold all three. Empty on
  # every frame where the section is not drawn or the caret is not on a
  # task, and for any manifest that predates the field.
  getter todo_project : String
  getter todo_context : String
  # Its PAIRS row, as drawn (ticket #284) -- `rec:1m id:7`, or
  # `rec:1m (3)`, with `due` and a `pri:` that is the priority left
  # out. Empty on the same frames the two above are.
  getter todo_pairs : String
  # The open tag editor's two sections, as one line:
  # `REMOVE +family | ADD +burl +docs (2 more)`. Empty when it is shut.
  getter todo_tag_panel : String
  getter todo_pairs_panel : String
  # The caret line's Eisenhower quadrant (ticket #325) -- `do`,
  # `schedule`, `delegate`, `drop`, read off the line's `ike:` pair.
  # Empty for a task in no quadrant, for a caret on a blank line, and
  # on every frame the TODO section is not drawn.
  getter todo_ike : String
  # The system menu's rows, as drawn -- empty on every frame where it
  # is closed, and for any manifest that predates ticket #11.
  getter menu : Array(String)
  # The tree filter box's text, "" when it is closed.
  getter tree_filter : String
  # `label=chord` for each File menu row that shows a chord (#189).
  getter menu_chords : Array(String)
  # `label=line` for each File menu row with a line under its label.
  getter menu_notes : Array(String)
  # `time text` for each notice in the session history, newest first.
  getter notices : Array(String)
  # The label of the File menu row the keyboard has highlighted, or ""
  # when none is (and for any manifest that predates the field).
  getter menu_highlight : String
  # The same for the mouse-opened menu the keys act on (a context submenu
  # before its parent), and for the context menu's own row, which stays
  # lit beside a submenu. "" when none is, and for older manifests.
  getter popup_highlight : String
  getter context_menu_highlight : String
  # The tree context menu's submenu rows (#481), as the menu holds
  # them -- empty on every frame with none open, and for any manifest
  # recorded before the field existed. See the `context_submenu` rule
  # for why it is a field rather than something a golden covers.
  getter context_submenu : Array(String)
  # The tree context menu's own rows, as drawn -- empty on every frame
  # where it is shut, and for any manifest recorded before the field
  # existed. See the `context_menu` rule.
  getter context_menu : Array(String)
  # Labels any popup on this frame could not draw inside its own box
  # (#342), untruncated. Empty on a healthy frame -- and empty for every
  # manifest recorded before the field existed, which is the honest
  # reading of those: nothing had measured a menu label against its menu
  # yet. `Overlay` next door is nil for the same reason.
  getter menu_overflow : Array(String)
  # The file browser's hint line (ticket #200): the message in full,
  # the lines it was drawn as, and the band those lines went into.
  # Empty on every frame the browser is shut, and for any manifest that
  # predates the field -- which is what those frames meant.
  #
  # Two spellings of one string, and the gap between them is the point:
  # the wrap truncates, so `hint_lines` is what a reader gets and
  # `hint_full` is what the app meant to say.
  getter hint_full : String
  getter hint_lines : Array(String)
  getter hint_bbox : Array(Int32)
  # The stopped Serve panel's sentence (#420, #433), on the same two
  # spellings: what the app meant to say, and the lines it drew. Empty
  # whenever that half of the panel is not on screen.
  getter serve_intro_full : String
  getter serve_intro_lines : Array(String)
  # The running Serve panel's `this machine's words` line as drawn
  # (REVIEW 2558 item 5), the words a machine asking to pair checks.
  # Empty while the panel is stopped or closed, and with identity off.
  getter serve_words : String
  # The line under it about this computer's key, whole as drawn, and its
  # button's label, `!` before a greyed one (SIGNBTN). Each is empty when
  # the panel drew none.
  getter serve_sign_line : String
  getter serve_sign_button : String
  # The running panel's code half (REVIEW 2939): the code line or "No code
  # showing.", its button's label, and the line naming who wants to connect.
  # Each is empty when the panel drew none.
  getter serve_code : String
  getter serve_code_button : String
  getter serve_asked : String
  # The notice that a code was used, each line then its two buttons; nil
  # when the panel drew none.
  getter code_uses : Array(String)?
  # #434's merge preview, as the panel states it. A frame with no
  # preview open reads as empty strings and zeroes, which is what those
  # frames mean -- and is why `merge_preview_source` on a frame that
  # never opened the panel fails rather than passing vacuously.
  getter merge_preview_source : String
  getter merge_preview_notes : Int32
  getter merge_preview_blocks : Int32
  getter merge_preview_conflicts : Int32
  getter merge_preview_declined : Int32
  getter merge_preview_base : String
  getter merge_preview_attachments : String
  getter merge_preview_settings : String
  getter merge_preview_identity : String
  # REVIEW 3054: the trust line and the line of what trusted gives, each
  # "" when the panel draws none.
  getter merge_preview_trust : String
  getter merge_preview_trusted : String
  getter merge_preview_decoration : String
  getter merge_preview_title : String
  getter merge_preview_fork : String
  getter merge_preview_outside : String
  getter merge_preview_linked : String
  # Each preview line as `<kind>  <text>`, before it is cut to the panel
  # (plan 1009, TABLE-RESOLVE, R1). Empty in a manifest from before it.
  getter merge_preview_lines : Array(String)
  getter merge_preview_shown : Array(String)
  getter merge_preview_count : Array(String)
  # A stop for a copy's record (plan 2542): the browser's row and button,
  # Pull's row and the preview's rows, each "" when the frame draws none.
  getter import_stop : Hash(String, String)
  # The held-forks panel: each row as `title | served | holds`, and the
  # question open over it ("" when none).
  getter held_forks_rows : Array(String)
  getter held_forks_confirm : String
  # Find-as-you-type's model side: the query the results were run
  # against, the scope chip they ran under, and how many hits came back.
  # A manifest that predates find reads as "no query, all scope, no
  # hits", which is what those frames meant.
  getter find_query : String
  getter find_scope : String
  getter find_results : Int32
  # The number a Ctrl+G query named when no note has it (plan 410 slice 3,
  # frame F7), nil when the query named none or a note that exists.
  getter find_missing : String?
  # What a `:n` query said instead of a line (F11c, F11d), or nil.
  getter find_notice : String?
  # Ctrl+F in the open note (plan 410 slice 2): the bar's state, the
  # count it shows, and the match bands drawn this frame.
  getter note_find_open : Bool
  getter note_find_query : String
  getter note_find_label : String
  getter note_find_bands : Int32
  getter note_find_case_sensitive : Bool
  getter note_find_current_band : Array(Int32)?
  # The resolver's snapshot (#149). `conflict_index` is -1 whenever the
  # panel is shut, so a rule naming a side is only ever meaningful in a
  # scenario that actually opened it.
  getter conflicts_queued : Int32
  getter conflict_index : Int32
  getter conflict_note : String
  getter conflict_scalar : Bool
  getter conflict_attachment : String
  getter conflict_take_theirs : Bool
  getter conflict_base : String
  getter conflict_mine : String
  getter conflict_theirs : String
  getter conflict_name_choice : String
  getter conflict_answers : String
  # The subject as drawn, and a table conflict's two muted lines (plan
  # 1009, TABLE-RESOLVE: R2 and R3a under the sides, R4 under the
  # subject). Empty where the panel draws none, and in a manifest from
  # before them.
  getter conflict_subject : String
  getter conflict_cell_note : String
  # The panel's title as drawn, "Merge conflict 2 of 2" (plan 280,
  # CONFLICTCOUNT). Empty in a manifest from before it.
  getter conflict_title : String
  getter conflict_columns_differ : String
  # The scalar row's context half (#385), joined the way the panel draws
  # it. The three sides above are the fields *still in question*; this is
  # the rest of what the row was queued for, which the note already holds
  # from theirs. Empty on a block row and on a scalar row where nothing
  # settled, and a manifest that predates it reads as empty -- which is
  # what those frames meant, the split not existing yet.
  getter conflict_settled : String
  # The refusal the panel is showing, whole and as drawn (#378) -- the
  # `hint_full`/`hint_lines` pair above, one panel over and for its
  # reason: the wrap caps and then truncates, so only the two together
  # can say whether the sentence on screen is the sentence.
  getter conflict_refusal : String
  getter conflict_refusal_lines : Array(String)
  # The *other* conflict queue (#338), and the fields say why it needs
  # its own vocabulary rather than more values on the ones above.
  # `conflicts_queued` counts drain-shaped rows waiting on
  # `Mode::Conflicts`; `write_conflicts_queued` counts **lines** carrying
  # a mark in the body's gutter, which is a different number about a
  # different event with a different resolver. `marked` is that count
  # narrowed to the open note, so a rule can say "the gutter has two
  # marks in it" without knowing what else the file holds.
  #
  # `write_conflict_versions` is the numbered list the open resolver is
  # showing, one entry per incoming version as `"<n> <origin> <theirs>"`
  # -- the N-way part, and the part a golden cannot assert, because at
  # 800x450 three versions of one line look like three lines of grey.
  getter write_conflicts_queued : Int32
  getter write_conflicts_marked : Int32
  # Plan 2052 S2: whether a card is unfolded, its rows' words, and its
  # choices' labels as drawn.
  getter write_conflict_chip : String
  getter write_conflict_notice : String
  getter write_conflict_notice_position : String
  getter write_conflict_card : Bool
  getter write_conflict_card_rows : Array(String)
  getter write_conflict_choices : Array(String)
  # Plan 185 S2a's remark marks: the file-wide line count behind the
  # footer, the marks this frame drew, the hovered line, and which hover
  # ink it drew (the faint "+" or the count).
  getter remarked_lines : Int32
  getter remarks_marked : Int32
  getter remark_hover_row : Int32
  getter remark_plus : Bool
  getter remark_count : Int32
  # Plan 409 slice 4: the file's switch, how many lines of the open note
  # changed since this machine looked, whether the changes view is on,
  # and the tree titles drawn bold.
  getter seen_on : Bool
  getter seen_changes : Int32
  getter seen_view : Bool
  getter unseen_titles : Array(String)
  # Plan 369 slice 2: the footer bell as the app counted it -- nil when
  # the manifest has no `bell`, which a `bell*` rule refuses rather than
  # reading as an idle bell. `changed` is nil with tracking off, where the
  # bell has one number.
  getter bell : {changed: Int32?, open: Int32, popup: Bool, tab: String, rows: Array(String), remarks: Int32}? = nil
  # Plan 369 slice 3: the Updates view as the app held it -- nil when the
  # manifest has no `updates`, which an `updates*` rule refuses.
  # REVIEW 1522 S4: the Clear all strip offered, as "<place>: <words>", or
  # nil for none.
  getter cleared : String? = nil
  getter updates : {open: Bool, window: String, filter: Bool, strip: Bool, back: Bool, wrapped: Bool, rows: Array(String), remarks_filter: Bool, sort: String, who: Array(String), groups: Array(String)}? = nil
  # REVIEW 3101: the To accept page as the app held it -- nil when the
  # manifest has no `to_accept_page`, which a `to_accept_page*` rule refuses.
  getter to_accept_page : {open: Bool, rows: Array(String), text: Array(String), words: Hash(String, String)}? = nil
  # S2c: each open card as drawn, `{row, remarks, rows}`.
  getter remark_cards : Array({Int32, Int32, Int32})
  # Is the pointer being offered a link or a checkbox (#514)?
  #
  # The manifest's only report of something burl does NOT paint: the
  # OS cursor shape. Absent from every manifest recorded before the
  # field existed, which reads as `false` -- the honest answer, since
  # those frames could not have been asserting it.
  getter body_link_cursor : Bool
  getter write_conflict_versions : Array(String)
  getter write_conflict_mine : String
  # The top-level task list's model side (ticket #180): which chip is
  # lit, how many tasks that chip selected, and the tag vocabulary the
  # chips were derived from. A manifest that predates it reads as "no
  # filter, no tasks, no tags", which is what those frames meant --
  # nothing had scanned.
  getter tasks_filter : String
  getter tasks_count : Int32
  getter tasks_tags : Array(String)
  # The search drawer's model side (#496, #499): the strip, the keys,
  # the query as its controls left it, the chips as drawn, the status.
  # A manifest that predates it reads as "closed, empty query".
  getter search_open : Bool
  getter search_transient : Bool
  getter search_tags : Array(String)
  getter search_filter_open : Bool
  getter search_filter_text : String
  getter search_picker : Array(String)
  getter search_picker_selected : Int32
  getter search_focus : String
  getter search_text : String
  getter search_query : String
  getter search_kinds : Array(String)
  getter search_match : String
  # AC 4: case is its own fact on the query now, so it is its own field
  # here. `search_match` stays exactly as it was -- four expectations
  # files assert it, and the split adds a state rather than renaming one.
  getter search_case : Bool
  getter search_archived : Bool
  # AC 3: the grouping, one entry per group, `<join> <terms>`. The
  # difference `search_tags` flattens away.
  getter search_groups : Array(String)
  getter search_lines : String
  getter search_scope : Array(String)
  getter search_status : String
  getter search_views : Array(String)
  # The personal dictionary panel's model side (#252): the words the
  # panel is holding, and the one it has asked about but not yet
  # removed. A manifest that predates it reads as "no words, nothing
  # armed", which is what those frames meant -- nothing had opened it.
  getter dictionary_words : Array(String)
  getter dictionary_armed : String
  # #538's armed archive: the title of the note the tree is asking
  # about, or `""`. A manifest that predates the field reads as "nothing
  # armed", which is what every one of those frames meant.
  getter archive_armed : String
  # The delete guard's question, by the armed note's title, or `""`.
  getter delete_armed : String
  # The wikilink dropdown's model side (ticket #41): whether it owns the
  # frame's keys, the query its rows were computed from (which the
  # debounce lets lag what has been typed, and is therefore the honest
  # thing to assert), which row is highlighted, and the rows themselves.
  # A manifest that predates the picker reads as "closed, nothing", which
  # is what those frames meant.
  getter link_picker_open : Bool
  getter link_picker_query : String
  getter link_picker_selected : Int32
  getter link_picker_rows : Array(String)
  # Which picker rows carry the archived marker (#538), by index.
  getter link_picker_archived : Array(Int32)
  # Plan 430 slice 2: a recipe's lint marks, each `line:start-end message`,
  # and how many reason rows the last frame laid out.
  getter recipe_lint : Array(String)
  getter recipe_reason_rows : Int32
  # The lines whose reason has a fix button (RECIPEFIX).
  getter recipe_fix_buttons : Array(Int32)
  # The recipe completer: open, its stage, its rows as `text  detail`, the
  # doc lines under them as `label text`, and its muted line of keys.
  getter recipe_complete_open : Bool
  getter recipe_complete_stage : String
  getter recipe_complete_rows : Array(String)
  getter recipe_complete_doc : Array(String)
  getter recipe_complete_footer : String
  getter recipe_hover_row : Int32
  getter recipe_hover_lines : Array(String)
  getter recipe_hover_line_row : Int32
  getter recipe_hover_below_row : Int32
  getter recipe_name_lit : Array(String)
  getter recipe_name_lines : Array(String)
  # The key bindings view's selected row, `"<mode> <actions>"`, or "" with
  # no row selected or the view not open (app_key_bindings.cr).
  getter kb_selected : String
  # The RUN bar and panel (plan 430 slice 3).
  getter recipe_run_bar : String
  getter recipe_run_panel : String
  getter recipe_run_status : String
  getter recipe_run_steps : Array(String)
  getter recipe_run_lines : Array(String)
  getter recipe_run_marks : String
  getter file_browser_open : Bool
  getter file_browser_selected : String
  getter file_browser_links : String
  getter file_browser_focus : String
  getter file_browser_base_url : String
  getter file_browser_links_hint : String
  getter file_browser_rows : Array(String)
  # The directory line as drawn, pinned under the harness (#248).
  getter file_browser_path : String
  # The rename field's model side: what it holds, and whether all of it
  # is still selected. Empty/false for a manifest that predates
  # double-click rename, and for every frame not in `Mode::Rename`.
  getter rename_text : String
  getter rename_select_all : Bool
  # The hand-built field holding the keyboard, whichever one it is
  # (#188): the find query, the rename title, or the theme editor's hex.
  # `-1`/`-1` on a frame with no such field, and on any manifest that
  # predates the caret -- which is what those frames meant, since the
  # fields they photographed had no caret to record.
  getter field_text : String
  getter field_caret : Int32
  getter field_anchor : Int32
  # The `[[links]]` the body pane drew, in draw order. Empty for a
  # manifest that predates ticket #17, which is what those frames meant
  # (nothing recorded them, and nothing could be clicked).
  getter body_links : Array(BodyLink)
  # The verb words the body drew in the verb ink (plan 430, VERBLINKS).
  getter body_verbs : Array(BodyLink)
  # The links inside embed cards, in layout order (`body_card_links`).
  getter body_card_links : Array(CardLink)
  # The citation markers the body drew, in draw order (`citation_markers`).
  getter citation_markers : Array(CitationMarker)
  # The inline images the body pane drew, in draw order (#87). Empty for
  # a manifest that predates it, and for every body with no `![](...)` in
  # it -- which are, deliberately, not the same statement once a rules
  # file says `body_images none` about a frame that has one.
  getter body_images : Array(BodyImage)
  # The attachment chips the body pane drew, in draw order (#93). Empty
  # for a manifest that predates it and for every body with no
  # `[label](attachment)` in it -- and, as with `body_images`, those
  # stop being the same statement the moment a rules file says
  # `body_chips none` about a frame that has one.
  getter body_chips : Array(BodyChip)
  getter body_actions : Array(String)
  # The selection bands the body pane drew, in draw order (ticket #82).
  # Empty for a manifest that predates it, which is what those frames
  # meant -- the body pane drew no band for any selection at all.
  getter body_selection : Array(Array(Int32))
  # #476: the source text following the reading caret (nil when none was
  # drawn), the source a reading selection covers, and the source text
  # following the editor's caret (nil outside the editor). A caret is
  # asserted by what it stands before, not by where it was painted.
  getter read_caret_after : String?
  # Plan 285 D1: the same of the dimmed caret Escape leaves, and the
  # top-left it was painted at (nil when none was).
  getter read_kept_after : String?
  getter read_kept_at : {Int32, Int32}?
  getter read_selection_text : String
  getter body_caret_after : String?
  # #476: whether the reading view has the keys (the tree row dims).
  getter? read_focus : Bool
  # #563: open read-only because a newer burl wrote this file, and the
  # banner's current sentence (nil when there is no banner).
  getter? read_only : Bool
  getter read_only_message : String?
  # The settings panel's shader-trust row (ticket #128): the sentence it
  # drew, and its button's label, or "none" for the two states that draw
  # no button. Empty/"none" for a manifest that predates the row, and for
  # every frame not in `Mode::Settings` -- which is what those frames
  # meant, the panel being the only thing that draws either.
  #
  # This is the assertion a golden cannot make. "No shaders in this
  # file" and "2 shaders, not enabled" are the same handful of pixels
  # wide to a diff and opposite claims about whether somebody else's
  # GLSL is a keypress away, and the button's *label* is the whole of
  # what the row lets you do.
  getter settings_shader_message : String
  getter settings_shader_button : String
  # The warning line drawn under the row, "" when none was (review 2045
  # item 2 A: Enable is offered only with it on screen).
  getter settings_shader_warning : String
  # The offer strip's sentence, "" when the strip is down, and each
  # shader's answer as `name:why` in the file's order (SHADER-TRUST, plan
  # 411, REVIEW 2247).
  getter shader_offer_message : String
  getter shader_states : String
  # The Tracing panel's three settings, the exporter's state, and -- in
  # `Mode::Tracing` only -- the sentence it drew and which field has the
  # keyboard (#563 S6b, ADR-0044 §7).
  #
  # `tracing_state` is `"none"` for a process with no tracer installed,
  # which is a **different fact** from `tracing_enabled` being false: one
  # says the person turned it off, the other says there is nothing
  # running to turn on. Every burl binary reports `"none"` today, and
  # the day one does not is the day this field starts varying.
  #
  # `tracing_status` is `""` when the key was absent, which is every
  # frame outside the panel. A rules file naming it there asserts
  # against `""` and says so, on `settings_shader_message`'s own
  # convention directly above.
  # The settings panel's popup strip, as `label=action` pairs in drawn
  # order, empty outside `Mode::Settings` (#563 S6b).
  #
  # The pairing is the point rather than the labels: the two arguments to
  # `PopupMenu::Entry.new` are positional, so `ui/action-names-check.sh`
  # -- which reads `action:` keywords and `@actions[...]` lookups -- is
  # structurally unable to see them, and a typo in one is #561's defect
  # exactly (a lit row that raises `KeyError` on click).
  getter settings_menu : Array(String)
  getter tracing_enabled : Bool
  getter tracing_endpoint : String
  getter tracing_ca_file : String
  getter tracing_state : String
  getter tracing_status : String
  getter tracing_focus : String
  # Plan 411 ID1-ROOT: the two identity rows and, while it is open, the
  # walkthrough (`App#manifest_identity`), as text keyed by field. Empty
  # for a manifest written before the field existed.
  getter identity : Hash(String, String)
  # The live palette, and the theme editor's selection (ticket #166).
  # `theme_slot` is -1 and `theme_hex` empty on every frame the editor
  # is not up, which is the same "empty means it was not there"
  # convention `format` and `extension` use.
  #
  # This is the one thing that can say *which* colour a frame is
  # drawing in. A theme is all colour, so two frames under two schemes
  # are the same glyphs in the same places -- a golden proves the pixels
  # moved and cannot say what moved them, or that the hex a scenario
  # typed is the hex that landed.
  getter theme_id : String
  getter theme_slots : Array(String)
  getter theme_slot : Int32
  getter theme_hex : String
  # `burl01` as the scheme set it ("" when it did not), and the chrome's
  # dark ink it resolves to ("" in a manifest that predates the field).
  getter theme_burl01 : String
  getter theme_chrome_dark : String
  # The six inks as drawn (`burl01` to `burl06`), the theme editor's
  # indices 17 to 22 (plan 1857, theme items 5c, 5b); empty in a manifest
  # that predates the field.
  getter theme_inks : Array(String)
  # The settings panel's rows as values (ticket #205), name => value,
  # stringified so one rule can name any of them and a future row costs
  # a line in `app_manifest.cr` rather than a branch here. Empty for a
  # manifest that predates the field -- which is what those frames
  # meant, and which a rule naming a setting then fails on rather than
  # passing vacuously.
  getter settings : Hash(String, String)
  # `AnimationGate#forced_repaints` as the frame held it: redraws the gate
  # forced that `Composite` would have skipped. -1 for a manifest that
  # predates the field, so a rule naming it fails rather than passing on
  # a zero nobody wrote.
  getter forced_repaints : Int64
  # Each page sticker the frame drew or left waiting, as "<shader> drawn"
  # or "<shader> waiting" (plan 1857 S1d). Nil for a manifest that predates
  # the field, so a rule naming it fails rather than passing.
  getter stamps : Array(String)?
  # Every shader name the sticker path asked for (plan 1857 S1d). Nil
  # before the field existed.
  getter stamp_shader_asks : Array(String)?
  # Each page sticker the frame drew, as "<shader> playing" or "<shader>
  # resting" (plan 1857 REPLAY). Nil before the field existed.
  getter stamp_plays : Array(String)?
  # The hovered sticker whose outline and x drew, by shader, and the drag's
  # ghost as "<shader> drawn" or "<shader> waiting" (review 2045 item 1 A).
  # "none" when nothing drew; nil before the fields existed.
  getter stamp_hover : String?
  getter stamp_ghost : String?
  # The open sticker panel: its tiles by label, the chosen tile, the line
  # under the grid and Place's state (plan 1857 PICTURE-REOPEN and
  # PICTURE-KEYS). Nil while the panel is closed, and nil with
  # `stamp_panel_present` false before the field existed, so a rule about
  # the panel fails on an old frame.
  getter stamp_panel : Hash(String, JSON::Any)?
  getter? stamp_panel_present : Bool = false
  # What the open file pins (ADR-0040, #49), key => value as text. Empty
  # for a file with no pins and for a manifest that predates the field;
  # `pinned <key> none` on the second still fails because the `pinned`
  # directive asks the frame to *have* the field, so an old frame cannot
  # pass a "nothing pinned" rule vacuously.
  getter settings_pinned : Hash(String, String)
  getter? settings_pinned_present : Bool
  # Which rows of the settings form the frame had on screen (#330):
  # `{offset, visible, total}`, or all zeroes for a frame with no panel
  # up and for a manifest that predates the field. A rules file asking
  # about it on such a frame therefore fails rather than passing
  # vacuously -- `total` cannot honestly be 0.
  #
  # The assertion the golden cannot make. A panel showing rows 1..9 and
  # one showing rows 0..8 are the same nine controls in the same nine
  # places with different values in them, and an offset that had quietly
  # stopped moving would go on satisfying every other rule in this file.
  getter settings_scroll : Array(Int32)
  getter serve_scroll : Array(Int32)
  # `{field_y, field_h, band_top, band_h}`; field_y nil when no field.
  getter serve_focus : Tuple(Int32?, Int32, Int32, Int32)? = nil
  # The Serve panel's list of burls on this network as drawn (plan 411,
  # D1-2), or nil when no list was drawn. Read whole by the `disc_*` rules.
  getter discovery : JSON::Any? = nil
  # The Serve panel's Send as drawn (plan 412 F3-P2), or nil when the
  # panel was not drawn. Read whole by the `send_*` rules.
  getter send : JSON::Any? = nil

  def initialize(path : String)
    j = JSON.parse(File.read(path))
    @window_w = j["window"]["w"].as_i
    @window_h = j["window"]["h"].as_i
    @content_h = j["content_h"].as_i
    @pointer = j["pointer"]?.try { |p| {p["x"].as_i, p["y"].as_i} }
    @panel = ["x", "y", "w", "h"].map { |k| j["panel"][k].as_i }
    @background = RGB.from_json_array(j["colors"]["background"])
    @highlight = RGB.from_json_array(j["colors"]["highlight"])
    @tree_highlight = j["colors"]["tree_highlight"]?.try { |c| RGB.from_json_array(c) } || @highlight
    @selected = j["selected"].as_i
    @mode = j["mode"].as_s
    @body_lines = j["body_lines"].as_i
    # Older manifests predate this field; a missing one reads as "no
    # body", which is what those frames meant.
    @body_text = j["body_text"]?.try(&.as_s) || ""
    @guidance_edit = j["guidance_edit"]?.try(&.as_s) || ""
    @guidance_carets = j["guidance_carets"]?.try(&.as_a.map { |c| a = c.as_a; {a[0].as_i, a[1].as_i} })
    @body_drawn = j["body_drawn"]?.try(&.as_s) || ""
    @body_rows_past_pane = j["body_rows_past_pane"]?.try(&.as_a.map { |r| a = r.as_a; {a[0].as_i, a[1].as_i, a[2].as_i} })
    @format = j["format"]?.try(&.as_s) || ""
    @extension = j["extension"]?.try(&.as_s) || ""
    @view = j["view"]?.try(&.as_s) || ""
    @matrix_drag = j["matrix_drag"]?.try(&.as_s) || ""
    @boards = j["boards"]?.try(&.as_s) || ""
    @board_drag = j["board_drag"]?.try(&.as_s) || ""
    # Absent only for a manifest a burl older than #508 wrote, which is
    # why this is `nil` rather than an empty `DragTarget`: the rules that
    # read it have to be able to refuse that manifest instead of passing
    # over it.
    @drag_target = j["drag_target"]?.try do |dt|
      half = ->(key : String) do
        dt[key]?.try do |h|
          next nil unless h.as_h?
          DragTargetHalf.new(row: h["row"].as_i, y: h["y"].as_i,
            x: h["x"]?.try(&.as_i), depth: h["depth"]?.try(&.as_i))
        end
      end
      DragTarget.new(line: half.call("line"), parent: half.call("parent"))
    end
    @tree_lifted_present = j.as_h.has_key?("tree_lifted")
    @tree_lifted = j["tree_lifted"]?.try(&.as_i?)
    @drag_copy_present = j.as_h.has_key?("drag_copy")
    @drag_copy = j["drag_copy"]?.try do |c|
      h = c.as_h?
      h ? {h["x"].as_i, h["y"].as_i, h["pointer_x"].as_i, h["pointer_y"].as_i} : nil
    end
    @matrix_scroll = j["matrix_scroll"]?.try(&.as_s) || ""
    @calendar_month = j["calendar_month"]?.try(&.as_s) || ""
    @calendar_scroll = j["calendar_scroll"]?.try(&.as_i) || -1
    @context_scroll = j["context_scroll"]?.try(&.as_i) || -1
    gr = j["settings_guidance_row"]?
    @settings_guidance_message = gr.try(&.["message"].as_s) || ""
    @settings_guidance_button = gr.try { |r| r["button"]?.try(&.["label"].as_s) } || ""
    rt = j["settings_recipe_timer_row"]?
    @settings_recipe_timer_message = rt.try(&.["message"].as_s) || ""
    @settings_recipe_timer_button = rt.try { |r| r["button"]?.try(&.["label"].as_s) } || ""
    @guidance_notice = j["guidance_notice"]?.try(&.as_s) || ""
    @guidance_standing = j["guidance_standing"]?.try(&.as_s) || ""
    @guidance_waiting = j["guidance_waiting"]?.try(&.as_bool) || false
    @guidance_box_rows = j["guidance_box_rows"]?.try(&.as_a.map(&.as_s)) || [] of String
    @guidance_below = j["guidance_below"]?.try(&.as_s) || ""
    gs = j["guidance_scroll"]?
    @guidance_scroll_offset = gs.try(&.["offset"].as_i) || -1
    @guidance_scroll_total = gs.try(&.["total"].as_i) || -1
    @guidance_scroll_visible = gs.try(&.["visible"].as_i) || -1
    @rich_spans = j["rich_spans"]?.try(&.as_s) || ""
    @rich_toolbar = j["rich_toolbar"]?.try(&.as_s) || ""
    @rich_pending = j["rich_pending"]?.try(&.as_s) || ""
    footer = j["footer"]?
    @footer_file = footer.try(&.["file"].as_s) || ""
    @footer_save = footer.try(&.["save"].as_s) || ""
    @footer_chip = footer.try(&.["chip"].as_s) || ""
    @session_file = j["session_file"]?.try(&.as_s) || ""
    @away_keeps = j["away_keeps"]?.try(&.as_i) || 0
    @backlinks = j["backlinks"]?.try(&.as_a.map(&.as_s)) || [] of String
    @path_row = j["path_row"]?.try(&.as_a.map(&.as_s)) || [] of String
    @context_side = j["context_side"]?.try(&.as_s) || ""
    @history = j["history"]?.try(&.as_a.map(&.as_s)) || [] of String
    @history_band = j["history_band"]?.try(&.as_s) || ""
    @searches = j["searches"]?.try(&.as_a.map(&.as_s)) || [] of String
    @filters = j["filters"]?.try(&.as_a.map(&.as_s)) || [] of String
    @views = j["views"]?.try(&.as_a.map(&.as_s)) || [] of String
    @attachments = j["attachments"]?.try(&.as_a.map(&.as_s)) || [] of String
    @svg_reoffers = j["svg_reoffers"]?.try(&.as_a.map(&.as_s)) || [] of String
    @svg_reoffer_scans = j["svg_reoffer_scans"]?.try(&.as_i) || -1
    @links_out = j["links_out"]?.try(&.as_a.map(&.as_s)) || [] of String
    @context_calls = Manifest.drawn_section(j["context_calls"]?)
    @context_used_by = Manifest.drawn_section(j["context_used_by"]?)
    @context_fence_calls = Manifest.drawn_section(j["context_fence_calls"]?)
    @guidance_rows = j["guidance_rows"]?.try(&.as_a.map(&.as_s)) || [] of String
    @citations = j["citations"]?.try(&.as_a.map(&.as_s)) || [] of String
    dec = j["decorate"]?
    @decorate_current = dec.try(&.["current"]?).try(&.as_s?) || ""
    @decorate_picked = dec.try(&.["picked"]?).try(&.as_s?) || ""
    @decorate_line = dec.try(&.["line"]?).try(&.as_s?) || ""
    @decorate_chain = dec.try(&.["chain"]?).try(&.as_a.map(&.as_s)) || [] of String
    @bind_rows = dec.try(&.["bind_rows"]?).try(&.as_a.map(&.as_s)) || [] of String
    @bind_selected = dec.try(&.["bind_selected"]?).try(&.as_i) || -1
    @bind_preview = dec.try(&.["bind_preview"]?).try(&.as_s?) || ""
    @bind_hints = dec.try(&.["bind_hints"]?).try(&.as_i) || 0
    @bind_reach = dec.try(&.["bind_reach"]?).try(&.as_s?) || "none"
    @bindings = dec.try(&.["bindings"]?).try(&.as_h.transform_values(&.as_s)) || {} of String => String
    @grounds = dec.try(&.["grounds"]?).try(&.as_a.map(&.as_s)) || [] of String
    @bind_paints = dec.try(&.["bind_paints"]?).try(&.as_s?)
    @text_adapt = dec.try(&.["text_adapt"]?).try { |v| v.raw.nil? ? nil : v.as_f }
    @adapted = dec.try(&.["adapted"]?).try(&.as_a.map(&.as_s)) || [] of String
    se = dec.try(&.["shader_editor"]?).try { |v| v.raw.nil? ? nil : v }
    @shader_editor_name = se.try(&.["name"]?).try(&.as_s?) || ""
    @shader_compiled = se.try(&.["compiled"]?).try(&.as_s?) || "closed"
    @shader_marked = se.try(&.["marked"]?).try(&.as_a.map(&.as_i)) || [] of Int32
    @shader_dirty = se.try(&.["dirty"]?).try(&.as_bool?) || false
    @shader_log = se.try(&.["log"]?).try(&.as_a.map(&.as_s)) || [] of String
    @annotations = j["annotations"]?.try(&.as_a.map(&.as_s)) || [] of String
    @annotations_toggle = j["annotations_toggle"]?.try(&.as_s) || ""
    @body_scroll = j["body_scroll"]?.try(&.as_i) || -1
    @task_counts = j["task_counts"]?.try(&.as_s) || ""
    @completed_tasks = j["completed_tasks"]?.try(&.as_s) || ""
    @todo_labels = j["todo_labels"]?.try(&.as_a.map(&.as_s)) || [] of String
    todo_tags = j["todo_tags"]?
    @todo_project = todo_tags.try(&.["project"].as_s) || ""
    @todo_context = todo_tags.try(&.["context"].as_s) || ""
    @todo_pairs = todo_tags.try(&.["pairs"]?.try(&.as_s)) || ""
    @todo_tag_panel = todo_tags.try(&.["panel"].as_s) || ""
    @todo_pairs_panel = todo_tags.try(&.["pairs_panel"]?.try(&.as_s)) || ""
    @todo_ike = todo_tags.try(&.["ike"]?.try(&.as_s)) || ""
    @menu = j["menu"]?.try(&.as_a.map(&.as_s)) || [] of String
    @tree_filter = j["tree_filter"]?.try(&.as_s) || ""
    @menu_chords = j["menu_chords"]?.try(&.as_a.map(&.as_s)) || [] of String
    @menu_notes = j["menu_notes"]?.try(&.as_a.map(&.as_s)) || [] of String
    @notices = j["notices"]?.try(&.as_a.map(&.as_s)) || [] of String
    @menu_highlight = j["menu_highlight"]?.try(&.as_s) || ""
    @popup_highlight = j["popup_highlight"]?.try(&.as_s) || ""
    @context_menu_highlight = j["context_menu_highlight"]?.try(&.as_s) || ""
    @context_submenu = j["context_submenu"]?.try(&.as_a.map(&.as_s)) || [] of String
    @context_menu = j["context_menu"]?.try(&.as_a.map(&.as_s)) || [] of String
    @menu_overflow = j["menu_overflow"]?.try(&.as_a.map(&.as_s)) || [] of String
    hint = j["browse_hint"]?
    @hint_full = hint.try(&.["full"].as_s) || ""
    @hint_lines = hint.try(&.["lines"].as_a.map(&.as_s)) || [] of String
    @hint_bbox = hint.try(&.["bbox"].as_a.map(&.as_i)) || [] of Int32
    serve_intro = j["serve_intro"]?
    @serve_intro_full = serve_intro.try(&.["full"].as_s) || ""
    @serve_intro_lines = serve_intro.try(&.["lines"].as_a.map(&.as_s)) || [] of String
    @serve_words = j["serve_words"]?.try(&.as_s?) || ""
    @serve_sign_line = j["serve_sign_line"]?.try(&.as_s?) || ""
    @serve_sign_button = j["serve_sign_button"]?.try(&.as_s?) || ""
    @serve_code = j["serve_code"]?.try(&.as_s?) || ""
    @serve_code_button = j["serve_code_button"]?.try(&.as_s?) || ""
    @serve_asked = j["serve_asked"]?.try(&.as_s?) || ""
    @code_uses = j["code_uses"]?.try(&.as_a?).try(&.map(&.as_s))
    held = j["held_forks"]?
    @held_forks_rows = held.try(&.["rows"]?.try(&.as_a.map(&.as_s))) || [] of String
    @held_forks_confirm = held.try(&.["confirm"]?.try(&.as_s?)) || ""
    preview = j["merge_preview"]?
    @merge_preview_source = preview.try(&.["source"].as_s?) || ""
    @merge_preview_notes = preview.try(&.["notes"].as_i) || 0
    @merge_preview_blocks = preview.try(&.["blocks"].as_i) || 0
    @merge_preview_conflicts = preview.try(&.["conflicts"].as_i) || 0
    @merge_preview_declined = preview.try(&.["declined"]?.try(&.as_i)) || 0
    @merge_preview_base = preview.try(&.["base"].as_s) || ""
    @merge_preview_title = preview.try(&.["title"]?.try(&.as_s)) || ""
    @merge_preview_fork = preview.try(&.["fork"]?.try(&.as_s)) || ""
    @merge_preview_outside = preview.try(&.["outside"]?.try(&.as_s)) || ""
    @merge_preview_linked = preview.try(&.["linked"]?.try(&.as_s)) || ""
    @merge_preview_attachments = preview.try(&.["attachments"]?.try(&.as_s)) || ""
    @merge_preview_settings = preview.try(&.["settings"]?.try(&.as_s)) || ""
    @merge_preview_identity = preview.try(&.["identity"]?.try(&.as_s)) || ""
    @merge_preview_trust = preview.try(&.["trust"]?.try(&.as_s)) || ""
    @merge_preview_trusted = preview.try(&.["trusted"]?.try(&.as_s)) || ""
    @merge_preview_decoration = preview.try(&.["decoration"]?.try(&.as_a.map(&.as_s).join(" | "))) || ""
    @merge_preview_lines = preview.try(&.["lines"]?.try(&.as_a.map(&.as_s))) || [] of String
    @merge_preview_shown = preview.try(&.["shown"]?.try(&.as_a.map(&.as_s))) || [] of String
    @merge_preview_count = preview.try(&.["count"]?.try(&.as_a.map(&.as_s))) || [] of String
    @import_stop = j["import_stop"]?.try(&.as_h.transform_values(&.as_s)) || {} of String => String
    find = j["find"]?
    @find_query = find.try(&.["query"].as_s) || ""
    @find_scope = find.try(&.["scope"].as_s) || "all"
    @find_results = find.try(&.["results"].as_i) || 0
    @find_missing = find.try(&.["missing"]?).try(&.as_s?)
    @find_notice = find.try(&.["notice"]?).try(&.as_s?)
    nf = j["note_find"]?
    @note_find_open = nf.try(&.["open"].as_bool) || false
    @note_find_query = nf.try(&.["query"].as_s) || ""
    @note_find_label = nf.try(&.["label"].as_s) || ""
    @note_find_bands = nf.try(&.["bands"].as_i) || 0
    @note_find_case_sensitive = nf.try(&.["case_sensitive"]?).try(&.as_bool?) || false
    @note_find_current_band = nf.try(&.["current_band"]?).try(&.as_a?).try(&.map(&.as_i))
    # Absent in every manifest written before #149, which read as "no
    # queue" -- which is what those frames meant.
    conflicts = j["conflicts"]?
    @conflicts_queued = conflicts.try(&.["queued"].as_i) || 0
    @conflict_index = conflicts.try(&.["index"].as_i) || -1
    @conflict_note = conflicts.try(&.["note"]?.try(&.as_s)) || ""
    @conflict_scalar = conflicts.try(&.["scalar"]?.try(&.as_bool)) || false
    @conflict_attachment = conflicts.try(&.["attachment"]?.try(&.as_s)) || ""
    @conflict_take_theirs = conflicts.try(&.["take_theirs"]?.try(&.as_bool)) != false
    @conflict_base = conflicts.try(&.["base"]?.try(&.as_s)) || ""
    @conflict_mine = conflicts.try(&.["mine"]?.try(&.as_s)) || ""
    @conflict_theirs = conflicts.try(&.["theirs"]?.try(&.as_s)) || ""
    @conflict_name_choice = conflicts.try(&.["name_choice"]?.try(&.as_s)) || ""
    @conflict_answers = conflicts.try(&.["answers"]?.try(&.as_s)) || ""
    @conflict_subject = conflicts.try(&.["subject"]?.try(&.as_s)) || ""
    @conflict_title = conflicts.try(&.["title"]?.try(&.as_s)) || ""
    @conflict_cell_note = conflicts.try(&.["cell_note"]?.try(&.as_s)) || ""
    @conflict_columns_differ = conflicts.try(&.["columns_differ"]?.try(&.as_s)) || ""
    @conflict_settled =
      conflicts.try(&.["settled"]?.try(&.as_a.map(&.as_s).join(", "))) || ""
    # Absent unless the row on screen refused a resolution (#378), which
    # is every frame recorded before it existed -- so this reads as "no
    # refusal" for all of them and the invariant below stays off.
    @conflict_refusal = conflicts.try(&.["refusal"]?.try(&.as_s)) || ""
    @conflict_refusal_lines =
      conflicts.try(&.["refusal_lines"]?.try(&.as_a.map(&.as_s))) || [] of String
    # Absent in every manifest written before #338, which read as "no
    # marked lines" -- which is what those frames meant, and what makes
    # this addition invisible to the 265 goldens already recorded.
    write_conflicts = j["write_conflicts"]?
    @write_conflicts_queued = write_conflicts.try(&.["queued"].as_i) || 0
    @write_conflicts_marked = write_conflicts.try(&.["marked"].as_i) || 0
    @write_conflict_chip = write_conflicts.try(&.["chip"]?.try(&.as_s)) || ""
    @write_conflict_notice = write_conflicts.try(&.["notice"]?.try(&.as_s)) || ""
    @write_conflict_notice_position = write_conflicts.try(&.["notice_position"]?.try(&.as_s)) || ""
    @write_conflict_card = write_conflicts.try(&.["card"]?.try(&.as_bool)) || false
    @write_conflict_card_rows = write_conflicts.try(&.["card_rows"]?.try(&.as_a.map(&.as_s))) || [] of String
    @write_conflict_choices = write_conflicts.try(&.["choices"]?.try(&.as_a.map(&.as_s))) || [] of String
    # Defaulted on `write_conflicts`' terms: written by the same method,
    # so every manifest this build writes carries it, and "absent" can
    # only mean a manifest from before plan 185 S2a, which drew none.
    remarks = j["remarks"]?
    @remarked_lines = remarks.try(&.["lines"].as_i) || 0
    @remarks_marked = remarks.try(&.["marked"].as_i) || 0
    @remark_hover_row = remarks.try(&.["hover_row"].as_i) || -1
    @remark_plus = remarks.try(&.["plus"].as_bool) || false
    @remark_count = remarks.try(&.["count"].as_i) || 0
    # Defaulted on `remarks`' terms: absent only in a manifest from before
    # plan 409 slice 4, which drew none of it.
    seen = j["seen"]?
    @seen_on = seen.try(&.["on"].as_bool) || false
    @seen_changes = seen.try(&.["changes"].as_i) || 0
    @seen_view = seen.try(&.["view"].as_bool) || false
    @unseen_titles = seen.try(&.["unseen"].as_a.map(&.as_s)) || [] of String
    @bell = j["bell"]?.try do |b|
      {changed: b["tracking"].as_bool ? b["changed"].as_i : nil, open: b["open"].as_i,
       popup: b["popup"].as_bool, tab: b["tab"].as_s, rows: b["rows"].as_a.map(&.as_s),
       # REVIEW 1522: absent only from a manifest before the Remarks tab.
       remarks: b["remarks"]?.try(&.as_i) || 0}
    end
    @cleared = j["cleared"]?.try(&.as_s?)
    @to_accept_page = j["to_accept_page"]?.try do |p|
      words = {} of String => String
      %w[said banner put_off also accepts button].each { |name| words[name] = p[name].as_s }
      {open: p["open"].as_bool, rows: p["rows"].as_a.map(&.as_s), text: p["text"].as_a.map(&.as_s), words: words}
    end
    @updates = j["updates"]?.try do |u|
      {open: u["open"].as_bool, window: u["window"].as_s, filter: u["filter"].as_bool,
       strip: u["strip"].as_bool, back: u["back"].as_bool, wrapped: u["wrapped"].as_bool,
       rows: u["rows"].as_a.map(&.as_s),
       # REVIEW 1522 S3: absent only from a manifest before the remarks chip.
       remarks_filter: u["remarks_filter"]?.try(&.as_bool) || false,
       # Plan 369 slice 4: absent only from a manifest before sort by who.
       sort: u["sort"]?.try(&.as_s) || "time",
       who: u["who"]?.try(&.as_a.map(&.as_s)) || [] of String,
       groups: u["groups"]?.try(&.as_a.map(&.as_s)) || [] of String}
    end
    @remark_cards = remarks.try(&.["cards"]?.try(&.as_a.map { |c| {c["row"].as_i, c["remarks"].as_i, c["rows"].as_i} })) || [] of {Int32, Int32, Int32}
    # **Required, not defaulted**, for the reason `body_links`' `dangling`
    # is (#97). `j["body_link_cursor"]?.try(&.as_bool?) || false` makes a
    # manifest that never emitted the field indistinguishable from a frame
    # offering no hand -- and EVERY scenario asserting this rule asserts
    # `false`, so the collapsed case is the one they all sit in. The field
    # is emitted unconditionally (`app_manifest.cr`), so its absence is a
    # schema problem and should say so.
    @body_link_cursor = j["body_link_cursor"].as_bool
    versions = write_conflicts.try(&.["versions"]?.try(&.as_a)) || [] of JSON::Any
    @write_conflict_versions = versions.map do |v|
      "#{v["n"].as_i} #{v["origin"].as_s} #{v["theirs"].as_s}"
    end
    # One value rather than one per row: `mine` is `blocks.text` read
    # through the JOIN, so every row of a line reports the same string
    # by construction, and a rule per row would be asserting that a
    # SELECT returned the same column twice.
    @write_conflict_mine = versions.first?.try(&.["mine"].as_s) || ""
    tasks = j["tasks"]?
    @tasks_filter = tasks.try(&.["filter"].as_s) || "all"
    @tasks_count = tasks.try(&.["count"].as_i) || 0
    @tasks_tags = tasks.try(&.["tags"].as_a.map(&.as_s)) || [] of String
    search = j["search"]?
    @search_open = search.try(&.["open"].as_bool) || false
    @search_transient = search.try(&.["transient"]?.try(&.as_bool)) || false
    # The manifest field is `terms` (every chip: tags, pairs and
    # priorities); the directive that reads it is still `search_tags`.
    # The name lags the contents deliberately -- see `app_manifest.cr`
    # -- and is safe to defer because the comparison is over the whole
    # list, so a rule cannot pass while ignoring a pair.
    @search_tags = search.try(&.["terms"]?.try(&.as_a.map(&.as_s))) || [] of String
    @search_filter_open = search.try(&.["filter_open"]?.try(&.as_bool)) || false
    @search_filter_text = search.try(&.["filter_text"]?.try(&.as_s)) || ""
    @search_picker = search.try(&.["picker"]?.try(&.as_a.map(&.as_s))) || [] of String
    @search_picker_selected = search.try(&.["picker_selected"]?.try(&.as_i)) || 0
    @search_focus = search.try(&.["focus"].as_s) || ""
    @search_text = search.try(&.["text"].as_s) || ""
    @search_query = search.try(&.["query"].as_s) || ""
    @search_kinds = search.try(&.["kinds"].as_a.map(&.as_s)) || [] of String
    @search_match = search.try(&.["match"].as_s) || ""
    @search_case = search.try(&.["case"]?.try(&.as_bool)) || false
    @search_archived = search.try(&.["archived"]?.try(&.as_bool)) || false
    @search_groups = search.try(&.["groups"]?.try(&.as_a.map(&.as_s))) || [] of String
    @search_lines = search.try(&.["lines"].as_s) || ""
    @search_scope = search.try(&.["scope"].as_a.map(&.as_s)) || [] of String
    @search_status = search.try(&.["status"].as_s) || ""
    @search_views = search.try(&.["views"].as_a.map(&.as_s)) || [] of String
    dictionary = j["dictionary"]?
    @dictionary_words = dictionary.try(&.["words"].as_a.map(&.as_s)) || [] of String
    @dictionary_armed = dictionary.try(&.["armed"].as_s) || ""
    @archive_armed = j["archive_armed"]?.try(&.as_s) || ""
    @delete_armed = j["delete_armed"]?.try(&.as_s) || ""
    picker = j["link_picker"]?
    @link_picker_open = picker.try(&.["open"].as_bool) || false
    @link_picker_query = picker.try(&.["query"].as_s) || ""
    @link_picker_selected = picker.try(&.["selected"].as_i) || 0
    @link_picker_rows = picker.try(&.["rows"].as_a.map(&.as_s)) || [] of String
    @link_picker_archived = picker.try(&.["archived"].as_a.map(&.as_i)) || [] of Int32
    recipe = j["recipe"]?
    @recipe_lint = recipe.try(&.["lint"].as_a.map(&.as_s)) || [] of String
    @recipe_reason_rows = recipe.try(&.["reason_rows"].as_i) || 0
    @recipe_fix_buttons = recipe.try(&.["fix_buttons"]?.try(&.as_a.map(&.as_i))) || [] of Int32
    complete = recipe.try(&.["complete"]?)
    @recipe_complete_open = complete.try(&.["open"].as_bool) || false
    @recipe_complete_stage = complete.try(&.["stage"].as_s) || ""
    @recipe_complete_rows = complete.try(&.["rows"].as_a.map(&.as_s)) || [] of String
    @recipe_complete_doc = complete.try(&.["doc"].as_a.map(&.as_s)) || [] of String
    @recipe_complete_footer = complete.try(&.["footer"].as_s) || ""
    hover = recipe.try(&.["hover"]?)
    @recipe_hover_row = hover.try(&.["row"].as_i) || -1
    @recipe_hover_lines = hover.try(&.["lines"].as_a.map(&.as_s)) || [] of String
    @recipe_hover_line_row = hover.try(&.["line_row"]?.try(&.as_i)) || -1
    @recipe_hover_below_row = hover.try(&.["below_row"]?.try(&.as_i)) || -1
    names = recipe.try(&.["names"]?)
    @recipe_name_lit = names.try(&.["lit"].as_a.map(&.as_s)) || [] of String
    @recipe_name_lines = names.try(&.["card"].as_a.map(&.as_s)) || [] of String
    kbj = j["key_bindings"]?
    kb_mode = kbj.try(&.["selected_mode"].as_s) || ""
    kb_actions = kbj.try(&.["selected"].as_s) || ""
    @kb_selected = kb_actions.empty? ? "" : "#{kb_mode} #{kb_actions}"
    runj = recipe.try(&.["run"]?)
    @recipe_run_bar = runj.try(&.["bar"].as_s) || ""
    @recipe_run_panel = runj.try(&.["panel"].as_s) || "none"
    @recipe_run_status = runj.try(&.["status"].as_s) || ""
    @recipe_run_marks = runj.try(&.["marks"].as_s) || ""
    @recipe_run_steps = runj.try(&.["steps"].as_a.map(&.as_s)) || [] of String
    @recipe_run_lines = (runj.try(&.["detail"].as_a.map(&.as_s)) || [] of String) +
                        (runj.try(&.["preview"].as_a.map(&.as_s)) || [] of String) +
                        (runj.try(&.["accept"]?.try(&.as_a.map(&.as_s))) || [] of String) +
                        (runj.try(&.["schedule"]?.try(&.as_a.map(&.as_s))) || [] of String) +
                        (runj.try(&.["examples"]?.try(&.as_a.map(&.as_s))) || [] of String) +
                        (runj.try(&.["example_note"]?.try(&.as_a.map(&.as_s))) || [] of String)
    browser = j["file_browser"]?
    @file_browser_open = browser.try(&.["open"].as_bool) || false
    @file_browser_selected = browser.try(&.["selected"].as_s) || ""
    @file_browser_links = browser.try(&.["links"]?.try(&.as_s)) || ""
    @file_browser_focus = browser.try(&.["focus"]?.try(&.as_s)) || ""
    @file_browser_base_url = browser.try(&.["base_url"]?.try(&.as_s)) || ""
    @file_browser_links_hint = browser.try(&.["links_hint"]?.try(&.as_s)) || ""
    @file_browser_rows = browser.try(&.["rows"].as_a.map(&.as_s)) || [] of String
    @file_browser_path = browser.try(&.["path"]?.try(&.as_s)) || ""
    @body_links = j["body_links"]?.try(&.as_a.map { |l|
      BodyLink.new(target: l["target"].as_s, bbox: l["bbox"].as_a.map(&.as_i),
        # **Required, not defaulted.** `l["dangling"]? || false` would
        # make a manifest that never emitted the field indistinguishable
        # from a frame whose links all resolve -- both give an empty
        # list, and the rule below would fail identically for "the field
        # is gone" and "nothing is dangling". Those are different
        # failures. The field is emitted unconditionally for every link
        # in every format, so its absence is a schema problem and should
        # say so (#97).
        dangling: l["dangling"].as_bool)
    }) || [] of BodyLink
    @body_verbs = j["body_verbs"]?.try(&.as_a.map { |l|
      BodyLink.new(target: l["target"].as_s, bbox: l["bbox"].as_a.map(&.as_i))
    }) || [] of BodyLink
    # Required for the reason `body_links`' `dangling` is: an absent
    # field and an empty list are different failures.
    @body_card_links = j["body_card_links"]?.try(&.as_a.map { |l|
      CardLink.new(target: l["target"].as_s, dangling: l["dangling"].as_bool)
    }) || [] of CardLink
    @citation_markers = j["citation_markers"]?.try(&.as_a.map { |m|
      CitationMarker.new(number: m["number"].as_i, dangling: m["dangling"].as_bool)
    }) || [] of CitationMarker
    @body_images = j["body_images"]?.try(&.as_a.map { |i|
      BodyImage.new(name: i["name"].as_s, state: i["state"].as_s,
        bbox: i["bbox"].as_a.map(&.as_i))
    }) || [] of BodyImage
    @body_actions = j["body_actions"]?.try(&.as_a.map(&.as_s)) || [] of String
    @body_chips = j["body_chips"]?.try(&.as_a.map { |c|
      BodyChip.new(name: c["name"].as_s, state: c["state"].as_s)
    }) || [] of BodyChip
    @body_selection = j["body_selection"]?.try(&.as_a.map(&.as_a.map(&.as_i))) || [] of Array(Int32)
    @read_caret_after = j["read_caret_after"]?.try(&.as_s?)
    @read_kept_after = j["read_kept_after"]?.try(&.as_s?)
    @read_kept_at = j["read_kept_at"]?.try(&.as_a?).try { |a| {a[0].as_i, a[1].as_i} }
    @read_selection_text = j["read_selection_text"]?.try(&.as_s) || ""
    @body_caret_after = j["body_caret_after"]?.try(&.as_s?)
    @read_focus = j["read_focus"]?.try(&.as_bool) || false
    @read_only = j["read_only"]?.try(&.as_bool) || false
    @read_only_message = j["read_only_message"]?.try(&.as_s?)
    theme = j["theme"]?
    @theme_id = theme.try(&.["id"].as_s) || ""
    @theme_slots = theme.try(&.["slots"].as_a.map(&.as_s)) || [] of String
    @theme_slot = theme.try(&.["slot"].as_i) || -1
    @theme_hex = theme.try(&.["hex"].as_s) || ""
    @theme_burl01 = theme.try(&.["burl01"]?).try(&.as_s?) || ""
    @theme_chrome_dark = theme.try(&.["chrome_dark"]?).try(&.as_s?) || ""
    @theme_inks = theme.try(&.["inks"]?).try(&.as_a?).try(&.map(&.as_s)) || [] of String
    @forced_repaints = j["animation"]?.try(&.["forced_repaints"]?).try(&.as_i64?) || -1_i64
    @stamps = j["stamps"]?.try(&.as_a?).try(&.map(&.as_s))
    @stamp_shader_asks = j["stamp_shader_asks"]?.try(&.as_a?).try(&.map(&.as_s))
    @stamp_plays = j["stamp_plays"]?.try(&.as_a?).try(&.map(&.as_s))
    @stamp_hover = j["stamp_hover"]?.try(&.as_s?)
    @stamp_ghost = j["stamp_ghost"]?.try(&.as_s?)
    @stamp_panel_present = !j["stamp_panel"]?.nil?
    @stamp_panel = j["stamp_panel"]?.try(&.as_h?)
    @settings = {} of String => String
    j["settings"]?.try(&.as_h.each { |k, v| @settings[k] = v.raw.to_s })
    @settings_pinned = {} of String => String
    @settings_pinned_present = !j["settings_pinned"]?.nil?
    j["settings_pinned"]?.try(&.as_h.each { |k, v| @settings_pinned[k] = v.raw.to_s })
    scroll = j["settings_scroll"]?
    @settings_scroll = [
      scroll.try(&.["offset"].as_i) || 0,
      scroll.try(&.["visible"].as_i) || 0,
      scroll.try(&.["total"].as_i) || 0,
    ]
    serve = j["serve_scroll"]?
    @serve_scroll = [
      serve.try(&.["offset"].as_i) || 0,
      serve.try(&.["visible"].as_i) || 0,
      serve.try(&.["total"].as_i) || 0,
    ]
    if focus = j["serve_focus"]?
      @serve_focus = {focus["field_y"].as_i?, focus["field_h"].as_i, focus["band_top"].as_i, focus["band_h"].as_i}
    end
    @discovery = j["discovery"]?
    @send = j["send"]?
    @rename_text = j["rename_text"]?.try(&.as_s) || ""
    @rename_select_all = j["rename_select_all"]?.try(&.as_bool) || false
    text_field = j["text_field"]?
    @field_text = text_field.try(&.["text"].as_s) || ""
    @field_caret = text_field.try(&.["caret"].as_i) || -1
    @field_anchor = text_field.try(&.["anchor"].as_i) || -1
    settings_row = j["shaders"]?.try(&.["settings_row"]?)
    @settings_shader_message = settings_row.try(&.["message"].as_s) || ""
    @settings_shader_button = settings_row.try(&.["button"]?).try(&.["label"].as_s) || "none"
    @settings_shader_warning = settings_row.try(&.["warning"]?).try(&.as_s) || ""
    shaders_obj = j["shaders"]?
    @shader_offer_message = shaders_obj.try(&.["offer_message"]?).try(&.as_s) || ""
    @shader_states = (shaders_obj.try(&.["states"]?).try(&.as_h) || {} of String => JSON::Any).map { |k, v| "#{k}:#{v.as_s}" }.join(" ")
    @settings_menu = (j["settings_menu"]?.try(&.as_a) || [] of JSON::Any).map do |e|
      "#{e["label"].as_s}=#{e["action"].as_s}"
    end
    tracing = j["tracing"]?
    @tracing_enabled = tracing.try(&.["enabled"].as_bool) || false
    @tracing_endpoint = tracing.try(&.["endpoint"].as_s) || ""
    @tracing_ca_file = tracing.try(&.["ca_file"].as_s) || ""
    @tracing_state = tracing.try(&.["state"].as_s) || "none"
    # `["status"]?` rather than `["status"]`: the key is deliberately
    # absent outside `Mode::Tracing` (`#manifest_tracing` says why), and
    # "present and null" is not the case here -- it is simply not
    # written. The whole object is read tolerantly too, so a manifest
    # recorded before this field existed reads as an all-off default
    # rather than raising, exactly as `settings_row` above does.
    @tracing_status = tracing.try(&.["status"]?).try(&.as_s) || ""
    @tracing_focus = tracing.try(&.["focus"]?).try(&.as_s) || ""
    @identity = (j["identity"]?.try(&.as_h) || {} of String => JSON::Any).transform_values(&.as_s)
    @layout_regions = j["layout_regions"]?.try(&.as_i?)
    @regions = j["regions"].as_a.map do |r|
      Region.new(name: r["name"].as_s, bbox: r["bbox"].as_a.map(&.as_i))
    end
    # `.as_h?` rather than a nil check on the field: it is emitted as
    # JSON `null` on every frame with no panel up, which is most of
    # them, so "present and null" is the common case and not an error.
    @overlay = j["overlay"]?.try(&.as_h?).try do |o|
      Overlay.new(name: o["name"].as_s, bbox: o["bbox"].as_a.map(&.as_i))
    end
    @launch_requests = j["launch_requests"]?.try(&.as_a?).try(&.map(&.as_s)) || [] of String
    @tree_tooltip = j["tree_tooltip"]?.try(&.as_h?).try do |t|
      TreeTooltipInfo.new(row: t["row"].as_i, title: t["title"].as_s,
        lines: t["lines"].as_a.map(&.as_s), bbox: t["bbox"].as_a.map(&.as_i))
    end
    @bad_dates = j["bad_dates"]?.try(&.as_a.map(&.as_s)) || [] of String
    @bad_date_box = j["bad_date_box"]?.try(&.as_s?)
    @author_card = j["author_card"]?.try(&.as_h?).try do |c|
      AuthorCardInfo.new(tone: c["tone"].as_s, lines: c["lines"].as_a.map(&.as_s),
        bbox: c["bbox"].as_a.map(&.as_i),
        rows: (c["rows"]?.try(&.as_a?) || [] of JSON::Any).map { |r| {r["text"].as_s, r["x"].as_i, r["w"].as_i} },
        detail_tone: c["detail_tone"]?.try(&.as_s?))
    end
    @rows = j["rows"].as_a.map do |r|
      Row.new(
        index: r["index"].as_i,
        depth: r["depth"].as_i,
        marker: r["marker"].as_s,
        title: r["title"].as_s,
        text: r["text"].as_s,
        selected: r["selected"].as_bool,
        rendered_as: r["rendered_as"].as_s,
        text_bbox: r["text_bbox"].as_a.map(&.as_i),
        band_bbox: r["band_bbox"].as_a.map(&.as_i),
        # Absent for a row with no marker; the manifest omits the key
        # rather than writing a null or a zero rect.
        slot_bbox: r["slot_bbox"]?.try(&.as_a.map(&.as_i)),
        # Defaulted rather than required, so a manifest written by a
        # burl older than #123 still parses -- the same tolerance every
        # other optional key here gets.
        icon: r["icon"]?.try(&.as_s) || "",
        # Defaulted for the same reason `icon` is: a manifest written by
        # a burl older than #122 has no such key, and the chevron is what
        # such a burl always drew.
        slot_paint: r["slot_paint"]?.try(&.as_s) || "marker",
        # Absent for every row that is not a section; the manifest omits
        # the key rather than writing a null or a zero, exactly as it
        # does for `slot_bbox`. `nil` here is what lets a `count`
        # expectation fail by name instead of comparing against a number
        # nobody wrote.
        section_count: r["section_count"]?.try(&.as_i),
        note_id: r["note_id"]?.try(&.as_h?).try do |n|
          NoteIdInfo.new(text: n["text"].as_s, bbox: n["bbox"].as_a.map(&.as_i),
            ink: n["ink"].as_s, clip_x: n["clip_x"].as_i)
        end,
        note_id_reported: r.as_h.has_key?("note_id"))
    end
  end

  def row(index : Int32) : Row?
    @rows.find { |r| r.index == index }
  end
end

class Rules
  getter failures = [] of String
  getter checked = 0

  # The WCAG contrast ratio between two sRGB colours, as `guard.py`
  # (REVIEW 2047) and `TextAdapt` compute it.
  def self.contrast(a : RGB, b : RGB) : Float64
    la = luminance(a)
    lb = luminance(b)
    (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
  end

  # The same ratio between two luminances in linear light.
  def self.luminance_contrast(a : Float64, b : Float64) : Float64
    (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
  end

  def self.luminance(c : RGB) : Float64
    lin = ->(v : UInt8) do
      s = v / 255.0
      s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
    end
    0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)
  end

  # How many `region <name>` lines the expectations file stated, per
  # name, so `#region_counts` can require one line per rectangle.
  @region_lines = {} of String => Int32

  # The `covered_by_design <name> <panel> <count>` lines, with where each
  # was written, for `#coverings`.
  @covered_by_design = [] of {String, String, Int32, String}

  def initialize(@manifest : Manifest, @frame : Frame)
  end

  def check(description : String, &block : -> Bool)
    @checked += 1
    ok = begin
      block.call
    rescue ex
      @failures << "#{description} (raised: #{ex.message})"
      return
    end
    @failures << description unless ok
  end

  # The background a row's text sits on, which is the selection colour
  # for the selected row -- except a dragged row, which stays selected
  # throughout the drag (see `App#handle_tree_mouse`) but is drawn with
  # an outline instead of a filled band, so its text still sits on the
  # ordinary page background. Getting this wrong would make "is anything
  # drawn here" report the highlight itself as ink.
  private def row_background(row : Row) : RGB
    return @manifest.background if row.rendered_as == "drag_outline"
    # A lifted row (Open 365) is a page-coloured card, not a band.
    return @manifest.background if row.rendered_as == "lifted"
    row.selected ? @manifest.tree_highlight : @manifest.background
  end

  # Invariants that hold for every scenario, so they never have to be
  # restated in an expectations file. These are the rules that catch the
  # failures a structural check cannot see.
  def invariants
    m = @manifest
    f = @frame

    check "frame is #{m.window_w}x#{m.window_h} (got #{f.width}x#{f.height})" do
      f.width == m.window_w && f.height == m.window_h
    end

    # A frame with no rows is the empty state -- a database with no
    # notes in it, which draws a placeholder in each pane instead
    # (`app_empty_state.cr`) -- or find-as-you-type with no results yet
    # (an unasked or unmatched query, which replaces the outline
    # column's contents with the search UI, not a blank one) -- or a
    # tree that failed to draw, and none of those may be allowed to
    # look alike.
    #
    # The two "legitimately no rows" cases can never both be true for
    # one frame: `App#draw`/`#write_manifest` only consider the empty
    # state at all outside `Mode::Find` (see their own notes), so a
    # frame is never asked to be both an empty database screen and an
    # open find panel at once. Each is checked on its own condition
    # below rather than as an `if`/`elsif` pair, which is what that
    # independence actually looks like in code.
    empty_state = m.regions.find { |r| r.name == "empty_state" }
    # The modes that *replace* the outline column's contents rather than
    # floating over them: find-as-you-type, the top-level task list
    # (#180) and, since #252, the personal dictionary's word list. All
    # three legitimately have nothing to list -- an unasked query, a file
    # with no todo.txt notes in it, a filter that matches nothing, a
    # dictionary nobody has taught anything -- and all three are the same
    # fact as far as the row rules below are concerned. `App#draw`'s own
    # `if/elsif/else` and `#write_manifest`'s `empty_state` guard are the
    # other two places this one decision is written; all three have to
    # agree or a frame can be asked to be both an empty database screen
    # and an open panel at once.
    find_mode = m.mode == "Find"
    tasks_mode = m.mode == "Tasks"
    dictionary_mode = m.mode == "Dictionary"
    # A tree filter that matches nothing is an answer too (plan 285
    # DESK-TREENAV): the box says so, and the note that was open stays.
    filtered_empty = !m.tree_filter.empty? && m.rows.empty?
    empty_results = (find_mode || tasks_mode || dictionary_mode || filtered_empty) && m.rows.empty?

    # The manifest's own `empty_state` region is what tells the empty
    # state apart from a tree that failed to draw: it is declared on
    # exactly the condition the placeholders are drawn on, so a frame
    # claiming it must have no rows *and* must have really drawn
    # something in both panes.
    if empty_state
      check "a frame declaring an empty state drew no rows (got #{m.rows.size})" do
        m.rows.empty?
      end

      ex, ey, ew, eh = empty_state.bbox
      empty_ratio = f.ink_ratio(ex, ey, ew, eh, m.background)
      check "empty state placeholder has visible content (ink ratio #{empty_ratio.round(4)})" do
        empty_ratio > 0.0
      end

      # And the outline column's own half of it. Measured short of the
      # tree region's right edge on purpose: the pane divider rasterises
      # into that last column (see the "divider" region's own note), so a
      # check over the whole region would score ink for a placeholder
      # that was never drawn.
      if tree = m.regions.find { |r| r.name == "tree" }
        tx, ty, tw, th = tree.bbox
        outline_ratio = f.ink_ratio(tx, ty, {tw - 2, 1}.max, th, m.background)
        check "empty outline column has visible content (ink ratio #{outline_ratio.round(4)})" do
          outline_ratio > 0.0
        end
      end
    end

    # Find-as-you-type replaces the outline column's *contents* while it
    # is up, so in that mode "the rows" are the search results and there
    # legitimately may be none of them: an empty query has not asked
    # anything yet, and a query that matched nothing is an answer. Both
    # are states this feature is expected to sit in, not failures.
    #
    # The plain row-count check below is about a populated outline and
    # so steps aside for either exemption -- but the *claim* it exists to
    # make ("the column is not silently blank") still has to hold for a
    # find frame, so the replacement is stricter about those than the row
    # rules were, not weaker: it goes to the pixels and requires the
    # query field, the chips and the header to have actually reached the
    # framebuffer.
    check "at least one row was drawn" { !m.rows.empty? } unless empty_state || empty_results

    if find_mode && (tree = m.regions.find { |r| r.name == "tree" })
      tx, ty, tw, th = tree.bbox
      find_ratio = f.ink_ratio(tx, ty, tw, th, m.background)
      # The header, a bordered query box the width of the panel, and
      # three chips are a lot more than a blank column, and far more
      # than the ~0.001 a single row of text would score over a region
      # this size. A find frame that drew nothing scores 0.
      check "find panel has visible content (ink ratio #{find_ratio.round(4)})" do
        find_ratio > 0.01
      end
    end

    # The same replacement for #180's task list, and stricter than the
    # row rules for the same reason: the claim "the column is not
    # silently blank" still has to hold for a frame whose list is
    # legitimately empty, so it goes to the pixels.
    #
    # A lower bar than find's 0.01, and measured rather than guessed:
    # find always draws a bordered box the full width of the panel,
    # which is most of that number on its own. The worst case here is a
    # file with no todo.txt notes at all -- one header, one `all` chip,
    # one line of placeholder -- which is real text and nowhere near
    # 1% of a 372x420 column. A frame that drew nothing still scores 0.
    if tasks_mode && (tree = m.regions.find { |r| r.name == "tree" })
      tx, ty, tw, th = tree.bbox
      tasks_ratio = f.ink_ratio(tx, ty, tw, th, m.background)
      check "task list has visible content (ink ratio #{tasks_ratio.round(4)})" do
        tasks_ratio > 0.001
      end
    end

    # And the same replacement again for #252's word list, on the task
    # list's threshold rather than find's for the task list's reason:
    # there is no bordered box here either. The worst case is a
    # dictionary nobody has taught anything -- one header, one hint, one
    # line of placeholder -- which is still real text over a 372x420
    # column, and a frame that drew nothing still scores 0.
    #
    # Worth having even though this panel's empty case is rare: it is
    # the *only* thing standing between "the words were removed" and
    # "the column stopped drawing", which are the same picture and
    # opposite bugs.
    if dictionary_mode && (tree = m.regions.find { |r| r.name == "tree" })
      tx, ty, tw, th = tree.bbox
      dictionary_ratio = f.ink_ratio(tx, ty, tw, th, m.background)
      check "dictionary panel has visible content (ink ratio #{dictionary_ratio.round(4)})" do
        dictionary_ratio > 0.001
      end
    end

    m.rows.each do |row|
      # `"occluded"` is a row the frame drew and a modal panel then
      # covered (the "Open database" browser, the File dropdown, the
      # settings panel -- see `App#modal_overlay_bounds`). It stays in
      # the manifest because it really was drawn, and its *geometry* is
      # still checked below, but every rule about its own pixels now
      # describes the panel's pixels instead: asserting them anyway would
      # be asserting that a modal panel is see-through.
      occluded = row.rendered_as == "occluded"

      # Every local a `check` block in this loop reads is a name this
      # method assigns nowhere else. Under Crystal 1.21.0, a captured
      # block can read the wrong value for a local that is assigned in a
      # block before it is assigned at a shallower depth of the same
      # method: with a bare `ratio`, also assigned for the divider, every
      # row's check read 0.0 while its description printed the true
      # value (plan 283, which keeps the AST walker that finds the shape).
      text_x, text_y, text_w, text_h = row.text_bbox
      row_ratio = f.ink_ratio(text_x, text_y, text_w, text_h, row_background(row))

      unless occluded
        check "row #{row.index} (#{row.title.inspect}) has visible ink" do
          row_ratio > 0.0
        end
      end

      # A fully-inked text box is not text. Catches a solid fill drawn
      # where a label should be, and the tofu case where a missing font
      # rasterises every glyph as a filled box.
      #
      # Skipped for a row being renamed: that row is a text field
      # (`App#draw_rename_field`), which legitimately paints a filled
      # background, and while the title is still fully selected a filled
      # selection block behind the glyphs on top of that -- so the "looks
      # like text" shape does not apply to it. Still skipped now that the
      # field is drawn by hand rather than by raygui, for the same
      # reason, which is about what a text input looks like rather than
      # about who drew it. Applied to a
      # dragged row same as ordinary text -- `row_background` already
      # accounts for it not being filled, so real glyphs on a plain
      # background should measure the same either way.
      # `"archive_armed"` (#538) is included rather than skipped, and
      # that is a decision rather than an oversight. It is a row drawing
      # ordinary glyphs on an ordinary background -- only the string and
      # the ink colour change -- so every reason this check exists still
      # applies to it: a solid fill or a tofu row would be exactly as
      # wrong there as anywhere else, and the row it replaces is one
      # press from archiving a note it was not asked about.
      #
      # Not asked of an unselected row over a ground (plan 1857 G2): the
      # ratio counts pixels unlike one flat background, and a ground is not
      # flat, so every pixel of the box counts and a row of text reads 1.0.
      # A selected row is still asked, because its band is drawn solid over
      # the ground. What the ground does under the rows is held by
      # `same_as_outside_grounds` against the frame without it.
      over_ground = !row.selected && m.grounds.any?(&.starts_with?("tree "))
      if (row.rendered_as == "text" || row.rendered_as == "drag_outline" ||
         row.rendered_as == "archive_armed" || row.rendered_as == "delete_armed" ||
         row.rendered_as == "lifted") && !over_ground
        check "row #{row.index} ink ratio #{row_ratio.round(3)} looks like text, not a solid block" do
          row_ratio < 0.9
        end
      end

      px, py, pw, ph = m.panel
      check "row #{row.index} is inside the panel" do
        text_x >= px && text_y >= py && (text_x + text_w) <= (px + pw) && (text_y + text_h) <= (py + ph)
      end

      # #354, frame 354-2b on note 892: an id is drawn where the manifest
      # says, it ends 6 px inside the tree's visible edge (the title's own
      # left inset, mirrored), and the title is cut 8 px before it. All
      # three are read off the pixels: the manifest derives the id's box
      # and the cut from one float, so comparing its numbers with each
      # other cannot fail. The visible edge is the panel's, or the
      # CONTEXT column's left edge where that column covers the tree
      # (TREEOVERFLOW on plan 285); one column of the inset is left to
      # the id's antialiased last glyph.
      if nid_info = row.note_id
        nid_x, _, nid_w, _ = nid_info.bbox
        nid_clip = nid_info.clip_x
        nid_edge = px + pw
        if nid_context = m.regions.find { |r| r.name == "context" }
          nid_edge = {nid_edge, nid_context.bbox[0]}.min
        end
        check "row #{row.index} id is left of the tree's visible edge (#{nid_x + nid_w} <= #{nid_edge})" do
          nid_x + nid_w <= nid_edge
        end
        if row.rendered_as == "text" || row.rendered_as == "archive_armed" || row.rendered_as == "delete_armed"
          nid_bg = row_background(row)
          nid_ink = f.ink_ratio(nid_x, text_y, nid_w, text_h, nid_bg)
          check "row #{row.index} draws ink in its id's box (ratio #{nid_ink.round(3)})" do
            nid_ink > 0.0
          end
          # Not on a drag's drop parent, whose outline runs to the
          # panel's edge.
          unless m.drag_target.try(&.parent).try(&.row) == row.index
            nid_inset = f.ink_ratio(nid_edge - 5, text_y, 5, text_h, nid_bg)
            check "row #{row.index} has no ink in the 5 px before the tree's visible edge (ratio #{nid_inset.round(3)})" do
              nid_inset == 0.0
            end
          end
          nid_gap = f.ink_ratio(nid_clip, text_y, nid_x - nid_clip, text_h, nid_bg)
          check "row #{row.index} has no ink in the #{nid_x - nid_clip} px before its id (ratio #{nid_gap.round(3)})" do
            nid_gap == 0.0
          end
        end
      end
    end

    # #354: the copy a drag carries draws the dragged row again, moved by
    # the card's offset, and its title must be cut before its id there
    # too. The slot's row reports the id untranslated; the card's
    # top-left is the slot's band moved by that offset.
    if (card = m.drag_copy) &&
       (carried = m.rows.find { |r| r.rendered_as == "drag_outline" }) &&
       (carried_id = carried.note_id)
      card_dx = card[0] - m.panel[0]
      card_dy = card[1] - carried.band_bbox[1]
      card_id_x, card_id_y, card_id_w, card_id_h = carried_id.bbox
      card_ink = f.ink_ratio(card_id_x + card_dx, card_id_y + card_dy, card_id_w, card_id_h, m.background)
      check "the drag copy draws ink in its id's box (ratio #{card_ink.round(3)})" do
        card_ink > 0.0
      end
      card_gap = f.ink_ratio(carried_id.clip_x + card_dx, card_id_y + card_dy,
        card_id_x - carried_id.clip_x, card_id_h, m.background)
      check "the drag copy has no ink in the gap before its id (ratio #{card_gap.round(3)})" do
        card_gap == 0.0
      end
    end

    # Row order on screen must match row order in the model. Catches a
    # layout inversion that leaves every individual row perfectly valid.
    check "rows are drawn top to bottom in index order" do
      ys = m.rows.sort_by(&.index).map { |r| r.text_bbox[1] }
      ys.each_cons(2).all? { |(a, b)| b > a }
    end

    # #508: the drop visual must sit on the row it describes.
    #
    # Built in rather than opt-in, and that is the whole point of it.
    # `#draw_drag_target` computes its `y` from the row index a second
    # time instead of reusing the loop's, so it is a second expression of
    # one placement rule -- and #507 changed the other one and left this
    # behind, which drew the insertion line and the outlined parent a
    # saved-views band above the rows they meant. A rule somebody has to
    # remember to write is a rule the next scenario inherits by not
    # copying it.
    #
    # The comparison is against `band_bbox` out of `@drawn_rows`, which
    # the row loop populated from *its* arithmetic. So this is two
    # independently recorded numbers agreeing, not one number read back.
    # It is also why the check names no pixel: a pinned `line_y 83` would
    # be a third expression of the same rule and the next thing to expire,
    # where "the line is on its row" survives any band height, any row
    # height, and the next thing drawn above the tree.
    #
    # Vacuous on the 386 frames that hold no drag, which is correct and
    # is also why `views-band-drag-hover` asserts the target's *presence*
    # in its own `.rules`: an invariant that can only pass is not a
    # guard, and something has to make this one answerable.
    # A half naming a row the manifest does not hold is a FAILURE, not a
    # skip, with exactly one arm for the case where that is legitimate.
    #
    # `line_row_index` runs to `rows.size` inclusive, because a drop
    # *after* the last row is a real target -- there is no row there to
    # compare against, so that one arm compares against the bottom edge
    # of the last row's band instead. Every other way to reach a missing
    # row is a defect: an index the model got wrong, or a target row
    # scrolled out of view, which `#draw_drag_target` is supposed to skip
    # drawing entirely rather than draw somewhere.
    #
    # Skipping instead would make all three green, and the third is the
    # one that matters: a guard that passes when it cannot find what it
    # was asked to measure is the shape this whole ticket is about.
    #
    # **Known blind spot, written down rather than left to be
    # rediscovered:** both sides of this comparison subtract the same
    # scroll local, so a wrong scroll basis cancels and this invariant
    # could not see it. The `tree-autoscroll-*` scenarios now hold a drag
    # over a scrolled tree, so the rows they assert by title (`row N
    # title`) are what would catch a wrong basis, not this check.
    if dt = m.drag_target
      {"line" => dt.line, "parent" => dt.parent}.each do |name, half|
        next unless half
        if row = m.row(half.row)
          band_y = row.band_bbox[1]
          check "drag target's #{name} is drawn on row #{half.row} " \
                "(y #{half.y}, that row's band starts at #{band_y})" do
            half.y == band_y
          end
        elsif name == "line" && (last = m.rows.max_by?(&.index)) && half.row == last.index + 1
          # A line one past the last DRAWN row: it belongs on the bottom
          # edge of that row's band. That is the end-of-list drop when the
          # whole list is drawn, and, in a tree scrolled down, a drop under
          # the last row in view, whose index is not `rows.size - 1`
          # (plan 285 backlog, burl-navbar, measured on
          # `tree-autoscroll-down`'s first draft: rows 3-37 drawn, line
          # at row 38). `tree-autoscroll-edge` draws that case, and
          # `drop-line-rule-selftest.sh` holds this arm and its neighbours
          # to a fixture of it.
          #
          # Only where the last drawn row really is the last one there is
          # room for (burl-support's break pass): at the end of the list,
          # as before, or with that row's band leaving less than a row
          # before the tree's bottom. A tree that stopped drawing early
          # would otherwise pass with its line under a row mid-pane.
          #
          # The lifted row is drawn during a carry (measured on
          # `tree-autoscroll-edge`: rows 7-41, 35 of them, the lifted row
          # among them and selected), so a line naming its index finds a
          # drawn row above and never reaches this arm.
          last_band_bottom = last.band_bbox[1] + last.band_bbox[3]
          tree_bottom = m.regions.find { |r| r.name == "tree" }.try { |t| t.bbox[1] + t.bbox[3] }
          if half.row == m.rows.size || (tree_bottom && last_band_bottom + last.band_bbox[3] > tree_bottom)
            check "drag target's line is drawn under the last row " \
                  "(y #{half.y}, last row's band ends at #{last_band_bottom})" do
              half.y == last_band_bottom
            end
          else
            check "drag target's line names row #{half.row}, one past the last drawn row, " \
                  "though the tree had room for it (last row's band ends at #{last_band_bottom}, " \
                  "the tree at #{tree_bottom || "?"})" { false }
          end
        else
          check "drag target's #{name} names row #{half.row}, " \
                "which the frame did not draw (#{m.rows.size} row(s))" { false }
        end
      end

      # #139: the drop line starts where a title at its depth starts on a
      # row wearing no icon (Paul's ruling, REVIEW note 892, item 1). That
      # x is the left edge of every row's icon cell at that depth, whether
      # or not the row wears an icon, so each drawn row at the line's
      # depth is a second, independently recorded witness.
      #
      # Vacuous when the frame draws no row at the line's depth. The
      # `drop-line-depth-*` scenarios draw one at every depth they drop
      # at, which is what makes this answerable.
      if (line = dt.line) && (line_x = line.x) && (line_depth = line.depth)
        m.rows.each do |row|
          next unless row.depth == line_depth
          next unless slot = row.slot_bbox
          check "drag target's line starts at x #{line_x}, where row #{row.index}'s " \
                "title would start at depth #{line_depth} (x #{slot[0]})" do
            line_x == slot[0]
          end
        end
      end
    end

    selected = m.rows.select(&.selected)
    # ...unless there is nothing to select. `TreeView#selected` stays 0
    # over an empty projection and `#selected_row` answers nil, which is
    # the whole of "no selection" in this app -- there is no separate
    # nothing-selected state to assert. The empty-state block above has
    # already established that a frame is allowed to have no rows, and
    # an empty find result set is the same fact under a different name:
    # the rule is "a list of rows has exactly one highlighted row", and
    # an empty list is not a list of rows.
    # ...and a tree the wheel has scrolled away from its selection draws
    # the selected row nowhere, which is a legitimate state ("the mouse
    # looks, the arrows choose", `Scrollbar#follow`) and the one the nav
    # tree's keep-my-place rule exists to preserve (plan 285, BUG
    # TREEJUMP). So the rule is: when the manifest's selected row is inside
    # the range of rows the frame drew, exactly one row is highlighted (as it
    # always was); when it is outside the range, NO row may be highlighted,
    # by the manifest's flag and, because the flag is derived from the same
    # index as `selected` and so cannot disagree with it, by the PAINT: no
    # drawn row's band may be filled with the selection colour either. A
    # draw bug that paints the selection band on a stale row passes the
    # manifest and fails the ink.
    #
    # The range, not the set of drawn indices: drawn tree rows are
    # contiguous, so an index inside the range that no row carries is a
    # manifest that disagrees with itself, and it takes the exactly-one arm
    # and fails there.
    #
    # Only for a list of TREE rows. In Find and Dictionary the drawn rows
    # are results, and `m.selected` is still the TREE's selected row
    # (measured: 11 find-* and goto-* scenarios have it at 3 or 4 while their
    # one highlighted row is a result), so "the selected row is not drawn"
    # would say nothing about a result list. Those keep the rule as it was.
    # Tasks is NOT on that list: since #495 the task list draws in the body
    # pane and the tree beside it is the tree (burl-support, reading
    # app_draw.cr), so a Tasks frame with the tree scrolled away is the
    # legitimate state too.
    unless empty_state || empty_results
      results_list = find_mode || dictionary_mode
      indices = m.rows.map(&.index)
      in_range = !indices.empty? && m.selected >= indices.min && m.selected <= indices.max
      if results_list || in_range
        check "exactly one row is selected (got #{selected.size})" { selected.size == 1 }
      else
        check "no row is highlighted while the selection (row #{m.selected}) is scrolled out of view (got #{selected.size})" { selected.size == 0 }
      end
      # The paint, in BOTH arms and for every drawn tree row that is not the
      # selected one: no band may be filled with the selection colour. The
      # manifest's per-row flag comes from the same index as the paint, so
      # "exactly one flagged" cannot disagree with the draw; a second band
      # painted on a stale row (the shape an index that shifted under an
      # edit would take) passes it and fails here (burl-support2, reading
      # this hunk). Occluded rows are behind a panel and lifted ones are a
      # card; neither is a band.
      unless results_list
        m.rows.each do |row|
          next if row.selected || row.rendered_as == "occluded" || row.rendered_as == "lifted"
          x, y, w, h = row.band_bbox
          what = in_range ? "is not the selected row (row #{m.selected})" : "the selection (row #{m.selected}) is scrolled out of view"
          check "row #{row.index} is painted with the selection fill but #{what}" do
            f.most_common(x, y, w, h) != m.tree_highlight
          end
        end
      end
    end

    # Skipped entirely when the selected row is behind a modal panel:
    # what is painted in that band is the panel, and "the selection is
    # visibly the selection" is not a claim a covered row can make.
    if (row = selected.first?) && row.rendered_as != "occluded"
      x, y, w, h = row.band_bbox
      actual = f.most_common(x, y, w, h)
      if row.rendered_as == "text_box"
        # A row being renamed has a text field drawn over the selection
        # band, painting it the field's own fill (`RENAME_FIELD_BG`) or,
        # for a long enough title, mostly the selection block. The band
        # is still unmistakably "the active row", just not our highlight,
        # so assert that it is *some* deliberate colour rather than the
        # page background and leave which one to the title's length.
        #
        # This is the rule that caught `RENAME_FIELD_BG` needing to exist
        # at all: the hand-rolled field's first version filled itself
        # with `BACKGROUND`, which is a row that reads as *less* active
        # than an ordinary selected one, and this check is what said so.
        check "renaming row #{row.index} is visibly active (band is #{actual}, not background)" do
          actual != m.background
        end
      elsif row.rendered_as == "drag_outline"
        # A dragged row is an outline, not a fill (see `row_background`),
        # so its band's *most common* colour is legitimately still the
        # page background -- "some deliberate colour" doesn't apply the
        # way it does to the renamed row's solid text box. What must
        # still hold is that the outline itself reached the framebuffer.
        outline_ratio = f.ink_ratio(x, y, w, h, m.background)
        check "dragged row #{row.index} shows a visible outline (ink ratio #{outline_ratio.round(3)})" do
          outline_ratio > 0.0
        end
      elsif row.rendered_as == "lifted"
        # A lifted row (Open 365) is the selection drawn raised: a card
        # the page colour, over a shadow. Its band is therefore mostly
        # background, like a dragged row's, and what must reach the
        # framebuffer is the shadow in the rows just under the card.
        shadow_ratio = f.ink_ratio(x, y + h, w, 3, m.background)
        check "lifted row #{row.index} casts a visible shadow (ink ratio #{shadow_ratio.round(3)} under it)" do
          shadow_ratio > 0.5
        end
      else
        check "selected row #{row.index} is painted #{m.tree_highlight} (got #{actual})" do
          actual == m.tree_highlight
        end
      end
    end

    # Nothing may be drawn outside the regions the frame declared.
    # Catches overflow, stray draws, and a pane escaping its bounds --
    # and, because a new pane has to declare itself to pass, it catches
    # a pane that was added without telling the manifest about it.
    stray = nil
    (0...f.height).each do |y|
      next if stray
      (0...f.width).each do |x|
        next if m.regions.any?(&.contains?(x, y))
        if f.at(x, y) != m.background
          stray = {x, y}
          break
        end
      end
    end
    names = m.regions.map(&.name).join(", ")
    check "nothing is drawn outside the declared regions (#{names})#{stray ? " -- found ink at #{stray}" : ""}" do
      stray.nil?
    end

    # D4: a body pane that is on screen but renders nothing is the exact
    # failure a structural check cannot see -- the manifest would report
    # a region and a line count regardless of whether a single glyph
    # reached the framebuffer.
    #
    # The pane is no longer an `EditBody`-only thing (selecting a note
    # shows its body read-only), so these are keyed to the declared
    # region, not to the mode. The ink check is conditional on there
    # being something to draw: a note with an empty body legitimately
    # renders an empty pane in `Tree` mode, while in `EditBody` the caret
    # alone is ink even then.
    body = m.regions.find { |r| r.name == "body" }
    check "EditBody mode declares a body region" { !body.nil? } if m.mode == "EditBody"
    if body
      body_x, body_y, body_w, body_h = body.bbox
      body_ratio = f.ink_ratio(body_x, body_y, body_w, body_h, m.background)
      if m.mode == "EditBody" || !m.body_text.empty?
        check "body pane has visible content (ink ratio #{body_ratio.round(4)})" do
          body_ratio > 0.0
        end
      end
      check "body editor reports at least one wrapped line" { m.body_lines > 0 }
    end

    # Ticket #17: a recorded `[[link]]` is a claim that a click there
    # follows something, so the pixels have to back it. Two ways they
    # can fail to: a box outside the pane the pane says it drew in
    # (arithmetic that drifted from the drawing), and a box with
    # nothing in it (a link recorded for text that never reached the
    # framebuffer -- scrolled past, clipped, or drawn in the background
    # colour). Either one makes the whole gesture a lie, and neither is
    # visible to a golden: an unclickable link looks exactly like a
    # clickable one.
    m.body_links.each do |link|
      lx, ly, lw, lh = link.bbox
      if body
        bx, by, bw, bh = body.bbox
        # The origin, not the whole box: a word wider than the pane is
        # left to overflow and is clipped by the scissor rectangle
        # (`app_draw.cr`), so a long link legitimately measures past
        # the right edge. Where it *starts* is still a fact about the
        # layout.
        check "link #{link.target.inspect} starts inside the body region (at #{lx},#{ly})" do
          lx >= bx && ly >= by && lx < bx + bw && ly < by + bh
        end
      end
      # **Skipped when a modal panel covers the link (#474).** This is
      # the row rules' own reasoning one collection over: a covered
      # thing's pixels are the panel's pixels, and asserting ink on them
      # asserts that a modal panel is see-through. A row gets told so by
      # the app -- `rendered_as: "occluded"`, from
      # `App#modal_overlay_bounds` -- and a link is not told anything, so
      # the containment is computed here from the same `overlay` field
      # the footer invariant below already reads.
      #
      # **What this trusts, said out loud.** It trusts the manifest's
      # `overlay` bbox to be where the panel really is. That is the same
      # trust the row rules place in `rendered_as`, and #474 is what
      # happens when it is misplaced: on the broken tree the manifest
      # marked six rows occluded while the frame drew all six *over* the
      # panel, and `rules.cr` believed it and skipped exactly the
      # assertions that would have caught the disagreement. **A check
      # that consults a claim to decide whether to assert inherits that
      # claim's errors.** It is acceptable here for the reason it is
      # acceptable there and no further: the golden is what audits the
      # claim, and this scenario exists so that one exists at all.
      #
      # Containment rather than intersection, deliberately. A link the
      # panel only clips still has ink outside it and should still be
      # asserted; only a link entirely behind the panel has none.
      covered = if o = m.overlay
                  lx >= o.x && ly >= o.y &&
                    lx + lw <= o.x + o.w && ly + lh <= o.y + o.h
                else
                  false
                end
      unless covered
        link_ratio = f.ink_ratio(lx, ly, lw, lh, m.background)
        check "link #{link.target.inspect} has visible ink (ratio #{link_ratio.round(4)})" do
          link_ratio > 0.0
        end
      end
    end

    # Ticket #87: a recorded inline image is a claim that something is
    # on screen where the manifest says it is, and the pixels are the
    # only thing that can back it. The same two failures the link rule
    # above catches, and one of them is the reason this ticket needed a
    # rule at all: a thumbnail recorded for a texture that never reached
    # the framebuffer -- an upload that silently produced nothing, a
    # rectangle placed off the pane, a decode that succeeded into
    # transparency -- is indistinguishable from a working one to
    # everything except this.
    #
    # It holds for a *failed* image too, and that is not an oversight:
    # the whole point of degrading to a run of text is that the text is
    # visible. An apology drawn in the background colour would be a
    # silent failure with a manifest entry claiming otherwise.
    m.body_images.each do |img|
      ix, iy, iw, ih = img.bbox
      if body
        bx, by, bw, bh = body.bbox
        # The origin, and only its horizontal half is a hard claim about
        # the pane -- an image whose top row has scrolled above the
        # viewport is deliberately drawn from partway down its own
        # texture (`App#draw_span_texture`), so its recorded `y` can sit
        # above the body region while every pixel it painted is inside
        # it. What must never be true is that it starts outside the
        # pane horizontally, or below it.
        check "image #{img.name.inspect} starts inside the body pane (at #{ix},#{iy})" do
          ix >= bx && ix < bx + bw && iy < by + bh
        end
      end
      # `#ink_ratio` skips out-of-frame pixels, so a rectangle whose top
      # is above the window measures only the part that is really there,
      # which is exactly the part this rule is about.
      image_ratio = f.ink_ratio(ix, iy, iw, ih, m.background)
      check "image #{img.name.inspect} (#{img.state}) has visible ink (ratio #{image_ratio.round(4)})" do
        image_ratio > 0.0
      end
    end

    # Ticket #82: a recorded selection band is a claim that the user can
    # *see* what they have selected, and the pixels are the only thing
    # that can back it. Two ways it can fail, and the whole ticket is
    # the second one: a rectangle outside the pane it says it drew in,
    # and a rectangle that is not actually the selection colour --
    # painted before the text rather than after it, drawn in the page
    # background, or covered by something later in the frame. The
    # manifest would report the band either way.
    #
    # `most_common`, the same measure the selected tree row is held to
    # (see the band rule above): the glyphs sitting on top of a band are
    # a minority of its pixels, so the band's own fill is what wins --
    # and if it does not, the band is not readable as a selection, which
    # is the failure.
    m.body_selection.each_with_index do |band, i|
      sx, sy, sw, sh = band
      if body
        bx, by, bw, bh = body.bbox
        # The origin, not the whole box, for the reason the link rule
        # below gives: a band over a run of unusually wide glyphs can
        # measure past the pane's right edge, where the scissor
        # rectangle in `app_draw.cr` clips it.
        check "selection band #{i} starts inside the body region (at #{sx},#{sy})" do
          sx >= bx && sy >= by && sx < bx + bw && sy < by + bh
        end
      end
      band_colour = f.most_common(sx, sy, sw, sh)
      check "selection band #{i} is painted #{m.highlight} (got #{band_colour})" do
        band_colour == m.highlight
      end
    end

    # Ticket #200: the file browser's hint is the one line in this app
    # whose entire job is to be read. It is where a refusal says what
    # to do instead, and `#browse_hint_lines` wraps it to the panel and
    # then truncates -- so a message that outgrew its budget draws a
    # frame that is valid in every other respect and says the opposite
    # of what it knows, ending `agreed on t..` with the actionable half
    # gone. That is not hypothetical: it is what #195 did to #197's fix
    # three commits later, from another file, for another ticket.
    #
    # An invariant rather than a rule an expectations file opts into,
    # and that is the point rather than a convenience. The regression
    # reached master through the frames nobody had thought to write an
    # expectation for; a rule that must be remembered fails in exactly
    # the same way, on exactly the next panel somebody adds. Nor is
    # there anything here to waive: unlike a filename in a narrow list,
    # which is *meant* to clip, a hint that does not fit is a hint that
    # lies. Frames with the browser shut report no hint and skip it.
    #
    # Compared against the untruncated `#browse_hint` rather than
    # sniffed for `Footer.truncate`'s `..` tail. The tail is cheaper and
    # would have caught the known bug, but it tests a symptom: it says
    # nothing when the truncation lands on a word boundary, nothing when
    # `Footer.truncate` gives up and returns "" because not even two
    # dots fit, and it would fire on a message that legitimately ended
    # in an ellipsis. Comparing the two strings asks the question the
    # ticket actually asks -- is the hint on screen the hint.
    #
    # Compared with ALL whitespace removed, on both sides. The wrapper
    # splits on spaces and rejoins on single ones, and since plan note
    # 284's slice 4 it also breaks a word too wide for any line (a path)
    # at the panel's edge, which puts a line break where no space was.
    # Both are facts about the wrap; the question is whether any
    # character was lost.
    unless m.hint_lines.empty?
      hint_drawn = m.hint_lines.join.gsub(/\s+/, "")
      hint_whole = m.hint_full.gsub(/\s+/, "")
      # The failure message is the deliverable here: whoever sees this
      # has to decide between shortening the message and giving the
      # panel more room, so it prints what was lost and what it was
      # lost from rather than merely that they differ.
      check "file browser hint is drawn in full -- #{m.hint_lines.size} line(s) " \
            "hold #{hint_drawn.size} of #{hint_whole.size} characters, ending " \
            "#{m.hint_lines.last.inspect}; the hint is #{hint_whole.inspect}" do
        hint_drawn == hint_whole
      end
      # And the display half of the same claim: the manifest would
      # report a perfectly untruncated hint for a panel that drew it in
      # the background colour, or off the bottom of itself.
      if m.hint_bbox.size == 4
        hx, hy, hw, hh = m.hint_bbox
        hint_ratio = f.ink_ratio(hx, hy, hw, hh, m.background)
        check "file browser hint has visible ink (ratio #{hint_ratio.round(4)})" do
          hint_ratio > 0.0
        end
      end
    end

    # The same invariant for the stopped Serve panel's sentence (#420,
    # #433): it grew a clause with counts in it, and the wrap caps at
    # `SERVE_INTRO_MAX_LINES` and then truncates.
    unless m.serve_intro_lines.empty?
      intro_drawn = m.serve_intro_lines.join.gsub(/\s+/, "")
      intro_whole = m.serve_intro_full.gsub(/\s+/, "")
      check "serve panel sentence is drawn in full -- #{m.serve_intro_lines.size} line(s) " \
            "hold #{intro_drawn.size} of #{intro_whole.size} characters, ending " \
            "#{m.serve_intro_lines.last.inspect}" do
        intro_drawn == intro_whole
      end
    end

    # #378, and the invariant above wearing a different panel. The
    # conflict resolver's refusal is the second string in this app whose
    # entire job is to be read: it is the app saying one of the two
    # answers on screen cannot be given, and the half that says what to
    # do instead is at the *end* of the sentence, which is precisely
    # what a wrap that caps and truncates takes off.
    #
    # An invariant rather than a rule for the file browser's reason,
    # stated there at length and true here for one more: the sentence
    # lives in `backend/src/burl/conflicts.cr`, three files and one
    # shard away from the panel that has to fit it, so the edit that
    # breaks this is an edit nobody would think to re-render for.
    # #195 did exactly that to the browser's hint three commits after
    # #197 fixed it.
    #
    # Compared with ALL whitespace removed, on both sides, the browser
    # hint's form above. `Footer.wrap` splits on spaces and rejoins on
    # single ones, and since plan 284's backlog it also breaks a filename
    # too wide for any line at the panel's edge (`ConflictRefusal`),
    # which puts a break where no space was. Both are facts about the
    # wrap; the question is whether any character was lost or changed.
    # Frames with no refusal report none and skip it, which is every
    # frame recorded before #378.
    unless m.conflict_refusal_lines.empty?
      refusal_drawn = m.conflict_refusal_lines.join.gsub(/\s+/, "")
      refusal_whole = m.conflict_refusal.gsub(/\s+/, "")
      check "conflict refusal is drawn in full -- " \
            "#{m.conflict_refusal_lines.size} line(s) hold #{refusal_drawn.size} " \
            "of #{refusal_whole.size} characters, ending " \
            "#{m.conflict_refusal_lines.last.inspect}; the refusal is " \
            "#{refusal_whole.inspect}" do
        refusal_drawn == refusal_whole
      end
    end

    # The footer is drawn on every frame in every mode, so it is always
    # assertable -- and it is the one surface whose entire content is
    # text, which makes "did anything reach the framebuffer" the exact
    # question worth asking about it. A tofu-free blank bar and a
    # correctly-drawn one differ in nothing a structural check can see.
    #
    # The threshold is above what the 1px top rule alone scores (a
    # 1-in-20 row of pixels, i.e. 0.05 at most, and far less once only
    # the line's own colour counts) so that a footer that drew its
    # separator and nothing else still fails.
    if footer = m.regions.find { |r| r.name == "footer" }
      fx, fy, fw, fh = footer.bbox
      footer_ratio = f.ink_ratio(fx, fy, fw, fh, m.background)
      check "footer bar has visible content (ink ratio #{footer_ratio.round(3)})" do
        footer_ratio > 0.06
      end
    end

    # The CONTEXT column, like the footer, is drawn in every mode and
    # whether or not a note is selected -- so, like the footer, it is
    # always assertable, and for the same reason: its whole content is
    # text, and a blank column and a correctly-drawn one differ in
    # nothing a structural check can see. Its own header alone
    # ("CONTEXT" plus the rule under it) clears this threshold, which is
    # what makes the check meaningful when a note has no backlinks at
    # all -- the section headers and their `(none)` rows still have to
    # have reached the framebuffer.
    if context = m.regions.find { |r| r.name == "context" }
      cx, cy, cw, ch = context.bbox
      context_ratio = f.ink_ratio(cx, cy, cw, ch, m.background)
      check "context column has visible content (ink ratio #{context_ratio.round(4)})" do
        context_ratio > 0.005
      end
    end

    # The divider, measured on the part of it a modal panel is not
    # covering (#474).
    #
    # This comment used to read *"the divider is drawn unconditionally,
    # so it is always assertable"*, and that was true of every frame that
    # existed when it was written. It is the same shape as the premise
    # `app_draw.cr` carried until #474 -- a real argument, correct at the
    # time, never re-derived when the world changed under it. What
    # changed is that overlays now genuinely occlude: before the fix they
    # drew *under* both panes, so nothing ever covered this line and the
    # sentence could not be falsified.
    #
    # **Measured rather than skipped**, which is the whole difference
    # from the link rule above. A panel covers a horizontal band of the
    # divider and leaves the rest; skipping the assertion entirely would
    # throw away a live check on the visible part, so the bands above and
    # below the panel are measured and their ink pooled. A divider hidden
    # end to end has no visible band and nothing to assert, which is the
    # only case that opts out.
    if divider = m.regions.find { |r| r.name == "divider" }
      dx, dy, dw, dh = divider.bbox
      # Only a panel that spans the divider's own narrow x-range can
      # cover any of it; one beside it covers none, however tall.
      bands = if (o = m.overlay) && o.x <= dx && o.x + o.w >= dx + dw
                [{dy, o.y - dy}, {o.y + o.h, dy + dh - (o.y + o.h)}]
              else
                [{dy, dh}]
              end
      bands = bands.select { |(_, h)| h > 0 }
      unless bands.empty?
        ink = bands.sum { |(by, bh)| f.ink_ratio(dx, by, dw, bh, m.background) * bh }
        divider_ratio = ink / bands.sum { |(_, bh)| bh }
        # A 1px line inside the 2px-wide region it declares scores exactly
        # 0.5, so the threshold sits below that. Still far above what a
        # missing divider scores, which is 0.
        check "pane divider is actually drawn (ink ratio #{divider_ratio.round(3)})" do
          divider_ratio > 0.25
        end
      end
    end

    # A floating panel has to fit in the window it floats in (#191,
    # #256).
    #
    # This is the invariant two panels needed and neither had. The File
    # menu opens upward from the footer at 22px a row: thirteen rows is
    # 286 against 280px of content, and fourteen with a conflict queued
    # is 308. The settings panel was anchored 60px down and ended at
    # 312 against the same 280. Both were found by a person with a
    # calculator, months apart -- and in between, every scenario in this
    # suite went on reporting `ok`, because they all render at 800x450
    # where nothing overhangs, and because a panel that *does* overhang
    # lands on the footer's own region, which is a perfectly legal place
    # to draw.
    #
    # So it is checked here rather than by the ink rule, from the
    # manifest's `overlay` field rather than from the region of the same
    # name (see `Overlay`), and the 500x300 scenarios in `scenarios.tsv`
    # are what make it a live assertion rather than a
    # true statement about frames that could never fail it.
    #
    # An unconditional invariant and not an opt-in rule, on #205's
    # argument exactly: a scenario that has to remember to ask is a
    # scenario the next one inherits not asking from.
    if overlay = m.overlay
      # Against the manifest's `content_h`, which is `App#content_h`
      # itself -- the same ceiling `Overlay::Budget#fits?` holds a panel
      # to. It used to be the footer region's top edge, `App#footer_y`,
      # which is higher by whichever strips are reserved above the
      # footer (the guidance offer, the shader offer, an open search
      # drawer), so a panel could cover a strip and this reported `ok`
      # (#572). The footer is still named in the message because it is
      # the number a reader will otherwise go and measure.
      bottom = overlay.y + overlay.h
      footer_y = m.regions.find { |r| r.name == "footer" }.try(&.bbox[1])
      check "the #{overlay.name} overlay fits above the content area's floor " \
            "(y #{overlay.y}, #{overlay.h}px tall, ends at #{bottom}, content is #{m.content_h}px, " \
            "footer at #{footer_y || "?"})" do
        overlay.y >= 0 && bottom <= m.content_h
      end
    end

    # The tree tooltip stays 4 px inside the window and above the floor,
    # shows its row's whole title unless its last line ends in "...", and
    # has ink, so a box the manifest reports and the frame did not draw
    # fails here (note 813, Revision 1). Unconditional, on the overlay
    # invariant's argument above. Its locals are `tool_`-prefixed for the
    # capture hazard the row loop's comment describes.
    if tool_tip = m.tree_tooltip
      tool_x, tool_y, tool_w, tool_h = tool_tip.bbox
      check "the tree tooltip stays 4 px inside the window and above the floor " \
            "(#{tool_tip.bbox}, window #{m.window_w}, content #{m.content_h}px)" do
        tool_x >= 4 && tool_y >= 4 && tool_x + tool_w <= m.window_w - 4 && tool_y + tool_h <= m.content_h - 4
      end
      tool_whole = tool_tip.lines.join(" ") == tool_tip.title || tool_tip.lines.join == tool_tip.title
      tool_cut = tool_tip.lines.last.ends_with?("...") && tool_tip.title.starts_with?(tool_tip.lines[0])
      check "the tree tooltip's lines are its row's whole title (#{tool_tip.lines.inspect} for #{tool_tip.title.inspect})" do
        tool_whole || tool_cut
      end
      tool_ratio = f.ink_ratio(tool_x + 1, tool_y + 1, tool_w - 2, tool_h - 2, m.background)
      check "the tree tooltip has visible text (ink ratio #{tool_ratio.round(4)})" do
        tool_ratio > 0.01
      end
    end

    # The changes view's author card (plan 411, ID1-NAMES) stays 2 px inside
    # the window and above the floor, and has ink, on the tree tooltip's
    # argument. Locals `acard_`-prefixed for the same capture hazard.
    if acard = m.author_card
      acard_x, acard_y, acard_w, acard_h = acard.bbox
      check "the author card stays 2 px inside the window and above the floor " \
            "(#{acard.bbox}, window #{m.window_w}, content #{m.content_h}px)" do
        acard_x >= 2 && acard_y >= 2 && acard_x + acard_w <= m.window_w - 2 && acard_y + acard_h <= m.content_h - 2
      end
      acard_ratio = f.ink_ratio(acard_x + 1, acard_y + 1, acard_w - 2, acard_h - 2, m.background)
      check "the author card has visible text (ink ratio #{acard_ratio.round(4)})" do
        acard_ratio > 0.01
      end
      # And every row it drew fits inside it (burl-support's F2: at 700x450
      # the merged card read "merged fron" and "this import joine").
      acard.rows.each do |(acard_text, acard_rx, acard_rw)|
        check "the author card's row #{acard_text.inspect} fits inside it " \
              "(x #{acard_rx}, #{acard_rw} px wide, card #{acard.bbox})" do
          acard_rx >= acard_x && acard_rx + acard_rw <= acard_x + acard_w - 1
        end
      end
    end

    # ...and a menu label has to fit the menu it is a row of (#342).
    #
    # The horizontal twin of the invariant above, and it exists for the
    # identical reason one level in: a panel that is too tall lands on
    # the footer's region, which is a legal place to draw, and a label
    # that is too wide lands on the tree pane's, which is also a legal
    # place to draw. Both are ink nothing structural could object to.
    # "Export without attachments..." measured 196px against a 160px
    # File menu, put 36px of itself outside its own bordered box, and
    # 267 scenarios reported `ok` over a golden that had photographed
    # it.
    #
    # `App#draw_popup_entries` truncates now, so what is left to catch
    # is the truncation -- which is a decision somebody should make
    # rather than one the drawing makes for them at 160px. The manifest
    # carries the labels that did not fit, untruncated, and this fails
    # the frame naming them.
    #
    # Unconditional and not an opt-in rule, on #205's argument and the
    # overlay invariant's: a scenario that has to remember to ask is a
    # scenario the next one inherits not asking from. Five scenarios
    # open the File menu -- `file-menu-open` and the four beside it,
    # two of which carry a conditional row with a count in it -- so this
    # is a live assertion rather than a true statement about frames that
    # could never fail it.
    # Checked on every frame rather than only on frames with a menu up,
    # unlike the overlay invariant above it. There is no cost to it --
    # the field is empty and the comparison is one call -- and it makes
    # the count this suite prints say "every frame was asked", which is
    # the difference between an invariant and a rule that happens to
    # hold everywhere it was tried.
    check "every menu label fits its menu " \
          "(#{m.menu_overflow.size} did not: #{m.menu_overflow.inspect})" do
      m.menu_overflow.empty?
    end

    # The tree and the editor both end before the CONTEXT column starts,
    # at every window size and divider position (Paul, note 919; plan
    # 285, TREEOVERFLOW). Without it a narrow window drew the column
    # over the tree's right edge and over the whole editor: at 500x300
    # the editor was 1px wide at x 400, behind the column, and its caret
    # and scrollbar drew on top of the column instead.
    #
    # The `context` region starts one pixel left of the column, where its
    # rule is drawn (`App#kit_surface_rect`), hence the `+ 1`. The editor
    # is checked only where one is declared, as `body` or `body.results`;
    # the tree and the column are declared on every frame that has them.
    tree_region = m.regions.find { |r| r.name == "tree" }
    context_region = m.regions.find { |r| r.name == "context" }
    if tree_region && context_region
      column_x = context_region.bbox[0] + 1
      tree_right = tree_region.bbox[0] + tree_region.bbox[2]
      check "the tree ends before the CONTEXT column " \
            "(tree right edge #{tree_right}, column at #{column_x})" do
        tree_right <= column_x
      end
      if body_region = m.regions.find { |r| r.name == "body" || r.name == "body.results" }
        body_right = body_region.bbox[0] + body_region.bbox[2]
        check "the editor ends before the CONTEXT column " \
              "(editor right edge #{body_right}, column at #{column_x})" do
          body_right <= column_x
        end
      end
    end

    # ...and the Tracing panel may not say it is on while it is saying
    # nothing is being sent (#563 S6b, ADR-0044 §7).
    #
    # §7's whole subject is *"a silent non-export is the failure nobody
    # sees"*, and its one concrete rule is that a configuration error
    # refuses at the moment it is made: **"The honest rendering of that
    # is *not enabled* -- the checkbox does not latch on. A checkbox
    # showing on while nothing is exported is the exact failure this
    # section exists to forbid."** That is a statement about two fields
    # of one frame, so it is checkable here rather than trusted.
    #
    # ## Gated on the mode, and that gate is the point
    #
    # **This rule has no standing on a frame with no panel.** Outside
    # `Mode::Tracing` the manifest writes no `status` at all, so the
    # sentence is `""`, the guard is silent, and it stays silent across
    # every other scenario in this corpus -- which is the *second*
    # failure mode a guard has, and the one a test built around "does it
    # fire when it should" cannot see. It was run against the whole
    # corpus for exactly that: silence everywhere but the four frames
    # that draw this panel.
    #
    # ## Why it reads the sentence rather than the refusal
    #
    # The refusal is `App`'s ivar and never reaches the manifest; the
    # *sentence* does, and it is the thing a person actually reads. So
    # the frame is failed on what it told them, which is also what makes
    # this survive a future refusal arriving from somewhere other than
    # `#toggle_tracing_enabled!` -- a `Health` record carrying
    # `FailureKind::CaUnreadable` produces the identical sentence from
    # `TracingStatus` and would be caught by the identical check.
    if m.mode == "Tracing"
      check "the tracing panel drew a status sentence" do
        !m.tracing_status.empty?
      end
      check "tracing is not reported on while the panel says nothing is being sent " \
            "(enabled #{m.tracing_enabled}, status #{m.tracing_status.inspect})" do
        !(m.tracing_enabled && m.tracing_status.includes?("Nothing is being sent"))
      end
    end
  end

  # Per-scenario expectations: a small line-based DSL, so composing a new
  # rule is editing a text file rather than writing Crystal.
  #
  #   rows 6
  #   selected 2
  #   mode EditBody
  #   body_text Start here.
  #   body_drawn [x] Call Mom
  #   body_lines 2
  #   body_rows_fit
  #   setting font_size 20
  #   format todotxt
  #   view matrix
  #   matrix_drag delegate
  #   lifted 4
  #   drag_copy grab 96 9
  #   matrix_scroll do 3
  #   calendar_month 2026-09
  #   calendar_scroll 3
  #   context_scroll 66
  #   rich_spans [{"from":0,"to":4,"bold":true,"italic":false,"color":null}]
  #   rich_toolbar bold:on italic:mixed color-red:off color-blue:off
  #   rich_pending bold=on
  #   footer_save saved 14:32
  #   footer_file scenario.burl - 20.0 KB - 6 notes
  #   footer_chip nav
  #   session_file untitled.burl in-memory 34 B
  #   backlinks A nested note, Second root note
  #   path_row Groceries
  #   attachments outline.md (1.2 KB), talk.pdf (link)
  #   links_out Getting started, Stroage engine (new)
  #   citations 1  A nested note, 2  Getting started (line missing)
  #   annotations 3
  #   annotation 0 | mine at the desk 2
  #   annotations_toggle [expand all]
  #   body_scroll 12
  #   task_counts 3 open - 1 done
  #   completed_tasks hidden
  #   todo_labels PRIORITY, DUE, PROJECT, CONTEXT, PAIRS
  #   todo_project +family +urgent
  #   todo_context @phone (3)
  #   todo_pairs rec:1m id:7
  #   todo_tag_panel REMOVE +family | ADD +burl +docs (2 more)
  #   todo_ike schedule
  #   menu Open database..., Quit
  #   hint Double-click, Enter or Open to choose, Esc to cancel
  #   body_links Getting started
  #   body_links_dangling Getting started
  #   body_card_links A note nobody wrote, Welcome
  #   body_card_links_dangling A note nobody wrote
  #   citation_markers 1, 2
  #   citation_markers_dangling 2
  #   body_link_covers 512 76 Getting started
  #   body_images test-card.png:drawn, nowhere.png:not attached
  #   body_chips notes.pdf:openable
  #   body_image_size test-card.png 88 176
  #   body_selection 2
  #   body_selection_covers 430 14
  #   find_query one
  #   find_scope .re
  #   find_results 2
  #   find_missing 99
  #   find_notice no note is open
  #   note_find_open true
  #   note_find_query item
  #   note_find_label 1 of 2
  #   note_find_bands 2
  #   note_find_case_sensitive true
  #   note_find_current_band 458 156 33 22
  #   tasks_filter +burl
  #   tasks_count 2
  #   tasks_tags +burl, +family, @errands
  #   dictionary_words burl, teh
  #   dictionary_armed teh
  #   archive_armed Q3 notes
  #   delete_armed Examples
  #   link_picker_open true
  #   link_picker_query note
  #   link_picker_selected 0
  #   link_picker_rows A nested note - Welcome / Examples, Create note "note"
  #   link_picker_archived 1
  #   region tree 0 0 200 430
  #   row 2 title Examples
  #   row 2 depth 1
  #   row 2 marker v
  #   row 5 marker none
  #   row 2 slot_bbox 19 54 13 18
  #   row 2 count 3
  #   row 2 icon shader:diamond
  #   row 5 icon none
  #   row 2 slot_paint shader
  #   row 5 slot_paint marker
  #   row 2 text v Examples
  #   settings_shaders No shaders in this file
  #   settings_shader_button none
  #   settings_menu Edit theme...=theme-editor, Tracing...=tracing, Close=escape
  #   tracing_enabled false
  #   tracing_endpoint https://192.168.1.180:4318
  #   tracing_ca_file ~/.config/burl/observability-ca.crt
  #   tracing_state none
  #   tracing_status Off
  #   tracing_focus ca
  def expectations(path : String)
    File.read_lines(path).each_with_index(1) do |line, lineno|
      line = line.strip
      next if line.empty? || line.starts_with?('#')
      parts = line.split(' ')

      case parts[0]
      when "rows"
        want = parts[1].to_i
        check "expected #{want} rows, got #{@manifest.rows.size}" do
          @manifest.rows.size == want
        end
      when "pointer"
        # `pointer X Y`: where raylib's pointer was on the photographed
        # frame (plan 285 HARNESSPOINTER). A harness run pins it off the
        # window (-1 -1) unless a `mouse-at:` step placed it.
        pointer_want = {parts[1].to_i, parts[2].to_i}
        check "expected pointer #{pointer_want}, got #{@manifest.pointer.inspect}" do
          @manifest.pointer == pointer_want
        end
      when "mode"
        want = parts[1]
        check "expected mode #{want}, got #{@manifest.mode}" do
          @manifest.mode == want
        end
      when "conflicts_queued", "conflict_index"
        conflict_n_want = parts[1].to_i
        conflict_n_got = parts[0] == "conflicts_queued" ? @manifest.conflicts_queued : @manifest.conflict_index
        check "#{parts[0]}: expected #{conflict_n_want}, got #{conflict_n_got}" do
          conflict_n_got == conflict_n_want
        end
      when "write_conflicts_queued", "write_conflicts_marked"
        # #338's counts, and they are two numbers on purpose. The first
        # is file-wide and is what the footer prints; the second is the
        # open note's, and is what the gutter draws. A scenario that
        # asserted only the first would pass with the marks on a note
        # nobody is looking at.
        write_n_want = parts[1].to_i
        write_n_got = parts[0] == "write_conflicts_queued" ? @manifest.write_conflicts_queued : @manifest.write_conflicts_marked
        check "#{parts[0]}: expected #{write_n_want}, got #{write_n_got}" do
          write_n_got == write_n_want
        end
      when "write_conflict_notice", "write_conflict_notice_position", "write_conflict_chip"
        # Plan 2052 S3: the notice's words, and the position beside its
        # arrows, exactly; an empty want is the notice or position absent.
        wc_notice_want = line.split(' ', 2)[1]? || ""
        wc_notice_got = case parts[0]
                        when "write_conflict_notice" then @manifest.write_conflict_notice
                        when "write_conflict_chip"   then @manifest.write_conflict_chip
                        else                              @manifest.write_conflict_notice_position
                        end
        check "#{parts[0]}: expected #{wc_notice_want.inspect}, got #{wc_notice_got.inspect}" do
          wc_notice_got == wc_notice_want
        end
      when "write_conflict_card"
        # Plan 2052 S2: whether a conflict card is unfolded.
        wc_card_want = parts[1] == "true"
        check "write_conflict_card: expected #{wc_card_want}, got #{@manifest.write_conflict_card}" do
          @manifest.write_conflict_card == wc_card_want
        end
      when "write_conflict_card_row"
        # "write_conflict_card_row 2 mine - in the note now": row K's words,
        # exactly. The same lines in a reading-view and an editing scenario
        # hold the two layouts to one card.
        wc_row_k = parts[1].to_i
        wc_row_text = line.split(' ', 3)[2]? || ""
        wc_row_got = @manifest.write_conflict_card_rows[wc_row_k]?
        check "write_conflict_card_row #{wc_row_k}: expected #{wc_row_text.inspect}, got #{wc_row_got.inspect}" do
          wc_row_got == wc_row_text
        end
      when "write_conflict_choices"
        # The choices' labels as drawn, in order, comma-separated.
        wc_choices_want = (line.split(' ', 2)[1]? || "").split(", ")
        check "write_conflict_choices: expected #{wc_choices_want}, got #{@manifest.write_conflict_choices}" do
          @manifest.write_conflict_choices == wc_choices_want
        end
      when "remarked_lines", "remarks_marked", "remark_hover_row", "remark_count"
        # Plan 185 S2a. `remarked_lines` is file-wide (the footer's);
        # `remarks_marked` is the marks this frame drew, so a scenario
        # asserting only the first would pass with the marks on a note
        # nobody is looking at. The hover is pinned by `line-hover:N`,
        # which photographs a hover and says nothing about whether
        # hovering works -- that is the real-display pass's.
        remark_want = parts[1].to_i
        remark_got = case parts[0]
                     when "remarked_lines"   then @manifest.remarked_lines
                     when "remarks_marked"   then @manifest.remarks_marked
                     when "remark_hover_row" then @manifest.remark_hover_row
                     else                         @manifest.remark_count
                     end
        check "#{parts[0]}: expected #{remark_want}, got #{remark_got}" do
          remark_got == remark_want
        end
      when "seen_on", "seen_view"
        # Plan 409 slice 4: `seen_on true` is the file's switch as the app
        # read it; `seen_view true` is the changes view (F4b) on.
        seen_flag_want = parts[1] == "true"
        seen_flag_got = parts[0] == "seen_on" ? @manifest.seen_on : @manifest.seen_view
        check "#{parts[0]}: expected #{seen_flag_want}, got #{seen_flag_got}" do
          seen_flag_got == seen_flag_want
        end
      when "seen_changes"
        # How many lines of the open note changed since you looked, the
        # number behind the footer's clause and the chip.
        check "seen_changes: expected #{parts[1]}, got #{@manifest.seen_changes}" do
          @manifest.seen_changes == parts[1].to_i
        end
      when "unseen"
        # The tree titles drawn bold (F1 option b), in drawn order and
        # separated by " | ", or `unseen -` for none. Exact, so a frame that
        # bolds a note the rule did not name fails as surely as one that
        # misses a note it did.
        unseen_rest = line.split(' ', 2)[1]? || ""
        unseen_want = unseen_rest == "-" ? [] of String : unseen_rest.split(" | ")
        check "unseen: expected #{unseen_want.inspect}, got #{@manifest.unseen_titles.inspect}" do
          @manifest.unseen_titles == unseen_want
        end
      when "bell"
        # Plan 369 slice 2: `bell <changed> <open>`, the two numbers the
        # bell drew, or `bell - <open>` with tracking off, where it has one.
        bell_want = {parts[1] == "-" ? nil : parts[1].to_i, parts[2].to_i}
        bell_got = @manifest.bell.try { |b| {b[:changed], b[:open]} }
        check "bell: expected #{bell_want.inspect}, got #{bell_got.inspect}" do
          bell_got == bell_want
        end
      when "cleared"
        # REVIEW 1522 S4: `cleared <place>: <words>`, the strip offered, or
        # `cleared -` for none.
        cleared_want = line.split(' ', 2)[1]? || ""
        cleared_want_v = cleared_want == "-" ? nil : cleared_want
        check "cleared: expected #{cleared_want_v.inspect}, got #{@manifest.cleared.inspect}" do
          @manifest.cleared == cleared_want_v
        end
      when "bell_remarks"
        # REVIEW 1522 S2: the footer's middle number, remarks new to you.
        bell_remarks_got = @manifest.bell.try(&.[:remarks])
        check "bell_remarks: expected #{parts[1]}, got #{bell_remarks_got.inspect}" do
          bell_remarks_got == parts[1].to_i
        end
      when "bell_popup"
        bell_popup_got = @manifest.bell.try(&.[:popup])
        check "bell_popup: expected #{parts[1]}, got #{bell_popup_got.inspect}" do
          bell_popup_got == (parts[1] == "true")
        end
      when "bell_tab"
        # BELLTABS: the popup's tab, `changes`, `remarks` or `questions`.
        bell_tab_got = @manifest.bell.try(&.[:tab])
        check "bell_tab: expected #{parts[1]}, got #{bell_tab_got.inspect}" do
          bell_tab_got == parts[1]
        end
      when "bell_rows"
        # The popup's row titles, in drawn order and separated by " | ",
        # or `bell_rows -` for none -- exact, as `unseen` is.
        bell_rows_rest = line.split(' ', 2)[1]? || ""
        bell_rows_want = bell_rows_rest == "-" ? [] of String : bell_rows_rest.split(" | ")
        bell_rows_got = @manifest.bell.try(&.[:rows])
        check "bell_rows: expected #{bell_rows_want.inspect}, got #{bell_rows_got.inspect}" do
          bell_rows_got == bell_rows_want
        end
      when "to_accept_page"
        # REVIEW 3101: `to_accept_page true|false`, whether the page is up.
        to_accept_page_got = @manifest.to_accept_page.try(&.[:open])
        check "to_accept_page: expected #{parts[1]}, got #{to_accept_page_got.inspect}" do
          to_accept_page_got == (parts[1] == "true")
        end
      when "to_accept_page_rows", "to_accept_page_text"
        # The page's rows, each `title | what its right side says`, or the
        # lines its opened rows show, in drawn order and separated by
        # " ; ", or `-` for none -- exact, as `bell_rows` is.
        to_accept_list_rest = line.split(' ', 2)[1]? || ""
        to_accept_list_want = to_accept_list_rest == "-" ? [] of String : to_accept_list_rest.split(" ; ")
        to_accept_list_got = @manifest.to_accept_page.try { |page| parts[0] == "to_accept_page_rows" ? page[:rows] : page[:text] }
        check "#{parts[0]}: expected #{to_accept_list_want.inspect}, got #{to_accept_list_got.inspect}" do
          to_accept_list_got == to_accept_list_want
        end
      when "to_accept_page_said", "to_accept_page_banner", "to_accept_page_put_off", "to_accept_page_also",
           "to_accept_page_accepts", "to_accept_page_button"
        # One of the page's sentences, whole, or `-` when it draws none.
        to_accept_words_rest = line.split(' ', 2)[1]? || ""
        to_accept_words_want = to_accept_words_rest == "-" ? "" : to_accept_words_rest
        to_accept_words_got = @manifest.to_accept_page.try(&.[:words][parts[0].lchop("to_accept_page_")]?)
        check "#{parts[0]}: expected #{to_accept_words_want.inspect}, got #{to_accept_words_got.inspect}" do
          to_accept_words_got == to_accept_words_want
        end
      when "updates", "updates_filter", "updates_strip", "updates_back", "updates_wrapped", "updates_remarks_filter"
        # Plan 369 slice 3: `updates true|false`, whether the view is up;
        # `updates_filter`, the open-questions filter; `updates_strip`, the
        # tracking-off strip in place of the list (U12); `updates_back`,
        # whether '← Updates' is offered on the note shown (U11); `updates_wrapped`,
        # the filter on a line of its own in a narrow pane (F1);
        # `updates_remarks_filter`, the remarks chip (REVIEW 1522 S3).
        updates_flag_got = @manifest.updates.try do |u|
          case parts[0]
          when "updates"                then u[:open]
          when "updates_filter"         then u[:filter]
          when "updates_strip"          then u[:strip]
          when "updates_wrapped"        then u[:wrapped]
          when "updates_remarks_filter" then u[:remarks_filter]
          else                               u[:back]
          end
        end
        check "#{parts[0]}: expected #{parts[1]}, got #{updates_flag_got.inspect}" do
          updates_flag_got == (parts[1] == "true")
        end
      when "updates_window"
        # The window tab: looked, day, week or all.
        updates_window_got = @manifest.updates.try(&.[:window])
        check "updates_window: expected #{parts[1]}, got #{updates_window_got.inspect}" do
          updates_window_got == parts[1]
        end
      when "updates_rows"
        # The view's row titles, in drawn order and separated by " | ", or
        # `updates_rows -` for none -- exact, as `bell_rows` is.
        updates_rows_rest = line.split(' ', 2)[1]? || ""
        updates_rows_want = updates_rows_rest == "-" ? [] of String : updates_rows_rest.split(" | ")
        updates_rows_got = @manifest.updates.try(&.[:rows])
        check "updates_rows: expected #{updates_rows_want.inspect}, got #{updates_rows_got.inspect}" do
          updates_rows_got == updates_rows_want
        end
      when "updates_sort"
        # Plan 369 slice 4 (W-3): `updates_sort time|who`, the order the list is in.
        updates_sort_got = @manifest.updates.try(&.[:sort])
        check "updates_sort: expected #{parts[1]}, got #{updates_sort_got.inspect}" do
          updates_sort_got == parts[1]
        end
      when "updates_who"
        # Each drawn row's writers (W-1, W-2), newest first, in drawn order and
        # separated by " ; ", or `updates_who -` for none. Under sort by time.
        updates_who_rest = line.split(' ', 2)[1]? || ""
        updates_who_want = updates_who_rest == "-" ? [] of String : updates_who_rest.split(" ; ")
        updates_who_got = @manifest.updates.try(&.[:who])
        check "updates_who: expected #{updates_who_want.inspect}, got #{updates_who_got.inspect}" do
          updates_who_got == updates_who_want
        end
      when "updates_groups"
        # Under sort by who, each heading with its rows: "name: Title | Title",
        # headings separated by " ; ", or `updates_groups -` for none.
        updates_groups_rest = line.split(' ', 2)[1]? || ""
        updates_groups_want = updates_groups_rest == "-" ? [] of String : updates_groups_rest.split(" ; ")
        updates_groups_got = @manifest.updates.try(&.[:groups])
        check "updates_groups: expected #{updates_groups_want.inspect}, got #{updates_groups_got.inspect}" do
          updates_groups_got == updates_groups_want
        end
      when "remark_cards"
        # S2c: how many cards are open and drawn.
        remark_cards_want = parts[1].to_i
        check "remark_cards: expected #{remark_cards_want}, got #{@manifest.remark_cards.size}" do
          @manifest.remark_cards.size == remark_cards_want
        end
      when "remark_card"
        # `remark_card <row> <remarks> <rows>`: the card under line `row`
        # lists that many remarks in that many rows.
        remark_card_want = {parts[1].to_i, parts[2].to_i, parts[3].to_i}
        check "remark_card: expected #{remark_card_want}, got #{@manifest.remark_cards}" do
          @manifest.remark_cards.includes?(remark_card_want)
        end
      when "remark_plus"
        plus_want = parts[1] == "true"
        check "remark_plus: expected #{plus_want}, got #{@manifest.remark_plus}" do
          @manifest.remark_plus == plus_want
        end
      when "body_link_cursor"
        # `body_link_cursor true|false` -- whether the pointer is being
        # offered a link or a checkbox this frame (#514).
        #
        # **The only rule in this file that asserts something burl never
        # painted.** `App#update_body_link_cursor` ends in
        # `Raylib.set_mouse_cursor`, so a golden cannot see it -- and
        # neither can a real-display pass, because a screen capture does
        # not include the cursor. Before the manifest carried it, this
        # was unassertable by any instrument the project has.
        #
        # Which is how #514 hid in it. A modal panel is one of the three
        # things that method refuses on, `Mode::MergePreview` was absent
        # from `App#modal_overlay`, and so the hand came up over a link
        # *behind* the merge preview.
        #
        # A script cannot move a
        # pointer, so the frame is reached by putting the panel over a
        # link rather than by hovering one. The `false` this asserts is
        # one the app computed, not the absence of a hover.
        cursor_want = parts[1] == "true"
        check "body_link_cursor: expected #{cursor_want}, got #{@manifest.body_link_cursor}" do
          @manifest.body_link_cursor == cursor_want
        end
      when "write_conflict_version"
        # "write_conflict_version 2 submitted the assistant's line" --
        # the number, how that version arrived, and what it says, as one
        # rule per version. Rest of line unquoted for `conflict_theirs`'
        # reason: it is somebody's prose and has spaces in it.
        #
        # The number is the whole point of asserting it this way. #338's
        # answer to "two writers plus the owner is three versions" is a
        # numbered list, and a rule that only counted rows would pass on
        # a resolver that had numbered them 1, 1, 1.
        want_version = "#{parts[1]} #{parts[2]} #{parts[3..].join(' ')}"
        check "write_conflict_version: expected #{want_version.inspect} among " \
              "#{@manifest.write_conflict_versions.inspect}" do
          @manifest.write_conflict_versions.includes?(want_version)
        end
      when "write_conflict_versions"
        versions_want = parts[1].to_i
        check "write_conflict_versions: expected #{versions_want}, " \
              "got #{@manifest.write_conflict_versions.size}" do
          @manifest.write_conflict_versions.size == versions_want
        end
      when "write_conflict_mine"
        # The line the body kept, which is #338's decided behaviour and
        # the one assertion that catches the merge picking the wrong
        # side: this must be the person's text on the editor's own flush
        # and on a second writer's arrival alike.
        mine_want = parts[1..].join(' ')
        check "write_conflict_mine: expected #{mine_want.inspect}, " \
              "got #{@manifest.write_conflict_mine.inspect}" do
          @manifest.write_conflict_mine == mine_want
        end
      when "conflict_scalar"
        conflict_scalar_want = parts[1] == "true"
        check "conflict_scalar: expected #{conflict_scalar_want}, got #{@manifest.conflict_scalar}" do
          @manifest.conflict_scalar == conflict_scalar_want
        end
      when "conflict_attachment"
        # `conflict_attachment <filename>` (ADR-0055): the panel is open on
        # an attachment row about this file. Empty asserts a text row.
        conflict_attachment_want = line.split(' ', 2)[1]? || ""
        check "conflict_attachment: expected #{conflict_attachment_want.inspect}, " \
              "got #{@manifest.conflict_attachment.inspect}" do
          @manifest.conflict_attachment == conflict_attachment_want
        end
      when "conflict_take_theirs"
        # `conflict_take_theirs <true|false>` (ADR-0055, answer 5): whether
        # Take theirs is drawn enabled. False is a light copy's row whose
        # bytes did not travel.
        conflict_take_want = parts[1] == "true"
        check "conflict_take_theirs: expected #{conflict_take_want}, got #{@manifest.conflict_take_theirs}" do
          @manifest.conflict_take_theirs == conflict_take_want
        end
      when "conflict_title"
        # Rest of line: the panel's title as drawn (plan 280, CONFLICTCOUNT).
        conflict_title_want = line.split(' ', 2)[1]? || ""
        check "conflict_title: expected #{conflict_title_want.inspect}, got #{@manifest.conflict_title.inspect}" do
          @manifest.conflict_title == conflict_title_want
        end
      when "conflict_subject", "conflict_cell_note", "conflict_columns_differ"
        # Rest of line, unquoted, as the sides below: the subject the
        # panel draws, and a table conflict's muted lines (plan 1009,
        # TABLE-RESOLVE). An empty rest of line asserts the panel draws
        # no such line.
        conflict_line_want = line.split(' ', 2)[1]? || ""
        conflict_line_got = case parts[0]
                            when "conflict_subject"   then @manifest.conflict_subject
                            when "conflict_cell_note" then @manifest.conflict_cell_note
                            else                           @manifest.conflict_columns_differ
                            end
        check "#{parts[0]}: expected #{conflict_line_want.inspect}, got #{conflict_line_got.inspect}" do
          conflict_line_got == conflict_line_want
        end
      when "conflict_note", "conflict_base", "conflict_mine", "conflict_theirs",
           "conflict_name_choice", "conflict_answers"
        # `conflict_name_choice` and `conflict_answers` (ADR-0056 NH-2): the
        # line under a same-file row's question, and its two answers as
        # `Keep x / Use y`, each asserted as text the same way.
        # Rest of line, unquoted, for `footer_file`'s reason: these are
        # lines out of somebody's note and contain spaces by nature.
        # Asserting them is the difference between "the resolver is open
        # on some conflict" and "it is open on *this* block, showing what
        # each side actually wrote" -- which the golden cannot say,
        # because three sides of a merge look alike at 800x450.
        #
        # A multi-line side is written with a literal `\n` in the rules
        # file and unescaped here, a rule being one line by construction.
        # That is the note-scalar case, whose sides are one
        # `field: value` per differing field.
        conflict_text_want = (line.split(' ', 2)[1]? || "").gsub("\\n", "\n")
        conflict_text_got = case parts[0]
                            when "conflict_note"        then @manifest.conflict_note
                            when "conflict_base"        then @manifest.conflict_base
                            when "conflict_mine"        then @manifest.conflict_mine
                            when "conflict_name_choice" then @manifest.conflict_name_choice
                            when "conflict_answers"     then @manifest.conflict_answers
                            else                             @manifest.conflict_theirs
                            end
        check "#{parts[0]}: expected #{conflict_text_want.inspect}, got #{conflict_text_got.inspect}" do
          conflict_text_got == conflict_text_want
        end
      when "conflict_settled"
        # `conflict_settled title, icon` (#385): the fields this scalar
        # row was queued for that the note already holds theirs' value
        # for, in the order the panel names them.
        #
        # Its own branch rather than another name in the group above,
        # because the empty rest of line is a real assertion here and a
        # meaningless one there: `conflict_settled` with nothing after it
        # says *no* field of this row is settled, which is exactly what
        # `conflict-cycle-row` needs to keep saying. Base and mine agree
        # about that row's `parent` and it is still the question; a
        # frame asserting the sides and not this one would go on passing
        # if the split were ever recomputed from the base.
        conflict_settled_want = line.split(' ', 2)[1]? || ""
        check "conflict_settled: expected #{conflict_settled_want.inspect}, " \
              "got #{@manifest.conflict_settled.inspect}" do
          @manifest.conflict_settled == conflict_settled_want
        end
      when "conflict_refusal"
        # `conflict_refusal <the whole sentence>` (#378): the resolver
        # turned this row's "Take theirs" down, and this is what it
        # said. Rest of line, unquoted, for the reason the four above
        # give.
        #
        # It asserts the *untruncated* reason, not the drawn lines --
        # whether those hold all of it is the built-in invariant, which
        # runs whether or not a scenario remembers this rule. The two
        # are asking different questions: this one says the panel is
        # refusing for the reason the engine gave, that one says the
        # reason survived being drawn.
        conflict_refusal_want = line.split(' ', 2)[1]? || ""
        check "conflict_refusal: expected #{conflict_refusal_want.inspect}, " \
              "got #{@manifest.conflict_refusal.inspect}" do
          @manifest.conflict_refusal == conflict_refusal_want
        end
      when "region_count"
        # `region_count <name> <n>`: how many rectangles were drawn under
        # `name` -- the absence form `region` cannot express, since a name
        # with no `region` line is simply not asserted (plan 185 S2d: no
        # body caret is drawn while a remark has the keyboard).
        count_name = parts[1]
        count_want = parts[2].to_i
        count_got = @manifest.regions.count { |r| r.name == count_name }
        check "region_count #{count_name}: expected #{count_want}, got #{count_got}" do
          count_got == count_want
        end
      when "rect_fill"
        # `rect_fill <x> <y> <w> <h> <rrggbb>`: every pixel of the rectangle is
        # that colour, and the count of those that are not is the evidence
        # (plan 1857 S1d). Written for the transparent corners of a picture
        # sticker's tile: raylib 6.0's GIF decoder (stb_image v2.30) read
        # "restore to previous" frames from before its own buffer and painted
        # foreign pixels there, and a golden "viewed" at full-frame scale
        # did not show them.
        # The locals carry a `rectf_` prefix for the reason `region_ink` gives
        # below: a name another branch also assigns is nilable here.
        rectf_x, rectf_y, rectf_w, rectf_h = parts[1].to_i, parts[2].to_i, parts[3].to_i, parts[4].to_i
        rectf_hex = parts[5]
        rectf_want = RGB.new(rectf_hex[0, 2].to_u8(16), rectf_hex[2, 2].to_u8(16), rectf_hex[4, 2].to_u8(16))
        rectf_off = 0
        rectf_seen = rectf_want
        rectf_h.times do |dy|
          rectf_w.times do |dx|
            next unless @frame.in_bounds?(rectf_x + dx, rectf_y + dy)
            rectf_got = @frame.at(rectf_x + dx, rectf_y + dy)
            next if rectf_got == rectf_want
            rectf_off += 1
            rectf_seen = rectf_got
          end
        end
        check "rect_fill #{rectf_x} #{rectf_y} #{rectf_w} #{rectf_h}: expected every pixel #{rectf_want}, #{rectf_off} differ (one is #{rectf_seen})" do
          rectf_off == 0
        end
      when "region_ink"
        # `region_ink <name>`: every rectangle drawn under `name` holds
        # pixels other than its own most common colour. A recorded region
        # says only that the draw was reached; this says the draw left
        # something on its own background, such as text in a filled field
        # (plan 285 backlog, W7: a field that loses its text with its
        # caret).
        ink_name = parts[1]
        ink_rects = @manifest.regions.select { |r| r.name == ink_name }
        check "region_ink #{ink_name}: no rectangle was drawn under that name" do
          !ink_rects.empty?
        end
        ink_rects.each do |r|
          rx, ry, rw, rh = r.bbox
          # A name no other branch of this method assigns. Named `ratio`,
          # it is the variable the pane-gap and drawer-margin rules set
          # one block out, and under Crystal 1.21.0 the captured block
          # below then reads uninitialised memory instead of this value
          # (measured 2026-10-16: 0.0 here, 6.95e-310 in a reduction).
          region_ink_ratio = @frame.ink_ratio(rx, ry, rw, rh, @frame.most_common(rx, ry, rw, rh))
          check "region_ink #{ink_name} at #{r.bbox}: expected ink on its own background, ink ratio #{region_ink_ratio.round(4)}" do
            region_ink_ratio > 0.0
          end
        end
      when "region_look"
        # `region_look <name> <like>`: every rectangle drawn under `name`
        # has the fill and the ink of the first rectangle drawn under
        # `like` -- its most common colour, and the pixel furthest from
        # that. Written for a disabled raygui control, which has to look
        # like the greyed fields beside it (plan 285 backlog): the
        # binding's `Raygui.disable` called `GuiEnable`, so the control
        # drew in its live colours and nothing pixel-level noticed. A
        # control still in its live colours fails here on its fill, its
        # ink or both. A name with no rectangle fails, so the rule cannot
        # pass by drawing nothing, and so does a rectangle with no ink, on
        # either side: a blank box's ink is its own fill, so two blank
        # boxes would otherwise agree (region-look-selftest.sh). The
        # locals carry this branch's prefix for the reason `region_ink`
        # gives above.
        look_name = parts[1]
        look_like = parts[2]
        look_rects = @manifest.regions.select { |r| r.name == look_name }
        look_ref = @manifest.regions.find { |r| r.name == look_like }
        check "region_look #{look_name}: no rectangle was drawn under that name" do
          !look_rects.empty?
        end
        check "region_look #{look_like}: no rectangle was drawn under that name" do
          !look_ref.nil?
        end
        if look_ref_r = look_ref
          lx, ly, lw, lh = look_ref_r.bbox
          look_ref_fill = @frame.most_common(lx, ly, lw, lh)
          look_ref_ink = @frame.farthest(lx, ly, lw, lh, look_ref_fill)
          check "region_look #{look_like} at #{look_ref_r.bbox}: no ink on its fill #{look_ref_fill}" do
            look_ref_ink != look_ref_fill
          end
          look_rects.each do |r|
            rx, ry, rw, rh = r.bbox
            look_fill = @frame.most_common(rx, ry, rw, rh)
            look_ink = @frame.farthest(rx, ry, rw, rh, look_fill)
            check "region_look #{look_name} at #{r.bbox}: no ink on its fill #{look_fill}" do
              look_ink != look_fill
            end
            check "region_look #{look_name} at #{r.bbox}: fill #{look_fill} ink #{look_ink}, " \
                  "expected #{look_like}'s fill #{look_ref_fill} ink #{look_ref_ink}" do
              look_fill == look_ref_fill && look_ink == look_ref_ink
            end
          end
        end
      when "edge_look"
        # `edge_look <name> bent` or `edge_look <name> straight` -- what an
        # edge looks like (plan 186 slice 13, #250 AC 2: *a bound edge is
        # not perfectly straight and has grain*). Rectangles drawn under
        # `name` that are lines at least 30 px long are read along their
        # length. A bound edge declares its 3 px band beside the rule's own
        # rectangle, so the two kinds are told apart by thickness.
        #
        # `bent` reads the bands (exactly 3 px across): per row (or
        # column), the one pixel furthest from the band's most common
        # colour is the line, and the line must be at two or more places
        # AND take four or more distinct ink values (the grain).
        #
        # `straight` reads the rule's own rectangle (2 px across or less):
        # every row (or column) must be pixel-for-pixel the first. That is
        # the absence control for `bent`, on the same directive: a bound
        # edge's rule rectangle varies along its length and fails it. It
        # reads no neighbouring pixel, so it cannot be fooled by what a
        # pane draws beside the rule.
        #
        # A name with no qualifying rectangle fails either form, so
        # neither can pass by drawing nothing.
        look_edge_name = parts[1]
        look_edge_want = parts[2]
        look_edge_rects = @manifest.regions.select do |r|
          bx, by, bw, bh = r.bbox
          thin = {bw, bh}.min
          r.name == look_edge_name && {bw, bh}.max >= 30 &&
            (look_edge_want == "bent" ? thin == 3 : thin <= 2)
        end
        check "edge_look #{look_edge_name}: no #{look_edge_want == "bent" ? "3 px band" : "thin rule"} at least 30 px long was drawn under that name" do
          !look_edge_rects.empty?
        end
        look_edge_rects.each do |r|
          rx, ry, rw, rh = r.bbox
          edge_fill = @frame.most_common(rx, ry, rw, rh)
          edge_vertical = rh > rw
          edge_places = Set(Int32).new
          edge_inks = Set(RGB).new
          edge_rows = Set(Array(RGB)).new
          (edge_vertical ? ry...(ry + rh) : rx...(rx + rw)).each do |along|
            edge_rows << (edge_vertical ? rx...(rx + rw) : ry...(ry + rh)).map do |across|
              px, py = edge_vertical ? {across, along} : {along, across}
              @frame.in_bounds?(px, py) ? @frame.at(px, py) : edge_fill
            end
            edge_best = nil
            edge_best_d = 0
            (edge_vertical ? rx...(rx + rw) : ry...(ry + rh)).each do |across|
              px, py = edge_vertical ? {across, along} : {along, across}
              next unless @frame.in_bounds?(px, py)
              p = @frame.at(px, py)
              d = (p.r.to_i - edge_fill.r.to_i).abs + (p.g.to_i - edge_fill.g.to_i).abs + (p.b.to_i - edge_fill.b.to_i).abs
              if d > edge_best_d
                edge_best, edge_best_d = {across, p}, d
              end
            end
            if hit = edge_best
              edge_places << hit[0]
              edge_inks << hit[1]
            end
          end
          edge_bent = edge_places.size >= 2 && edge_inks.size >= 4
          check "edge_look #{look_edge_name} at #{r.bbox}: expected #{look_edge_want}, " \
                "line at #{edge_places.size} place(s) with #{edge_inks.size} ink value(s), " \
                "#{edge_rows.size} distinct row(s)" do
            case look_edge_want
            when "bent"     then edge_bent
            when "straight" then edge_rows.size == 1
            else                 false
            end
          end
        end
      when "region_above"
        # `region_above <upper> <lower>`: every rectangle drawn under
        # `upper` ends at or above the top of every rectangle under
        # `lower`, such as the import preview's lines and its buttons
        # (plan 412 PREVIEWOVERFLOW). A name with no rectangle fails, so
        # the rule cannot pass by drawing nothing.
        above_upper = @manifest.regions.select { |r| r.name == parts[1] }
        above_lower = @manifest.regions.select { |r| r.name == parts[2] }
        check "region_above #{parts[1]}: no rectangle was drawn under that name" { !above_upper.empty? }
        check "region_above #{parts[2]}: no rectangle was drawn under that name" { !above_lower.empty? }
        above_top = above_lower.map { |r| r.bbox[1] }.min? || 0
        above_upper.each do |r|
          check "region_above #{parts[1]} at #{r.bbox} reaches y=#{r.bbox[1] + r.bbox[3]}, below the top of #{parts[2]} (y=#{above_top})" do
            r.bbox[1] + r.bbox[3] <= above_top
          end
        end
      when "region_within"
        # `region_within <inner> <outer>`: every rectangle drawn under
        # `inner` lies wholly inside one rectangle drawn under `outer`,
        # such as a field's text and caret inside the field's box (plan
        # 285 backlog: an address longer than the Serve field drew past
        # the box). A name with no rectangle fails, so the rule cannot
        # pass by drawing nothing. The locals carry this branch's prefix
        # for the reason `region_ink` gives above.
        within_inner_name = parts[1]
        within_outer_name = parts[2]
        within_inner = @manifest.regions.select { |r| r.name == within_inner_name }
        within_outer = @manifest.regions.select { |r| r.name == within_outer_name }
        check "region_within #{within_inner_name}: no rectangle was drawn under that name" do
          !within_inner.empty?
        end
        check "region_within #{within_inner_name} #{within_outer_name}: no rectangle was drawn under #{within_outer_name}" do
          !within_outer.empty?
        end
        within_inner.each do |within_r|
          wix, wiy, wiw, wih = within_r.bbox
          within_inside = within_outer.any? do |within_o|
            wox, woy, wow, woh = within_o.bbox
            wix >= wox && wiy >= woy && wix + wiw <= wox + wow && wiy + wih <= woy + woh
          end
          check "region_within #{within_inner_name} at #{within_r.bbox} is not inside any " \
                "#{within_outer_name} (#{within_outer.map(&.bbox).join(", ")})" do
            within_inside
          end
        end
      when "region"
        # `region <name> <x> <y> <w> <h>` -- one declared region, by
        # name, with the rectangle it claimed.
        #
        # The global "nothing is drawn outside the declared regions"
        # invariant only ever reads the *union* of these, so it is
        # satisfied equally well by an honest declaration and by a
        # generous box drawn around whatever was going wrong. This is
        # what makes a declaration cost something: the numbers are in the
        # expectation file, so widening a region to make a failure go
        # away shows up as an edit here rather than as silence.
        #
        # Added with ticket #174, whose whole subject is a panel that was
        # *assumed* to be inside a region rather than declared to be.
        # Its three scenarios use it twice each -- once on `tree`, which
        # is how a frame proves the divider really is at the splitter's
        # minimum, and once on the panel, whose right edge past the tree
        # region's is the crossing itself, written as a number.
        #
        # **A name can emit several rectangles** (ADR-0024 §1: a target id
        # names a *set* -- one caret per cursor, one guidance mark per
        # marked row, one `drawer.filter` per wrapped row), and this used
        # to read only the first. Now the Nth `region <name>` line of a
        # file asserts the Nth rectangle that name emits, in emission
        # order, and `#region_counts` requires one line per rectangle.
        # A file that states rectangle 1 of 2 fails rather than passing
        # over rectangle 2 (#250 AC 8). The number of lines is
        # therefore a fact about the scenario's fixture, and moves with it.
        #
        # The members are selected here with the same predicate as
        # `Regions.all_named` (`ui/src/burl_ui/regions.cr`), not by
        # calling it: this file deliberately depends on nothing but the
        # stdlib (see the header), and the reader is one `select`.
        want_name = parts[1]
        want_bbox = parts[2..5].map(&.to_i)
        members = @manifest.regions.select { |r| r.name == want_name }
        nth = @region_lines[want_name]? || 0
        @region_lines[want_name] = nth + 1
        got_region = members[nth]?
        got_desc = if region = got_region
                     region.bbox.to_s
                   elsif members.empty?
                     "no such region (have: #{@manifest.regions.map(&.name).uniq.join(", ")})"
                   else
                     "no rectangle #{nth + 1} (the name emits #{members.size})"
                   end
        check "expected region #{want_name} rectangle #{nth + 1} at #{want_bbox}, got #{got_desc}" do
          !got_region.nil? && got_region.not_nil!.bbox == want_bbox
        end
      when "covered_by_design"
        # `covered_by_design <name> <panel> <count>`: this frame hides
        # <count> rectangles of <name>, wholly or in part, under the
        # covering panel on purpose. Judged by `#coverings`, which fails
        # the line when the frame covers a different number of them, none
        # included.
        stated = parts[3]?.try(&.to_i?)
        if parts.size == 4 && stated && stated > 0
          @covered_by_design << {parts[1], parts[2], stated, "#{path}:#{lineno}"}
        else
          @checked += 1
          @failures << "#{path}:#{lineno}: covered_by_design takes <name> <panel> <count>, got #{line.inspect}"
        end
      when "overlay"
        # `overlay <name> <x> <y> <w> <h>`, or `overlay none` -- the one
        # floating panel this frame reports as covering it.
        #
        # **A different question from `region` above, and #514 is what
        # the difference cost.** A `region` is a rectangle with ink in
        # it; this is the app's own answer to "what is on top". Every
        # painting panel is declared both ways, and both read the same
        # `*_bounds` method so they cannot disagree about *where* -- but
        # nothing compared *membership*, and `Mode::MergePreview` was
        # declared a region and was absent from `App#modal_overlay`. The
        # region satisfied the "no ink outside the declared regions"
        # rule, so the one loud consumer was fed through the other door
        # while four quiet ones were told no panel was up.
        #
        # **The field's readers are why it could stay wrong.** It drives
        # link containment, `pane_gap_clear`'s banding and the footer
        # fit, and every one of those *relaxes* an assertion when a
        # panel is present. A field whose only readers skip work when it
        # is set reads as fine while it is null. Naming it in an
        # expectation file is what makes it cost an edit.
        if parts[1]? == "none"
          got = @manifest.overlay.try { |o| "#{o.name} at #{o.bbox}" } || "none"
          check "expected no overlay, got #{got}" { @manifest.overlay.nil? }
        else
          want_name = parts[1]
          want_bbox = parts[2..5].map(&.to_i)
          got_overlay = @manifest.overlay
          got_desc = got_overlay.try { |o| "#{o.name} at #{o.bbox}" } || "none"
          check "expected overlay #{want_name} at #{want_bbox}, got #{got_desc}" do
            if o = got_overlay
              o.name == want_name && o.bbox == want_bbox
            else
              false
            end
          end
        end
      when "tree_tooltip"
        # `tree_tooltip none`, `tree_tooltip row <N> at <x> <y> <w> <h>`,
        # `tree_tooltip lines <K>`, or `tree_tooltip line <k> <text>` (the
        # rest of the line, `k` from 0): the tree row tooltip this frame
        # drew (plan 285, BUG TOOLTIP).
        tt_tip = @manifest.tree_tooltip
        tt_got = tt_tip.try { |t| "row #{t.row} at #{t.bbox}, #{t.lines.size} line(s)" } || "none"
        case parts[1]?
        when "none"
          check "expected no tree tooltip, got #{tt_got}" { tt_tip.nil? }
        when "row"
          tt_row = parts[2].to_i
          tt_bbox = parts[4..7].map(&.to_i)
          check "expected the tree tooltip on row #{tt_row} at #{tt_bbox}, got #{tt_got}" do
            !tt_tip.nil? && tt_tip.row == tt_row && tt_tip.bbox == tt_bbox
          end
        when "lines"
          tt_count = parts[2].to_i
          check "expected the tree tooltip in #{tt_count} line(s), got #{tt_got}" do
            !tt_tip.nil? && tt_tip.lines.size == tt_count
          end
        when "line"
          tt_k = parts[2].to_i
          tt_want = line.split(' ', 4)[3]? || ""
          tt_have = tt_tip.try(&.lines[tt_k]?)
          check "expected tree tooltip line #{tt_k} #{tt_want.inspect}, got #{tt_have.inspect}" do
            tt_have == tt_want
          end
        else
          check "unknown tree_tooltip expectation #{line.inspect}" { false }
        end
      when "bad_dates"
        # `bad_dates none`, or each marked value in drawing order.
        bad_date_want = parts[1]? == "none" ? [] of String : parts[1..]
        check "expected waves under #{bad_date_want}, got #{@manifest.bad_dates}" { @manifest.bad_dates == bad_date_want }
      when "bad_date_box"
        # `bad_date_box none`, or the sentence in the open box.
        bb_want = parts[1]? == "none" ? nil : line.split(' ', 2)[1]?
        check "expected the bad date box #{bb_want.inspect}, got #{@manifest.bad_date_box.inspect}" { @manifest.bad_date_box == bb_want }
      when "author_card"
        # `author_card none`, `author_card at <x> <y> <w> <h>`, `author_card
        # tone <ink|amber|grey>`, `author_card detail_tone <tone>`, `author_card lines <K>`, `author_card line
        # <k> <text>` (the rest of the line, `k` from 0), or `author_card rows
        # <K>`, the rows drawn once its lines wrap: the changes view's author
        # card this frame drew (plan 411, ID1-NAMES).
        ac_card = @manifest.author_card
        ac_got = ac_card.try { |c| "#{c.tone} at #{c.bbox}, #{c.lines.inspect}" } || "none"
        case parts[1]?
        when "none"
          check "expected no author card, got #{ac_got}" { ac_card.nil? }
        when "at"
          ac_bbox = parts[2..5].map(&.to_i)
          check "expected the author card at #{ac_bbox}, got #{ac_got}" do
            !ac_card.nil? && ac_card.bbox == ac_bbox
          end
        when "tone"
          check "expected the author card in #{parts[2]?}, got #{ac_got}" do
            !ac_card.nil? && ac_card.tone == parts[2]?
          end
        when "detail_tone"
          # `author_card detail_tone <ink|amber|grey|green>`: the colour of every
          # line under the first, when the card draws them apart from it (the
          # alias card's grey detail, ID1-ALIAS-2).
          check "expected the author card's detail lines in #{parts[2]?}, got #{ac_card.try(&.detail_tone) || "the same tone"}" do
            !ac_card.nil? && ac_card.detail_tone == parts[2]?
          end
        when "lines"
          ac_count = parts[2].to_i
          check "expected the author card in #{ac_count} line(s), got #{ac_got}" do
            !ac_card.nil? && ac_card.lines.size == ac_count
          end
        when "rows"
          ac_rows = parts[2].to_i
          check "expected the author card in #{ac_rows} drawn row(s), got #{ac_card.try(&.rows.size) || "none"}" do
            !ac_card.nil? && ac_card.rows.size == ac_rows
          end
        when "last_row"
          # `author_card last_row <text>`: the last row the card drew, whole
          # (plan 411: a card cut short keeps the copy's short id).
          ac_want = line.split(' ', 3)[2]? || ""
          ac_last = ac_card.try(&.rows.last?).try(&.[0]) || "none"
          check "expected the author card's last row #{ac_want.inspect}, got #{ac_last.inspect}" do
            ac_last == ac_want
          end
        when "last_row_ends"
          # `author_card last_row_ends <text>`: the last row ends in `text`,
          # for a width where how much of the host fits is the font's say.
          ac_want = line.split(' ', 3)[2]? || ""
          ac_last = ac_card.try(&.rows.last?).try(&.[0]) || "none"
          check "expected the author card's last row to end #{ac_want.inspect}, got #{ac_last.inspect}" do
            ac_last.ends_with?(ac_want)
          end
        when "line"
          ac_k = parts[2].to_i
          ac_want = line.split(' ', 4)[3]? || ""
          ac_have = ac_card.try(&.lines[ac_k]?)
          check "expected author card line #{ac_k} #{ac_want.inspect}, got #{ac_have.inspect}" do
            ac_have == ac_want
          end
        else
          check "unknown author_card expectation #{line.inspect}" { false }
        end
      when "launch_requested"
        # `launch_requested none`, or `launch_requested <args>` (the rest of
        # the line): some request this session made ends in those
        # arguments. The command is matched by its end because it is the
        # binary's store path, which changes with every build (plan 285, BUG
        # AWAYREADERS).
        lr_got = @manifest.launch_requests
        lr_want = line.split(' ', 2)[1]? || ""
        if lr_want == "none"
          check "expected no launch requests, got #{lr_got.inspect}" { lr_got.empty? }
        else
          check "expected a launch request ending #{lr_want.inspect}, got #{lr_got.inspect}" do
            lr_got.any? { |r| r == lr_want || r.ends_with?(" #{lr_want}") }
          end
        end
      when "pane_gap_clear"
        # **Nothing reaches the strip between the outline column and the
        # body pane.** Every other rule in this file asserts that ink
        # *is* somewhere; this is the only one that asserts ink is
        # *not*, which is what a clipping bug needs.
        #
        # The strip is derived from the manifest rather than written
        # into the expectation file, so it stays true when the splitter
        # moves: from two pixels past the `tree` region's right edge
        # (the divider rasterises into that last column -- the
        # empty-state check above documents the same two-pixel inset and
        # for the same reason) up to the `body` region's left edge.
        #
        # Deliberately not a check that runs on every scenario. The
        # modal overlays -- settings, the file browser, the context menu
        # -- are floating surfaces that legitimately span both panes and
        # cross this strip, so a global version would have to carry a
        # list of exempt modes, and a list like that goes stale
        # silently. Naming it per scenario keeps it honest.
        tree = @manifest.regions.find { |r| r.name == "tree" }
        body = @manifest.regions.find { |r| r.name == "body" }
        if tree && body
          tx, _, tw, th = tree.bbox
          bx, _, _, _ = body.bbox
          gap_x = tx + tw + 1
          gap_w = bx - gap_x
          if gap_w > 0
            ratio = @frame.ink_ratio(gap_x, 0, gap_w, th, @manifest.background)
            check "pane gap x=#{gap_x}..#{gap_x + gap_w - 1} should be clear (ink ratio #{ratio.round(4)})" do
              ratio == 0.0
            end
          else
            check "pane gap has positive width (got #{gap_w})" { false }
          end
        else
          check "pane_gap_clear needs both the tree and body regions" { false }
        end
      when "drawer_margin_clear"
        # `drawer_margin_clear <margin>` -- **nothing in the search
        # strip is drawn left of its own margin** (#517).
        #
        # The second rule in this file that asserts ink is *absent*,
        # and for the same kind of bug `pane_gap_clear` exists for: a
        # right-anchored element and a floored one, each placed without
        # reference to the other, can be driven into each other by a
        # narrow enough window, and the visible end of that is
        # something walking off the left edge. Measured at 500x300
        # before the fix, the status line was drawn from **x=7** with
        # `TEXT_X` at 10, straight across the `in:` label and the whole
        # `in:` field.
        #
        # Why this rather than a rectangle comparison: `Save as
        # view...`, the `x` and the status have no manifest rectangles
        # of their own, deliberately -- a region is a surface a shader
        # binds to, not a test hook, and `app_regions.cr` says so where
        # it declines to give them one. This asks the frame instead,
        # which is the authority the source is not and needs nothing
        # added to the manifest.
        #
        # **The band starts one pixel below the strip's top**, because
        # `#draw_search_drawer` rules a full-width 1px line there and a
        # margin test that included it could never pass. Same shape as
        # the two-pixel inset `pane_gap_clear` documents above.
        #
        # It has no standing on a frame with no drawer and says so
        # rather than passing: an absence measured over nothing is
        # #205's shape.
        drawer = @manifest.regions.find { |r| r.name == "drawer" }
        if drawer
          _, dy, _, dh = drawer.bbox
          margin = parts[1].to_i
          ratio = @frame.ink_ratio(0, dy + 1, margin, dh - 1, @manifest.background)
          check "the drawer's left margin x=0..#{margin - 1} should be clear " \
                "(ink ratio #{ratio.round(4)})" do
            ratio == 0.0
          end
        else
          check "drawer_margin_clear needs the drawer region" { false }
        end
      when "body_right_margin"
        # `body_right_margin <max_gap>` -- **the body's text reaches its
        # pane's right edge**, to within `max_gap` pixels.
        #
        # Burl ticket #209's acceptance criterion, as a measurement of
        # the frame rather than a claim about the code. What it catches
        # is the bug that ticket was filed for: the editing view divided
        # the pane width by an *average* glyph width and wrapped on the
        # quotient as a column count, so a paragraph of ordinary
        # lowercase prose -- narrower per character than that average --
        # ran out of columns while its pixels were still a sixth of the
        # pane short of the edge. The result was a right margin several
        # times the left one, with nothing in the manifest to say so:
        # every line break was where the layout said it should be, and
        # the layout was wrong.
        #
        # The measurement is the right-most inked pixel anywhere in the
        # `body` region, i.e. the *longest* row rather than every row.
        # That is the only form the assertion can honestly take. Greedy
        # word wrap always leaves the width of the next word unused at
        # the end of a row, so no individual row is obliged to reach the
        # edge -- but across a paragraph of short words at least one
        # will get close, and under the old estimate none of them could.
        # Choose the scenario's text accordingly, and choose `max_gap`
        # from the longest word in it.
        body = @manifest.regions.find { |r| r.name == "body" }
        if body
          bx, by, bw, bh = body.bbox
          max_gap = parts[1].to_i
          right = @frame.rightmost_ink(bx, by, bw, bh, @manifest.background)
          gap = right ? (bx + bw - 1 - right) : bw
          check "body ink should stop within #{max_gap}px of the pane's right edge " \
                "(x=#{bx + bw - 1}), stopped #{gap}px short" do
            gap <= max_gap
          end
        else
          check "body_right_margin needs the body region" { false }
        end
      when "rename_text"
        # Rest of line unquoted, and "none" for the empty field, the same
        # convention `row N title` and `body_text` use.
        want_text = line.split(' ', 2)[1]? || ""
        want_text = "" if want_text == "none"
        check "expected rename field #{want_text.inspect}, got #{@manifest.rename_text.inspect}" do
          @manifest.rename_text == want_text
        end
      when "field_text"
        # The hand-built field with the keyboard, whichever mode is up
        # (#188). Rest of line unquoted and "none" for the empty field,
        # the same convention `rename_text` above uses.
        want_text = line.split(' ', 2)[1]? || ""
        want_text = "" if want_text == "none"
        check "expected field text #{want_text.inspect}, got #{@manifest.field_text.inspect}" do
          @manifest.field_text == want_text
        end
      when "field_caret"
        # The assertion a golden structurally cannot make. A caret is
        # two pixels of drawn geometry -- there is no glyph for one, the
        # font atlas holds raylib's 95 ASCII defaults and nothing else
        # -- so a caret in the wrong place is a two-pixel image diff
        # indistinguishable from noise. This is the model saying where
        # it meant to be.
        want_caret = parts[1].to_i
        check "expected caret at #{want_caret}, got #{@manifest.field_caret}" do
          @manifest.field_caret == want_caret
        end
      when "field_selection"
        # `field_selection <from> <to>`, or `field_selection none`.
        # Normalised, because the anchor and the caret can be either way
        # round and "characters 2 to 5 are selected" is one fact rather
        # than two.
        # Distinct local names, not `want`/`got`, and that is not
        # style: every branch of this `case` shares one method scope, so
        # a `want` assigned here is the *same cell* another branch's
        # `want` writes, and Crystal unions their types rather than
        # complaining. HANDOFF records the same shape biting this file
        # once already.
        sel_caret, sel_anchor = @manifest.field_caret, @manifest.field_anchor
        got_selection = sel_caret == sel_anchor ? nil : {
          Math.min(sel_caret, sel_anchor), Math.max(sel_caret, sel_anchor),
        }
        want_selection = parts[1]? == "none" ? nil : {parts[1].to_i, parts[2].to_i}
        check "expected selection #{want_selection.inspect}, got #{got_selection.inspect}" do
          got_selection == want_selection
        end
      when "rename_select_all"
        # The assertion that a golden cannot make: a coloured rectangle
        # behind the title is a fact about pixels, "the next keystroke
        # replaces this" is a fact about the model.
        want_flag = parts[1] == "true"
        check "expected rename_select_all #{want_flag}, got #{@manifest.rename_select_all}" do
          @manifest.rename_select_all == want_flag
        end
      when "body_text"
        # Rest of line, unquoted, so a body may contain spaces -- same
        # convention `row N title` uses. "none" spells the empty body,
        # which would otherwise be an invisible trailing token.
        #
        # Split off the keyword rather than re-joining tokens, unlike
        # every other rule here: a note body's *exact* whitespace is
        # content (two spaces are what indent a nested markdown list),
        # and `parts.join(' ')` silently collapses runs of it. Likewise
        # a literal `\n` in the expectation means a real newline -- the
        # DSL is one rule per line, so a multi-line body is otherwise
        # inexpressible, and a markdown or todo.txt fixture is nothing
        # but multi-line.
        #
        # A name used in no other branch: `want` is assigned an `Int32`
        # by the `rows`/`selected` branches, and Crystal unions a local
        # across every assignment in the method, so reusing it here makes
        # this an `(Int32 | String)` and `#gsub` stops compiling.
        body_want = line.split(' ', 2)[1]? || ""
        body_want = "" if body_want == "none"
        body_want = body_want.gsub("\\n", "\n")
        check "expected body text #{body_want.inspect}, got #{@manifest.body_text.inspect}" do
          @manifest.body_text == body_want
        end
      when "guidance_edit"
        # The guidance editor's buffer, spelled like `body_text`: rest of
        # line, `\n` for a newline, `none` for empty. Added for the
        # clipboard gestures the box shares with the body editor, whose
        # effect is on text the frame shows only as pixels.
        guidance_want = line.split(' ', 2)[1]? || ""
        guidance_want = "" if guidance_want == "none"
        guidance_want = guidance_want.gsub("\\n", "\n")
        check "expected guidance editor text #{guidance_want.inspect}, got #{@manifest.guidance_edit.inspect}" do
          @manifest.guidance_edit == guidance_want
        end
      when "guidance_carets"
        # `guidance_carets <row>:<col> ...` -- every caret the box drew,
        # in drawing order, or `none`. Rows count from the top of the
        # whole block and columns into the drawn row. A caret is two
        # pixels, so one drawn on the wrong row is a golden diff nobody
        # reads (BUG GUIDECARET). A manifest without the field fails
        # rather than reading as no caret.
        want_carets = parts[1..].reject { |p| p == "none" }.map do |p|
          r, c = p.split(':')
          {r.to_i, c.to_i}
        end
        got_carets = @manifest.guidance_carets
        check "expected guidance_carets #{want_carets}, got #{got_carets.inspect}" do
          got_carets == want_carets
        end
      when "rich_toolbar"
        # `rich_toolbar bold:on italic:mixed color-red:off color-blue:off`
        # -- what the four buttons SAY, in row order (#102, criterion 5
        # of #3). `rich_toolbar none` spells "the strip is not drawn",
        # the same convention `format none` below uses for its empty
        # value.
        #
        # The assertion a golden cannot make. A golden witnesses the lit
        # The assertion a golden cannot make: a golden witnesses the lit
        # bar but cannot name the button. It does NOT separate "lit
        # because the caret is in a bold run" from "lit because a bold is
        # queued" -- both are `bold:on` here, as they are both one lit
        # bar there. `rich_pending` below is the field that separates
        # them, and this comment said otherwise until the scenario that
        # needed it was written.
        # a frame lighting the wrong one fails with the answer in the
        # message.
        #
        # **`none` is not `all off`.** A frame with no strip and a frame
        # whose every button is off are different claims, and collapsing
        # them would let a scenario that stopped drawing the toolbar keep
        # passing a rule about its buttons.
        want_toolbar = parts[1] == "none" ? "" : parts[1..].join(" ")
        check "expected rich_toolbar #{want_toolbar.inspect}, " \
              "got #{@manifest.rich_toolbar.inspect}" do
          @manifest.rich_toolbar == want_toolbar
        end
      when "rich_pending"
        # `rich_pending bold=on` -- the style QUEUED at the caret, or
        # `rich_pending none` for nothing queued (#102).
        #
        # This is the feature's own state and the only field that can
        # fail when it stops working. `rich_toolbar bold:on` above is
        # satisfied by a caret sitting in a bold run, so a scenario
        # asserting only that would pass on a build where pressing B
        # with no selection did nothing at all -- which is precisely the
        # behaviour #102 exists to change.
        #
        # `bold=off` is a value, not an absence: two presses at a caret
        # inside a bold run queue an explicit false so the next character
        # is not bold. `none` is the absence.
        want_pending = parts[1] == "none" ? "" : parts[1..].join(" ")
        check "expected rich_pending #{want_pending.inspect}, " \
              "got #{@manifest.rich_pending.inspect}" do
          @manifest.rich_pending == want_pending
        end
      when "format"
        # The body pane's `notes.format` (ticket #2). One token, no
        # spaces to worry about -- the four values are a closed set
        # schema.sql's CHECK owns. `format none` spells "no note
        # selected", the same convention `body_text` and `row N marker`
        # use for their empty value.
        #
        # This is the assertion a golden cannot make on its own: a
        # switched note is the same text in the same place drawn by a
        # different renderer, so the pixels change but nothing about them
        # says *which* format was asked for.
        want_format = parts[1] == "none" ? "" : parts[1]
        check "expected format #{want_format.inspect}, got #{@manifest.format.inspect}" do
          @manifest.format == want_format
        end
      when "extension"
        # The selected note's `notes.extension` (ticket #160). One
        # token, and `extension none` spells "this note has none" -- the
        # same convention `format none`, `body_text` and `row N marker`
        # use for their empty value.
        #
        # This is the assertion a golden cannot make on its own, and for
        # a sharper reason than `format`'s: an extension changes which
        # keyword table coloured the buffer and nothing else, so two
        # frames that differ only in `.py` versus `.cr` are the same
        # glyphs in the same places with a handful of them a different
        # colour. A rule that names the value says which language was
        # asked for; the pixels only say that something was.
        want_extension = parts[1] == "none" ? "" : parts[1]
        check "expected extension #{want_extension.inspect}, got #{@manifest.extension.inspect}" do
          @manifest.extension == want_extension
        end
      when "view"
        # The selected note's `notes.view` (ticket #325). One token, and
        # `view none` spells "this note is in its format's own
        # rendering" -- the same convention `format none` and
        # `extension none` use one arm up.
        #
        # This is the assertion a golden cannot make on its own, and it
        # is the sharpest of the three for the reason #325 exists: a
        # view rewrites no text, moves no row and changes no colour
        # table, so the *only* difference between two frames is where
        # things were put. `body_drawn` beside this rule says the layout
        # moved; this rule says which view was asked for. Neither on its
        # own separates "the matrix was chosen" from "the renderer
        # changed its mind", and the pair does.
        want_view = parts[1] == "none" ? "" : parts[1]
        check "expected view #{want_view.inspect}, got #{@manifest.view.inspect}" do
          @manifest.view == want_view
        end
      when "drag_target"
        # Which rows the tree's held drop visual describes, as
        # `drag_target line 2 parent 1`, or `drag_target none` for a
        # frame with no reparent drag. Either half takes `none` in place
        # of an index -- `drag_target line 6 parent none` is a drop at
        # root. #508.
        #
        # An optional `depth N` asserts the depth the drop asks for,
        # as `drag_target line 7 parent 3 depth 3` (#139). The built-in
        # invariant then checks the line starts where a title at that
        # depth does, so the pair says the pointer picked the depth the
        # line shows.
        #
        # **Row indices only; this rule cannot name a `y`.** The pixel
        # positions are in the manifest and the built-in invariant checks
        # them against each row's own band, which is the comparison #507
        # broke. Letting a `.rules` file pin `line_y 83` would put a
        # third copy of the placement arithmetic in the corpus, spread
        # across every expectations file that asserts a drag rather than
        # the two expressions in the source, and guarantee the next band
        # change expires all of them at once.
        #
        # (That sentence named the corpus size when it was written, and
        # was wrong within the day. A count is a fact about the world and
        # expires; "every file that asserts a drag" is a fact about the
        # rule and does not.)
        #
        # So what this rule is for is making the invariant answerable. It
        # asserts the drop visual was drawn *at all* and that it found
        # the rows the gesture meant -- without which a scenario can stop
        # being about a drag, keep matching its golden, and leave the
        # invariant passing over nothing.
        # Read by keyword rather than by position, so `drag_target none`
        # and `drag_target line 6 parent none` are the same grammar as
        # the full form rather than three shapes to keep in step. A
        # keyword that is absent and one whose value is `none` mean the
        # same thing here, which is what lets the short form exist.
        # Named `drag_target_want` rather than `want`: every arm of this
        # `case` shares one scope, so a bare `want` unions with the other
        # branches' and the compiler rejects the call rather than the
        # shadowing. Cheap to hit, cheap to avoid, and invisible until
        # you build.
        drag_target_want = ->(half : String) do
          at = parts.index(half)
          at ? parts[at + 1]?.try(&.to_i?) : nil
        end
        want_line = drag_target_want.call("line")
        want_parent = drag_target_want.call("parent")
        got_dt = @manifest.drag_target
        if got_dt.nil?
          # The manifest has no `drag_target` key, which means a burl
          # older than #508 rendered it -- not that no drag was drawn.
          # Refused rather than read as `none`, because `drag_target
          # none` passing against a binary that never measured the thing
          # is an assertion that cannot fail.
          check "drag_target asserted, but the manifest has no such " \
                "field (rendered by a burl predating #508)" { false }
        else
          got_line = got_dt.line.try(&.row)
          got_parent = got_dt.parent.try(&.row)
          check "expected drag target line #{want_line.inspect} parent #{want_parent.inspect}, " \
                "got line #{got_line.inspect} parent #{got_parent.inspect}" do
            got_line == want_line && got_parent == want_parent
          end
          if parts.includes?("depth")
            want_depth = drag_target_want.call("depth")
            got_depth = got_dt.line.try(&.depth)
            check "expected drag target depth #{want_depth.inspect}, got #{got_depth.inspect}" do
              !want_depth.nil? && got_depth == want_depth
            end
          end
        end
      when "lifted"
        # Which tree row the frame drew raised by a hold (Open 365), as
        # `lifted 4`, or `lifted none`. Drawn rather than meant: the
        # draw loop records the row it raised.
        want_lifted = parts[1]? == "none" ? nil : parts[1]?.try(&.to_i?)
        if !@manifest.tree_lifted_present
          check "lifted asserted, but the manifest has no tree_lifted " \
                "field (rendered by a burl predating Open 365)" { false }
        else
          got_lifted = @manifest.tree_lifted
          check "expected lifted row #{want_lifted.inspect}, got #{got_lifted.inspect}" do
            got_lifted == want_lifted
          end
        end
      when "drag_copy"
        # Where the carried copy sits against the pointer (Open 365), as
        # `drag_copy grab 96 9` -- the pointer minus the card's drawn
        # top-left, which Paul's ruling says stays the grab point however
        # the tree scrolls -- or `drag_copy none` for a frame with no
        # copy. Relative on purpose: a rule naming the card's absolute
        # position would restate the pointer.
        if !@manifest.drag_copy_present
          check "drag_copy asserted, but the manifest has no drag_copy " \
                "field (rendered by a burl predating Open 365)" { false }
        elsif parts[1]? == "none"
          check "expected no drag copy, got #{@manifest.drag_copy.inspect}" { @manifest.drag_copy.nil? }
        else
          want_grab = {parts[2]?.try(&.to_i?), parts[3]?.try(&.to_i?)}
          got_copy = @manifest.drag_copy
          got_grab = got_copy ? {got_copy[2] - got_copy[0], got_copy[3] - got_copy[1]} : nil
          check "expected drag copy grab #{want_grab.inspect}, got #{got_grab.inspect} (copy #{got_copy.inspect})" do
            got_grab == want_grab
          end
        end
      when "boards"
        # Plan 1009's boards as drawn: `boards Todo[a; b] Doing[c]`, each
        # column with its cards in drawn order, boards joined by ` || `,
        # and `none` for a note that drew none. Rest of line, exact, as
        # `hint` is: a reorder that put a card one place off would draw a
        # plausible board, and only the order says which.
        boards_want = line.split(' ', 2)[1]? || ""
        boards_want = "" if boards_want == "none"
        check "boards: expected #{boards_want.inspect}, got #{@manifest.boards.inspect}" do
          @manifest.boards == boards_want
        end
      when "board_drag"
        # The line under a board mid-drag, which is where a release would
        # drop (`board_drag moving 1 card to Done, above "x" - ...`), or
        # `board_drag none` with no drag in progress. Rest of line, exact.
        drag_want = line.split(' ', 2)[1]? || ""
        drag_want = "" if drag_want == "none"
        check "board_drag: expected #{drag_want.inspect}, got #{@manifest.board_drag.inspect}" do
          @manifest.board_drag == drag_want
        end
      when "matrix_drag"
        # Which quadrant #325's drag would drop into (`matrix_drag do`),
        # or `matrix_drag none` for a frame with no drag in progress.
        # One token, on `view none`'s convention directly above.
        #
        # This is the only assertion available *mid-gesture*, and it is
        # the one that matters: nothing has been written yet, so
        # `body_text` is still the before text, and the outline the
        # frame draws says a target was marked without saying which
        # quadrant the hit test decided on. A drop test that had drifted
        # one row would mark the band next door, which is a picture that
        # looks entirely plausible.
        want_drag = parts[1] == "none" ? "" : parts[1]
        check "expected matrix_drag #{want_drag.inspect}, " \
              "got #{@manifest.matrix_drag.inspect}" do
          @manifest.matrix_drag == want_drag
        end
      when "matrix_scroll"
        # `matrix_scroll <quadrant> <rows>` -- how far one of #332's
        # four cells is scrolled. Named one quadrant at a time rather
        # than as the whole string, because a scenario is nearly always
        # about *one* of them and a rule naming all four would have to
        # be rewritten every time an unrelated cell moved.
        #
        # It is the only way to assert that a wheel did nothing. A
        # gutter, a rule and a header all scroll nothing by decision,
        # and "nothing happened" and "the step was never delivered" are
        # the same photograph -- so `matrix_scroll do 0` after a wheel
        # over the gutter is an assertion and the golden beside it is
        # not.
        #
        # It is also the other half of the header counts. Once a cell is
        # taller than the pane the count beside its name is the only
        # thing on screen saying there is more; this says the app agrees
        # about where in that "more" the reader currently is.
        want_offset = "#{parts[1]} #{parts[2]}"
        check "expected matrix_scroll #{want_offset.inspect}, " \
              "got #{@manifest.matrix_scroll.inspect}" do
          @manifest.matrix_scroll.split(' ').each_slice(2).any? do |pair|
            pair.join(' ') == want_offset
          end
        end
      when "calendar_month"
        # `calendar_month 2026-09` -- which month #374's calendar is
        # showing. One token, on `view none`'s convention.
        #
        # This is the assertion a golden cannot make, and it is the
        # sharpest one this view has: the month is not a function of the
        # note, so nothing in the file, the format or the width says
        # which six weeks are on screen. Paging is the whole of what the
        # wheel does over the grid, and a picture of September and a
        # picture of October are the same *kind* of picture -- the pair
        # `calendar-month` / `calendar-paged` is what separates a page
        # that happened from a header that was relabelled.
        want_month = parts[1]
        check "expected calendar_month #{want_month.inspect}, " \
              "got #{@manifest.calendar_month.inspect}" do
          @manifest.calendar_month == want_month
        end
      when "calendar_scroll"
        # `calendar_scroll <rows>` -- how far #374's agenda is scrolled.
        #
        # `matrix_scroll`'s job one view over, and needed for the same
        # two reasons. A scrolled agenda and a short one are the same
        # photograph; and this is the only way to assert a wheel did
        # nothing, which is exactly what a notch over the *grid* must do
        # to the list underneath it. `calendar_scroll 0` beside a
        # `calendar_month` that moved is the whole statement that the
        # two bands are two gestures.
        want = parts[1].to_i
        check "expected calendar_scroll #{want}, got #{@manifest.calendar_scroll}" do
          @manifest.calendar_scroll == want
        end
      when "guidance_scroll"
        # `guidance_scroll <offset> <total> <visible>` -- #525's box,
        # as numbers rather than as pixels.
        #
        # All three, because the interesting failure is not a wrong
        # offset but a box that was never told it could scroll:
        # `max_offset` is `total - visible`, so an offset of 0 with
        # `total == visible` is a box with no choice, and an offset of
        # 0 with room to move is a wheel that did nothing. Those look
        # identical in a golden and #327 is the precedent -- two
        # `context-wheel:` scenarios several notches apart recorded
        # byte-identical PNGs, silently, until the offset became
        # assertable.
        want_scroll = parts[1..3].map(&.to_i)
        got_scroll = [@manifest.guidance_scroll_offset, @manifest.guidance_scroll_total,
                      @manifest.guidance_scroll_visible]
        check "expected guidance_scroll #{want_scroll}, got #{got_scroll}" do
          got_scroll == want_scroll
        end
      when "settings_guidance"
        # `settings_guidance <message...>` and
        # `settings_guidance_button <label>` -- #525's row in the
        # panel's past-preferences band.
        #
        # Two directives rather than one because they answer different
        # questions: the message is the FILE's state, the button is
        # what pressing it would DO. A rule asserting only the message
        # cannot tell "in force, with a Turn off button" from "in
        # force, with no button because the file carries no guidance".
        want_msg = parts[1..].join(' ')
        check "expected settings_guidance #{want_msg.inspect}, " \
              "got #{@manifest.settings_guidance_message.inspect}" do
          @manifest.settings_guidance_message == want_msg
        end
      when "settings_guidance_button"
        # The empty string asserts NO button, which is the state for a
        # file with no guidance in it -- this panel removes a control
        # with nothing to do rather than greying it.
        want_btn = parts[1..].join(' ')
        check "expected settings_guidance_button #{want_btn.inspect}, " \
              "got #{@manifest.settings_guidance_button.inspect}" do
          @manifest.settings_guidance_button == want_btn
        end
      when "settings_recipe_timer"
        # `settings_recipe_timer <message...>` and
        # `settings_recipe_timer_button <label>` -- plan 430 RECIPE-TIMERS
        # T2's row, under the guidance row and for its reason: the message
        # is this notebook's state on this computer, the button what
        # pressing it would do (empty: no button, a notebook not on disk).
        want_msg = parts[1..].join(' ')
        check "expected settings_recipe_timer #{want_msg.inspect}, " \
              "got #{@manifest.settings_recipe_timer_message.inspect}" do
          @manifest.settings_recipe_timer_message == want_msg
        end
      when "settings_recipe_timer_button"
        want_btn = parts[1..].join(' ')
        check "expected settings_recipe_timer_button #{want_btn.inspect}, " \
              "got #{@manifest.settings_recipe_timer_button.inspect}" do
          @manifest.settings_recipe_timer_button == want_btn
        end
      when "context_scroll"
        # `context_scroll <pixels>` -- how far #327's CONTEXT column is
        # scrolled from the top of its content.
        #
        # The same job `matrix_scroll` does one surface over, and needed
        # for the same reason: **a scrolled column and a short note are
        # the same photograph.** A golden of the CONTEXT column with
        # BACKLINKS missing from the top proves nothing on its own --
        # the note might simply have none -- and the manifest's
        # `backlinks` array reports the *visible window* now, so it
        # cannot settle it either. This is the number that says which.
        #
        # It is also the only way to assert a wheel did **nothing**. A
        # notch over a column with nothing below the fold moves it by
        # decision, not by accident, and "the column did not scroll" and
        # "the step was never delivered" photograph identically --
        # `context_scroll 0` after a wheel is an assertion where the
        # golden beside it is not. That trap cost #332 a run and is
        # written into `matrix_scroll`'s own comment above.
        want = parts[1].to_i
        check "expected context_scroll #{want}, got #{@manifest.context_scroll}" do
          @manifest.context_scroll == want
        end
      when "theme"
        # `theme <id>` -- which scheme the frame drew in (ticket #164),
        # and `custom` for one edited in #166's editor.
        want_theme = parts[1]
        check "expected theme #{want_theme}, got #{@manifest.theme_id}" do
          @manifest.theme_id == want_theme
        end
      when "theme_slot"
        # `theme_slot <n> [#rrggbb]` -- which of the sixteen the theme
        # editor is pointed at, and optionally what colour is in it.
        #
        # **This is the whole of what a theme golden cannot say.** A
        # scheme is nothing but colour: a frame under a changed slot is
        # the same glyphs in the same places, so the PNG proves that
        # *something* moved and this proves *which slot* and *to what*.
        # It is also the only assertion available for a slot burl draws
        # nothing with -- five of the sixteen -- where the pixels of the
        # note beside the panel do not change at all.
        want_slot = parts[1].to_i
        check "expected theme slot #{want_slot}, got #{@manifest.theme_slot}" do
          @manifest.theme_slot == want_slot
        end
        if want_hex = parts[2]?
          # Past the seventeen slots, the inks (plan 1857, theme item 5c).
          slots = @manifest.theme_slots
          got = (want_slot < slots.size ? slots[want_slot]? : @manifest.theme_inks[want_slot - slots.size]?) || "none"
          check "expected slot #{want_slot} to be #{want_hex}, got #{got}" do
            got == want_hex
          end
        end
      when "theme_hex"
        # `theme_hex <text>` -- what is in the editor's hex field, which
        # is *not* the same statement as `theme_slot N #rrggbb`: a
        # half-typed `#c62` is a field with three characters in it and a
        # slot that has not moved, and telling those two apart is the
        # only way to assert that the field applies on the seventh
        # character rather than on the first.
        want_hex_field = parts[1]? == "none" ? "" : (parts[1]? || "")
        check "expected hex field #{want_hex_field.inspect}, got #{@manifest.theme_hex.inspect}" do
          @manifest.theme_hex == want_hex_field
        end
      when "theme_chrome_dark"
        # `theme_chrome_dark <#rrggbb> <#rrggbb|none>` -- the chrome's dark
        # ink, then the `burl01` the scheme set (`none` when it set none
        # and the ink is derived). It is not one of `slots`, so
        # `theme_slot` cannot say it, and a border's grey is otherwise a
        # fact only the golden holds (plan 186 backlog, #250).
        want_dark = parts[1]? || ""
        want_burl01 = parts[2]? == "none" ? "" : (parts[2]? || "")
        check "expected chrome dark ink #{want_dark}, got #{@manifest.theme_chrome_dark.inspect}" do
          @manifest.theme_chrome_dark == want_dark
        end
        check "expected burl01 #{want_burl01.empty? ? "unset" : want_burl01}, got #{@manifest.theme_burl01.empty? ? "unset" : @manifest.theme_burl01}" do
          @manifest.theme_burl01 == want_burl01
        end
      when "stamps"
        # `stamps <list>` or `stamps none` -- the page stickers this frame
        # drew or left waiting, in drawing order, as "<shader> drawn" or
        # "<shader> waiting", with " captioned" when its caption drew too,
        # comma-separated (plan 1857 S1d). A picture
        # sticker's shader is `picture`. The pixels show a sticker that drew;
        # only this says one was there and did not.
        stamps_want = line.split(' ', 2)[1]? || ""
        stamps_got = @manifest.stamps.try(&.join(", "))
        stamps_got = "none" if stamps_got == ""
        check "stamps: expected #{stamps_want}, got #{stamps_got.inspect}" do
          stamps_got == stamps_want
        end
      when "stamp_plays"
        # `stamp_plays <list>` or `stamp_plays none` -- each page sticker the
        # frame drew, in drawing order, as "<shader> playing" or "<shader>
        # resting", comma-separated (plan 1857 REPLAY: a play-once sticker
        # plays again each time it comes on screen). A golden of a GIF's
        # frame cannot say whether it is still playing; this can.
        plays_want = line.split(' ', 2)[1]? || ""
        plays_got = @manifest.stamp_plays.try(&.join(", "))
        plays_got = "none" if plays_got == ""
        check "stamp_plays: expected #{plays_want}, got #{plays_got.inspect}" do
          plays_got == plays_want
        end
      when "stamp_hover", "stamp_ghost"
        # `stamp_hover <shader>|none` -- the sticker whose hover outline and
        # x drew this frame. `stamp_ghost <shader> drawn|<shader>
        # waiting|none` -- the sticker a drag carries, its amber dashes
        # drawn only with it. A sticker waiting for Enable shaders is not on
        # screen, so it has neither (review 2045 item 1 A).
        hg_want = line.split(' ', 2)[1]? || ""
        hg_got = parts[0] == "stamp_hover" ? @manifest.stamp_hover : @manifest.stamp_ghost
        check "#{parts[0]}: expected #{hg_want}, got #{hg_got.inspect}" do
          hg_got == hg_want
        end
      when "ground"
        # `ground <region> <shader> <x> <y> <w> <h>` -- the frame painted
        # `shader` as `region`'s ground over exactly that rectangle (plan
        # 1857 G2). The rectangle is the clip: the pane, or the inside of a
        # panel's border. Several lines may be given; each must be there.
        ground_want = parts[1..].join(' ')
        check "ground: expected #{ground_want.inspect} among #{@manifest.grounds.inspect}" do
          @manifest.grounds.includes?(ground_want)
        end
      when "grounds"
        # `grounds none` -- the frame painted no ground at all: the absence
        # control for `ground`, such as a file whose shaders are not
        # enabled, or a shader not made for grounds.
        check "grounds: expected none, got #{@manifest.grounds.inspect}" do
          parts[1]? == "none" && @manifest.grounds.empty?
        end
      when "text_adapt"
        # `text_adapt <ratio>` or `text_adapt off` -- the Text contrast
        # setting text over grounds was drawn under (plan 1857 TEXT-ADAPT),
        # off also under the `text-adapt-off` step.
        ta_got = @manifest.text_adapt.try(&.to_s) || "off"
        ta_want = parts[1]? || ""
        check "text_adapt: expected #{ta_want}, got #{ta_got}" do
          ta_want == "off" ? @manifest.text_adapt.nil? : @manifest.text_adapt == ta_want.to_f?
        end
      when "adapted", "adapted_contrast", "adapted_step", "adapted_quieter"
        # About the lines of text this frame drew in a changed color over
        # `region`'s ground (the manifest's `adapted`, plan 1857 TEXT-ADAPT):
        # `adapted <region> >0` -- at least one line changed; `none`, none.
        # `adapted_contrast <region> >=<ratio>` -- the changed lines keep,
        #   against the average ground behind each, the contrast their ink
        #   has on the plain page, capped at <ratio>: the median line in
        #   full (0.05 allowed for 8-bit rounding), and every line to within
        #   1.5:1 of its own, which is how far the step between neighbors
        #   (Paul, 1.5:1) may hold a line back near a sharp change.
        # `adapted_step <region> <=<step>` -- lines that started in the same
        #   ink, one after another down the pane, differ by at most <step>.
        # `adapted_quieter <region>` -- a done task's line (base03) never
        #   reads stronger against its ground than the body line (base05)
        #   next to it.
        ad_region = parts[1]? || ""
        ad_lines = @manifest.adapted.map(&.split).select { |a| a.size == 8 && a[0] == ad_region }
        ad_lines.sort_by! { |a| a[2].to_i }
        ad_want = parts[2]? || ""
        case parts[0]
        when "adapted"
          check "adapted #{ad_region}: expected #{ad_want}, got #{ad_lines.size} line(s)" do
            ad_want == "none" ? ad_lines.empty? : !ad_lines.empty?
          end
        when "adapted_contrast"
          ad_cap = ad_want.lchop(">=").to_f? || 0.0
          ad_scores = ad_lines.map do |a|
            ad_need = {ad_cap, Rules.contrast(RGB.hex(a[5]), RGB.new(245, 245, 245))}.min
            Rules.luminance_contrast(Rules.luminance(RGB.hex(a[6])), a[7].to_f) / ad_need
          end
          ad_median = ad_scores.sort[ad_scores.size // 2]? || 0.0
          ad_bad = ad_lines.zip(ad_scores).select { |(_, s)| s < 1.0 / 1.5 - 0.02 }
          check "adapted_contrast #{ad_region}: the median line keeps #{(ad_median * 100).round}% of its target, want 100%" do
            !ad_lines.empty? && ad_median >= 0.99
          end
          check "adapted_contrast #{ad_region}: #{ad_bad.size} line(s) more than a step under their target: #{ad_bad.first(3).map(&.[0].join(' '))}" do
            ad_bad.empty?
          end
        when "adapted_step"
          ad_step = ad_want.lchop("<=").to_f? || 0.0
          ad_worst = 1.0
          ad_lines.group_by { |a| a[5] }.each_value do |same|
            same.each_cons_pair do |a, b|
              ad_worst = {ad_worst, Rules.luminance_contrast(Rules.luminance(RGB.hex(a[6])), Rules.luminance(RGB.hex(b[6])))}.max
            end
          end
          check "adapted_step #{ad_region}: the widest step between lines is #{ad_worst.round(3)}:1, want <= #{ad_step}" do
            !ad_lines.empty? && ad_worst <= ad_step + 0.02
          end
        else
          ad_loud = ad_lines.select(&.[5].==("#828282")).select do |m|
            body = ad_lines.select(&.[5].==("#505050")).min_by? { |b| (b[2].to_i - m[2].to_i).abs }
            body && Rules.luminance_contrast(Rules.luminance(RGB.hex(m[6])), m[7].to_f) >
              Rules.luminance_contrast(Rules.luminance(RGB.hex(body[6])), body[7].to_f) + 0.01
          end
          check "adapted_quieter #{ad_region}: #{ad_loud.size} done line(s) read stronger than the body line beside them" do
            ad_loud.empty?
          end
        end
      when "bind_paints"
        # `bind_paints <text>` or `bind_paints none` -- the bind panel's
        # line under "current:", which says what a panel binding paints
        # (REVIEW 2047 item 4 B). Fails while the panel is not up.
        paints_want = line.split(' ', 2)[1]? || "none"
        check "bind_paints: expected #{paints_want.inspect}, got #{@manifest.bind_paints.inspect}" do
          @manifest.bind_paints == paints_want
        end
      when "same_as", "same_as_outside_grounds", "same_as_outside_adapted"
        # `same_as <scenario>` -- this frame is that scenario's golden at
        # every pixel. `same_as_outside_grounds <scenario>` -- at every
        # pixel outside the grounds this frame drew (the manifest's
        # `grounds`), and differs from it somewhere inside them, the
        # presence control. Plan 1857 G2: "with shaders turned off, every
        # pane is its plain fill, byte for byte the golden without the
        # binding", and "every pixel outside a grounded pane is
        # unchanged". The harness decodes the other golden beside this
        # frame (harness.sh, `same-as-<scenario>.ppm`).
        # `same_as_outside_adapted <scenario>` -- the same, outside the
        # boxes of the lines this frame drew in a changed color (the
        # manifest's `adapted`; plan 1857 TEXT-ADAPT): the ground is drawn
        # as it was, and only text changed.
        same_other = parts[1]? || ""
        same_path = File.join(ENV["RENDER_SAME_AS_DIR"]? || "", "same-as-#{same_other}.ppm")
        same_ref = File.exists?(same_path) ? Frame.load_ppm(same_path) : nil
        check "#{parts[0]} #{same_other}: no golden of that scenario to compare with" do
          !same_ref.nil?
        end
        if same_ref_f = same_ref
          same_rects = [] of {Int32, Int32, Int32, Int32}
          if parts[0] == "same_as_outside_grounds"
            @manifest.grounds.each do |g|
              gp = g.split
              same_rects << {gp[2].to_i, gp[3].to_i, gp[4].to_i, gp[5].to_i} if gp.size == 6
            end
            check "same_as_outside_grounds #{same_other}: this frame drew no ground" do
              !same_rects.empty?
            end
          end
          if parts[0] == "same_as_outside_adapted"
            @manifest.adapted.each do |a|
              ap = a.split
              # One pixel more on the right: a line's width is its advance, and a last glyph's
              # ink can reach one column past it (a "t" crossbar in the help text).
              same_rects << {ap[1].to_i, ap[2].to_i, ap[3].to_i + 1, ap[4].to_i} if ap.size == 8
            end
            check "same_as_outside_adapted #{same_other}: this frame changed no line" do
              !same_rects.empty?
            end
          end
          same_out = same_in = 0
          same_sized = same_ref_f.width == @frame.width && same_ref_f.height == @frame.height
          check "#{parts[0]} #{same_other}: #{same_ref_f.width}x#{same_ref_f.height}, this frame #{@frame.width}x#{@frame.height}" do
            same_sized
          end
          if same_sized
            @frame.height.times do |y|
              @frame.width.times do |x|
                next if @frame.at(x, y) == same_ref_f.at(x, y)
                if same_rects.any? { |(rx, ry, rw, rh)| x >= rx && x < rx + rw && y >= ry && y < ry + rh }
                  same_in += 1
                else
                  same_out += 1
                end
              end
            end
          end
          check "#{parts[0]} #{same_other}: #{same_out} pixel(s) differ outside the #{parts[0] == "same_as_outside_adapted" ? "changed lines" : "grounds"}" do
            same_out == 0
          end
          if parts[0] == "same_as_outside_grounds"
            check "same_as_outside_grounds #{same_other}: no pixel differs inside the grounds, so none painted" do
              same_in > 0
            end
          end
          if parts[0] == "same_as_outside_adapted"
            check "same_as_outside_adapted #{same_other}: no pixel differs inside the changed lines" do
              same_in > 0
            end
          end
        end
      when "stamp_tiles_end", "stamp_tiles_start", "stamp_tiles_still", "stamp_tiles_blank", "stamp_chosen", "stamp_line", "stamp_place"
        # About the open sticker panel (plan 1857 PICTURE-REOPEN,
        # PICTURE-KEYS and STARTER-VANISHES); each fails while the panel is
        # closed.
        # `stamp_tiles_end <label> | <label> ...` -- the grid's last tiles,
        #   in grid order, "+ picture" the last of them. " | " separates,
        #   because a GIF's label holds a comma.
        # `stamp_tiles_start <label> | <label> ...` -- the grid's first
        #   tiles, in grid order.
        # `stamp_tiles_still <label> | ...` or `stamp_tiles_still none` --
        #   the tiles drawn still, with only their name, in grid order. A
        #   still tile and a running one can look alike in one frame.
        # `stamp_tiles_blank <label> | ...` or `stamp_tiles_blank none` --
        #   the visible tiles whose picture or program drew nothing.
        # `stamp_chosen <label>` -- the chosen tile, "+ picture" included.
        # `stamp_line <text>` -- the line under the grid, as words before
        #   they are broken to fit.
        # `stamp_place on|grey` -- whether Place is the blue button.
        panel_want = line.split(' ', 2)[1]? || ""
        panel = @manifest.stamp_panel
        panel_got = case parts[0]
                    when "stamp_tiles_end"
                      tiles = panel.try(&.["tiles"]?).try(&.as_a.map(&.as_s))
                      n = panel_want.split(" | ").size
                      tiles.try { |t| t.size >= n ? t.last(n).join(" | ") : t.join(" | ") }
                    when "stamp_tiles_start"
                      n = panel_want.split(" | ").size
                      panel.try(&.["tiles"]?).try(&.as_a.map(&.as_s).first(n).join(" | "))
                    when "stamp_tiles_still", "stamp_tiles_blank"
                      field = parts[0] == "stamp_tiles_still" ? "still" : "blank"
                      panel.try(&.[field]?).try(&.as_a.map(&.as_s)).try { |t| t.empty? ? "none" : t.join(" | ") }
                    when "stamp_chosen" then panel.try(&.["chosen"]?).try(&.as_s?)
                    when "stamp_line"   then panel.try(&.["line"]?).try(&.as_s?)
                    else                     panel.try(&.["place"]?).try(&.as_s?)
                    end
        check "#{parts[0]}: expected #{panel_want.inspect}, got #{panel_got.inspect}#{panel ? "" : " (the panel is not open)"}" do
          panel_got == panel_want
        end
      when "stamp_panel"
        # `stamp_panel closed` -- no sticker panel is open in this frame.
        check "stamp_panel: expected closed, got #{@manifest.stamp_panel_present? ? "open" : "no stamp_panel field"}" do
          @manifest.stamp_panel_present? && @manifest.stamp_panel.nil?
        end
      when "stamp_shader_asked"
        # `stamp_shader_asked <name> yes|no` -- whether the sticker path ever
        # asked for a shader of that name (plan 1857 S1d: a picture sticker's
        # row, whose `shader` column reads `picture`, never does). Only the
        # sticker path's asks: a person's own shader named `picture` is still
        # built for the edges and icons it is bound to.
        asked_want = parts[2]? == "yes"
        asked = @manifest.stamp_shader_asks
        check "stamp_shader_asked #{parts[1]?}: expected #{parts[2]?}, got #{asked.inspect}" do
          !asked.nil? && asked.includes?(parts[1]? || "") == asked_want
        end
      when "forced_repaints"
        # `forced_repaints <n>` or `forced_repaints >0` -- the redraws
        # `AnimationGate` forced (plan 186, slice 12). A photograph of a
        # frame the gate forced is identical to one it did not: the
        # texture is redrawn to the same pixels. Only the counter says
        # the gate fired, and `animation_gate_spec` can only say it on a
        # gate nothing drives, never through `Composite#idle?`.
        forced_want = parts[1]
        forced_got = @manifest.forced_repaints
        check "forced_repaints: expected #{forced_want}, got #{forced_got}" do
          forced_want == ">0" ? forced_got > 0 : forced_got == forced_want.to_i64
        end
      when "setting"
        # `setting <name> <value>` -- one row of the settings panel, as
        # the frame's own preferences record holds it (ticket #205).
        # Values are compared as text, so `setting save_on_close false`
        # and `setting wrap_at 60` are the same rule.
        #
        # **This is the whole of what a settings golden cannot say**,
        # and it is a sharper case than `theme`'s. A changed preference
        # moves one control: `settings-autosave-interval` and
        # `settings-attachment-threshold` each differ from
        # `settings-open` by 87 pixels in an 8x12 box -- a single digit
        # in a spinner -- so the photograph proves a digit moved and has
        # no way to say what it moved to, and a raygui or font bump
        # re-records it without anybody reading the number.
        #
        # Worth stating on any frame whose subject is the value, and on
        # `settings-open` itself, which is the baseline the other six
        # are read as deltas from: every row at its default is what
        # makes "this one moved" legible at all.
        setting_key = parts[1]
        setting_want = parts[2..].join(' ')
        setting_got = @manifest.settings[setting_key]?
        setting_desc = setting_got ||
                       "no such setting (have: #{@manifest.settings.keys.join(", ")})"
        check "setting #{setting_key}: expected #{setting_want.inspect}, got #{setting_desc.inspect}" do
          setting_got == setting_want
        end
      when "pinned"
        # `pinned <key> <value>` or `pinned <key> none` -- whether the
        # open file pins a key, and to what (ADR-0040, #49). The `setting`
        # rule above says what the frame shows; this says which layer it
        # came from, which is the half a photograph of a pinned row
        # cannot say: a `14` in a spinner looks the same whether the
        # person chose it or the file did.
        #
        # Asked of the manifest rather than of pixels on #464's lesson,
        # applied before the defect rather than after: the section that
        # draws the pin state is below the fold at the default window and
        # will move again the next time the panel gains a row, and a
        # rule that reads "this row is pinned" keeps meaning that when it
        # does.
        pinned_key = parts[1]
        pinned_want = parts[2..].join(' ')
        pinned_got = @manifest.settings_pinned[pinned_key]?
        pinned_desc = if !@manifest.settings_pinned_present?
                        "no settings_pinned field in the manifest"
                      elsif pinned_got
                        pinned_got
                      else
                        "not pinned (pinned: #{@manifest.settings_pinned.keys.join(", ")})"
                      end
        check "pinned #{pinned_key}: expected #{pinned_want.inspect}, got #{pinned_desc.inspect}" do
          @manifest.settings_pinned_present? &&
            (pinned_want == "none" ? pinned_got.nil? : pinned_got == pinned_want)
        end
      when "settings_scroll"
        # `settings_scroll <offset> <visible> <total>` -- which rows of
        # the settings form the frame had on screen (#330).
        #
        # All three, always, rather than an optional tail: a rule that
        # named only the offset would go on passing through a build that
        # had lost a row, and one that named only `total` would pass
        # through a scroll that had stopped moving. The three numbers
        # are one fact and this is that fact.
        #
        # **The assertion neither the golden nor the `overlay` invariant
        # can make.** The invariant says the panel fits, which a panel
        # that had silently pinned itself to row 0 and dropped the rest
        # would also satisfy; the golden says what nine rows look like
        # and cannot say which nine they were.
        scroll_want = parts[1..3].map(&.to_i)
        scroll_got = @manifest.settings_scroll
        check "expected settings scroll offset/visible/total " \
              "#{scroll_want.join(' ')}, got #{scroll_got.join(' ')}" do
          scroll_got == scroll_want
        end
      when "serve_scroll"
        # `serve_scroll <offset> <visible> <total>`, in pixels -- the Serve
        # panel's middle band (plan 285), on `settings_scroll`'s terms.
        scroll_want = parts[1..3].map(&.to_i)
        scroll_got = @manifest.serve_scroll
        check "expected serve scroll offset/visible/total " \
              "#{scroll_want.join(' ')}, got #{scroll_got.join(' ')}" do
          scroll_got == scroll_want
        end
      when "serve_focus_in_band"
        # The Serve panel's field with the keyboard lies wholly inside
        # the scrolling band (plan 285): typing goes where it can be seen.
        focus = @manifest.serve_focus
        check "expected the focused Serve field inside the band, got #{focus.inspect}" do
          if (f = focus) && (fy = f[0])
            fy >= f[2] && fy + f[1] <= f[2] + f[3]
          else
            false
          end
        end
      when "disc_state", "disc_header", "disc_look_again", "disc_reason", "disc_detail", "disc_address",
           "disc_looking", "disc_rows", "disc_row"
        disc_expectation(parts, line)
      when "send_title", "send_stage", "send_error", "send_note", "send_buttons", "send_lines", "send_line",
           "send_paired", "pull_error", "pull_host_lines", "pull_host_line", "web_server"
        send_expectation(parts, line)
      when "body_drawn"
        # What the read-only structural view actually laid out, one
        # laid-out line per `\n`, on `body_text`'s conventions exactly
        # -- rest of line unquoted, `none` for a frame that drew no
        # structured body, a literal `\n` for a real newline.
        #
        # **The assertion `body_text` cannot make** (#309). That rule
        # reports the buffer, which is the file; this one reports the
        # rendering, which is the screen. Until this ticket the two were
        # the same claim for every markdown frame in the suite, and the
        # gap between them is the whole of what #309 decided: an adopted
        # checkbox line keeps its `x` and both dates in the buffer, and
        # draws neither. A rule that could only see the buffer would
        # pass identically before and after that change, and a golden
        # can see the difference but cannot say what it is -- it says
        # only that some pixels moved, in a file nobody diffs by hand.
        #
        # Markers and indentation included, because they are drawn: a
        # list item's line reads `[x] Call Mom`, and a wrapped item
        # contributes one line per row it took, so this is also the
        # sharper form of `body_lines` where the wrap is the point.
        # The pixel *indent* is not text and does not appear -- it is a
        # property of the line, not of its spans, and `region`/the
        # goldens are what hold it.
        drawn_want = line.split(' ', 2)[1]? || ""
        drawn_want = "" if drawn_want == "none"
        drawn_want = drawn_want.gsub("\\n", "\n")
        check "expected drawn body #{drawn_want.inspect}, got #{@manifest.body_drawn.inspect}" do
          @manifest.body_drawn == drawn_want
        end
      when "body_drawn_has", "body_drawn_lacks"
        # One laid-out line of the reading view, whole (`body_drawn_has`),
        # or text no laid-out line holds (`body_drawn_lacks`), for a
        # rendering too long to pin whole (RL9a).
        bd_want = line.split(' ', 2)[1]? || ""
        bd_lines = @manifest.body_drawn.split('\n')
        if parts[0] == "body_drawn_has"
          check "expected a drawn body line #{bd_want.inspect} among #{bd_lines.inspect}" do
            bd_lines.includes?(bd_want)
          end
        else
          check "expected no drawn body line to hold #{bd_want.inspect}, got #{bd_lines.inspect}" do
            bd_lines.none?(&.includes?(bd_want))
          end
        end
      when "body_lines"
        # How many wrapped lines the body pane laid the note out as.
        #
        # The invariant above only asks that there is at least one, which
        # is the "did it draw anything" question. This is the *where did
        # it break* question, and it is the only assertion available for
        # a wrap setting doing its job away from the panel: at this
        # window and font the pane measures ~40 columns, so
        # `body-wrapped-at-fixed-columns` wrapping at 60 is visible in
        # the frame as one fewer line and a first row that runs off the
        # pane's right edge and is clipped. Same text either way -- the
        # line count is the difference, which makes it the claim.
        body_lines_want = parts[1].to_i
        check "expected #{body_lines_want} wrapped body line(s), got #{@manifest.body_lines}" do
          @manifest.body_lines == body_lines_want
        end
      when "body_rows_fit"
        # `body_rows_fit` -- **no row of the rendering is drawn past the
        # pane's right edge** (lane-wrapdrop, plan note 188's backlog).
        #
        # The wrap summed rounded word widths while the drawing advanced
        # by the unrounded ones, so a row it counted as fitting could be
        # drawn up to ten pixels wider than the pane, and the scissor
        # cut the end of it off -- `called yet.` drawn as `called ye`.
        # Nothing on the frame can say so: the cut row and a row that
        # fits to its last pixel both ink the pane's last column, which
        # is why this reads the manifest's placement and not the pixels.
        # The text is not lost from `body_drawn` either -- it was laid
        # out, just never seen -- so that rule cannot catch it alone.
        #
        # Asserted only where a scenario chose text that lands near the
        # edge. A table wider than the pane, or a word wider than it,
        # overflows on purpose and is listed by the field all the same.
        if past = @manifest.body_rows_past_pane
          described = past.map { |(row, extent, width)| "row #{row} ends at #{extent}px of #{width}" }
          check "expected every body row inside the pane, got #{described.empty? ? "none past it" : described.join(", ")}" do
            past.empty?
          end
        else
          check "body_rows_fit needs body_rows_past_pane in the manifest, which this one does not carry" { false }
        end
      when "rich_spans"
        # The rich-text spans the app is holding, as JSON, exactly as
        # `#flush_body!` would store them -- rest of line, unquoted, and
        # `none` for a note with none (the `body_text`/`format`
        # convention).
        #
        # The assertion neither a golden nor a pixel rule can make, and
        # ticket #62 is why it exists: a richtext note now draws with the
        # id half of its bound links removed, which means every span has
        # to be re-based onto text that is 34 characters shorter. Doing
        # that to the *stored* list instead of to a derived copy looks
        # perfect in every frame and corrupts the note. This is the rule
        # that says the offsets still count the real body.
        #
        # A name used in no other branch, for the reason `body_want`
        # gives four rules up.
        spans_want = line.split(' ', 2)[1]? || ""
        spans_want = "" if spans_want == "none"
        check "expected rich_spans #{spans_want.inspect}, got #{@manifest.rich_spans.inspect}" do
          @manifest.rich_spans == spans_want
        end
      when "body_links"
        # The `[[links]]` the body pane drew, comma-separated, in draw
        # order -- `body_links Getting started`, or `body_links none`
        # for a body with none. Targets, not the drawn text: a
        # `[[Target|label]]` shows the label and follows the target,
        # and the target is the half a click is about.
        #
        # A wrapped link is recorded once per row it occupies (the
        # source view splits a run at the wrap; the structural view
        # lays out two spans), so a repeat here is a link crossing a
        # line, not a duplicate.
        want_links = line.split(' ', 2)[1]? || ""
        want_links = "" if want_links == "none"
        expected_links = want_links.split(',').map(&.strip).reject(&.empty?)
        got_links = @manifest.body_links.map(&.target)
        check "expected body links #{expected_links.inspect}, got #{got_links.inspect}" do
          got_links == expected_links
        end
      when "body_links_dangling"
        # `body_links_dangling Getting started` -- of the links this
        # frame drew, which ones burl drew as pointing at no note.
        # `body_links_dangling none` for a frame whose links all
        # resolve (#97).
        #
        # Separate from `body_links` above rather than folded into its
        # syntax, for the reason `body_chips` is separate from
        # `body_links`: `body_links Getting started` is a claim about
        # what was drawn, and making that line also carry resolution
        # would change what seventy scenarios are asserting without one
        # of them being edited.
        #
        # **The assertion a golden cannot make.** A golden sees a broken
        # rule; it cannot name the link the rule belongs to, and in the
        # editing view a richtext link's colour never changes at all --
        # #77's whole point is that this view may not spend a colour.
        #
        # `none` is deliberately not "no links": a frame with no links
        # and a frame whose links all resolve both satisfy it, and the
        # `body_links` line above is what distinguishes those. This one
        # answers only "which of them are dead".
        want_dangling = line.split(' ', 2)[1]? || ""
        want_dangling = "" if want_dangling == "none"
        expected_dangling = want_dangling.split(',').map(&.strip).reject(&.empty?)
        got_dangling = @manifest.body_links.select(&.dangling).map(&.target)
        check "expected dangling body links #{expected_dangling.inspect}, " \
              "got #{got_dangling.inspect}" do
          got_dangling == expected_dangling
        end
      when "body_card_links", "body_card_links_dangling"
        # `body_card_links A note nobody wrote, Welcome` -- the links
        # embed cards drew, in layout order; `..._dangling` names the
        # ones drawn as pointing at no note. `none` for neither. A card
        # keeps only the links its source would follow (slice 3), so
        # `body_links` cannot see a dangling one, and a golden sees a colour
        # without naming its link. Plan 188's backlog: a card colours
        # its links as its SOURCE note does, whatever the host links.
        card_want = line.split(' ', 2)[1]? || ""
        card_want = "" if card_want == "none"
        card_expected = card_want.split(',').map(&.strip).reject(&.empty?)
        card_pool = parts[0] == "body_card_links" ? @manifest.body_card_links : @manifest.body_card_links.select(&.dangling)
        card_got = card_pool.map(&.target)
        check "expected #{parts[0].tr("_", " ")} #{card_expected.inspect}, got #{card_got.inspect}" do
          card_got == card_expected
        end
      when "citation_markers", "citation_markers_dangling"
        # `citation_markers 1, 2` -- the numbers of the citation markers
        # the body drew, in draw order; `..._dangling` names the ones
        # drawn in the dangling ink. `none` for neither. A marker carries
        # an action, not a link, so `body_links_dangling` cannot see it,
        # and a golden sees its colour without naming it -- until this,
        # P1's reading-view half (plan 188's backlog) was pinned by a
        # golden alone. Write both: `..._dangling none` alone also holds
        # on a frame that drew no marker at all.
        marker_want = line.split(' ', 2)[1]? || ""
        marker_want = "" if marker_want == "none"
        marker_expected = marker_want.split(',').map(&.strip).reject(&.empty?)
        marker_pool = parts[0] == "citation_markers" ? @manifest.citation_markers : @manifest.citation_markers.select(&.dangling)
        marker_got = marker_pool.map(&.number.to_s)
        check "expected #{parts[0].tr("_", " ")} #{marker_expected.inspect}, got #{marker_got.inspect}" do
          marker_got == marker_expected
        end
      when "body_images"
        # The inline images the body pane drew, comma-separated, in draw
        # order, each as `name:state` -- `body_images test-card.png:drawn`,
        # or `body_images none` for a body with no `![](...)` in it.
        #
        # The state is not optional, and that is the point of the rule.
        # `body_images nowhere.png:not attached` is a frame asserting
        # that the reference was found, was resolved, failed, and *said
        # so at a rectangle with ink in it* -- which the invariant above
        # then checks against the pixels. Written without the state it
        # would pass just as happily on a frame that had drawn a picture.
        want_images = line.split(' ', 2)[1]? || ""
        want_images = "" if want_images == "none"
        expected_images = want_images.split(',').map(&.strip).reject(&.empty?)
        got_images = @manifest.body_images.map { |i| "#{i.name}:#{i.state}" }
        check "expected body images #{expected_images.inspect}, got #{got_images.inspect}" do
          got_images == expected_images
        end
      when "body_actions"
        # The actions the drawn body's spans carry, in view order,
        # separated by ` | ` -- `body_actions tag:+burl | tag:@desk,`,
        # or `body_actions none` for a body whose spans carry none.
        #
        # **` | ` and not a comma**, for the reason `searches` and
        # `filters` use it: a comma is content here. `@desk,` is a real
        # todo.txt context whose name ends in one, and a
        # comma-separated expectation cannot tell that from two actions.
        # Learned on `searches-kinds-filtered`, applied here before it
        # could be met again.
        #
        # **This asserts a token is there and clickable, not that
        # clicking it did anything.** The second needs a click and is
        # what `mode` and `filters` say on the frames that make one; the
        # two claims are different and only this one survives the
        # drawing moving. #364 needed it because #498 puts a token's
        # identity in `span.action` and, until this field, nothing wrote
        # it anywhere a rule could read.
        want_actions = line.split(' ', 2)[1]? || ""
        want_actions = "" if want_actions == "none"
        expected_actions = want_actions.split(" | ").map(&.strip).reject(&.empty?)
        check "body_actions: expected #{expected_actions.inspect}, " \
              "got #{@manifest.body_actions.inspect}" do
          @manifest.body_actions == expected_actions
        end
      when "body_chips"
        # The attachment chips the body pane drew, comma-separated, in
        # draw order, each as `name:state` -- `body_chips notes.pdf:openable`,
        # or `body_chips none` for a body with no chip in it.
        #
        # `body_images`' rule exactly, and the state is mandatory for
        # its reason: a chip that is drawn and a chip that will do
        # something when clicked are different claims, and only the
        # second is what #93 asked for.
        #
        # **Three states, not `body_images`' four.** `file missing` is a
        # read's answer and a chip reads nothing -- see
        # `App::CHIP_STATE_OPENABLE` for why reporting it would put a
        # golden at the mercy of the developer's filesystem.
        want_chips = line.split(' ', 2)[1]? || ""
        want_chips = "" if want_chips == "none"
        expected_chips = want_chips.split(',').map(&.strip).reject(&.empty?)
        got_chips = @manifest.body_chips.map { |c| "#{c.name}:#{c.state}" }
        check "expected body chips #{expected_chips.inspect}, got #{got_chips.inspect}" do
          got_chips == expected_chips
        end
      when "body_image_size"
        # `body_image_size test-card.png 88 176` -- that image was drawn
        # at exactly that width and height (ticket #262).
        #
        # `body_images` above says a picture reached the framebuffer and
        # `body_lines` says how many rows it took; neither can say **how
        # big** it came out, and how big it came out is the whole of
        # this ticket. A width bound measured against a fixed inset
        # instead of against the line's own indent is a picture a
        # handful of pixels too wide -- which no golden reviewer has
        # ever caught, and which no `rows` count would move for.
        #
        # Both dimensions, always, and no substring form: a rule that
        # could name the width alone would be silent about exactly the
        # bound `MAX_ROWS` protects.
        #
        # By name rather than by index into the draw order, on
        # `body_link_covers`' terms -- a scenario asserting a size cares
        # which file it is asserting about, and a wrapped failure run
        # already records one name twice.
        size_name = parts[1]
        size_w = parts[2].to_i
        size_h = parts[3].to_i
        size_got = @manifest.body_images.find { |i| i.name == size_name }
        size_desc = size_got ? "#{size_got.bbox[2]}x#{size_got.bbox[3]}" : "no image named that"
        check "expected #{size_name.inspect} drawn #{size_w}x#{size_h}, got #{size_desc}" do
          !size_got.nil? && size_got.bbox[2] == size_w && size_got.bbox[3] == size_h
        end
      when "body_image_right_edge"
        # `body_image_right_edge wide-card.png` -- the picture's own last
        # column reached the frame: there is ink in it (plan 285,
        # lane-imgclip). For a fixture whose right edge is a border, which
        # is what a scenario using this has to choose.
        #
        # `body_image_size` and `body_images` read the manifest, which
        # reports the box the picture was *painted* into. The body's
        # scissor then cuts whatever of that box lies past the pane, so a
        # picture bounded by the pane's full width while drawn from the
        # 16 px remark gutter in lost its right 16 px, and both rules
        # passed (burl-66, 2026-10-14). This one reads the frame.
        edge_name = parts[1]
        edge_got = @manifest.body_images.find { |i| i.name == edge_name }
        if edge = edge_got
          ex, ey, ew, eh = edge.bbox
          last = ex + ew - 1
          ink = @frame.rightmost_ink(last, ey, 1, eh, @manifest.background)
          check "expected #{edge_name.inspect}'s right edge (x=#{last}) to show, " \
                "got #{ink ? "ink only left of it" : "no ink in that column"}" do
            !ink.nil?
          end
        else
          check "expected #{edge_name.inspect} among the body's images" { false }
        end
      when "body_link_covers"
        # `body_link_covers 512 76 Getting started` -- the pixel
        # (512, 76) is inside a recorded box for that link.
        #
        # The assertion a scenario about *not* following can make and
        # nothing else can: a frame where a click on a link left the
        # caret where it landed looks identical to a frame where the
        # click missed every link in the note. This is what says the
        # click was on the link and the rule held anyway.
        cover_x = parts[1].to_i
        cover_y = parts[2].to_i
        cover_target = line.split(' ', 4)[3]? || ""
        hit = @manifest.body_links.find do |l|
          bx, by, bw, bh = l.bbox
          cover_x >= bx && cover_y >= by && cover_x < bx + bw && cover_y < by + bh
        end
        check "expected a #{cover_target.inspect} link at (#{cover_x},#{cover_y}), got #{hit.try(&.target).inspect}" do
          !hit.nil? && hit.target == cover_target
        end
      when "body_links_fit"
        # `body_links_fit` -- every box recorded for a link lies inside
        # the `body` region: no link was laid out past the column's
        # edge (the NAV-view long-URL wrap, note 200 option B).
        #
        # **The pixels cannot say this.** A run laid out past the edge
        # meets the body pane's scissor, so its ink stops at the edge
        # exactly as a run that fits does -- a clipped address and a
        # wrapped one both have their right-most ink inside the pane.
        # The layout box is where the difference is, and `body_links`
        # records it before the scissor. `body_drawn` cannot say it
        # either: it names each row's text, not its width.
        #
        # An empty `body_links` refuses rather than passes: a frame with
        # no links in it trivially has none past the edge.
        body = @manifest.regions.find { |r| r.name == "body" }
        if body
          bx, by, bw, bh = body.bbox
          outside = @manifest.body_links.reject do |l|
            lx, ly, lw, lh = l.bbox
            lx >= bx && ly >= by && lx + lw <= bx + bw && ly + lh <= by + bh
          end
          check "body_links_fit needs a link in the frame" { !@manifest.body_links.empty? }
          check "expected every link box inside the body #{body.bbox.inspect}, " \
                "these are not: #{outside.map { |l| {l.target, l.bbox} }.inspect}" do
            outside.empty?
          end
        else
          check "body_links_fit needs the body region" { false }
        end
      when "body_selection"
        # How many selection bands the body pane drew (ticket #82).
        #
        # A count rather than a boolean because the count is the
        # feature: one band is a selection inside a single visual row,
        # two are the same selection crossing a soft wrap, and four are
        # four carets after Ctrl+D. Drawing a single rectangle from the
        # first position to the last would satisfy "a selection is
        # visible" and be wrong in exactly the way this ticket was
        # filed about.
        want = parts[1].to_i
        check "expected #{want} selection band(s), got #{@manifest.body_selection.size}" do
          @manifest.body_selection.size == want
        end
      when "body_selection_covers"
        # `body_selection_covers 430 14` -- that pixel is inside a
        # recorded band. What the count above cannot say: that the
        # rectangle landed on the characters the drag actually selected
        # rather than somewhere else in the pane of the right size.
        cover_x = parts[1].to_i
        cover_y = parts[2].to_i
        # A name used in no other branch: `hit` is assigned a `BodyLink?`
        # by `body_link_covers` below, and Crystal unions a local across
        # every assignment in the method (see this file's note about
        # `body_want`), which would make this an `(BodyLink | Bool)` and
        # break both branches.
        band_hit = @manifest.body_selection.any? do |b|
          bx, by, bw, bh = b
          cover_x >= bx && cover_y >= by && cover_x < bx + bw && cover_y < by + bh
        end
        check "expected a selection band over (#{cover_x},#{cover_y}), got #{@manifest.body_selection.inspect}" do
          band_hit
        end
      when "read_caret", "body_caret", "read_kept"
        # #476: `read_caret before claim, an` -- the reading caret stands
        # before that source text; `read_caret none` -- none was drawn.
        # `body_caret` the same of the editor's caret, and `read_kept` of
        # the dimmed one Escape leaves (plan 285 D1). The text is the
        # rest of the line, spaces included, so it can say exactly which
        # characters follow; newlines in the source read as `\n`.
        caret_after_got = case parts[0]
                          when "read_caret" then @manifest.read_caret_after
                          when "read_kept"  then @manifest.read_kept_after
                          else                   @manifest.body_caret_after
                          end
        if parts[1]? == "none"
          check "expected no #{parts[0]}, got one before #{caret_after_got.inspect}" { caret_after_got.nil? }
        else
          caret_want = line.partition("before ")[2]
          check "expected #{parts[0]} before #{caret_want.inspect}, got #{caret_after_got.inspect}" do
            !caret_want.empty? && !!caret_after_got.try(&.starts_with?(caret_want))
          end
        end
      when "read_kept_at"
        # Plan 285 D1: `read_kept_at 426 648` -- the dimmed caret was
        # painted with its top-left there. What `read_kept` cannot say: a
        # caret on the right text but at another height, which is the
        # whole of Q4's "keeps its height".
        kept_at_want = {parts[1].to_i, parts[2].to_i}
        check "expected read_kept_at #{kept_at_want}, got #{@manifest.read_kept_at.inspect}" do
          @manifest.read_kept_at == kept_at_want
        end
      when "read_kept_ink"
        # Plan 285 D1: `read_kept_ink 200 200 200` -- every pixel of the
        # dimmed caret's 1x22 column is that colour, and the column
        # beside it is not, so the rule cannot pass on a blank background
        # of the same grey or on a band wider than the caret.
        kept_ink_want = RGB.new(parts[1].to_i.to_u8, parts[2].to_i.to_u8, parts[3].to_i.to_u8)
        kept_ink_at = @manifest.read_kept_at
        check "read_kept_ink: no dimmed caret was painted" { !kept_ink_at.nil? }
        if kept_ink_xy = kept_ink_at
          kept_ink_got = (0...22).map { |dy| @frame.at(kept_ink_xy[0], kept_ink_xy[1] + dy) }.uniq
          check "read_kept_ink: expected the column at #{kept_ink_xy} all #{kept_ink_want}, got #{kept_ink_got.map(&.to_s).join(", ")}" do
            kept_ink_got == [kept_ink_want]
          end
          kept_ink_beside = @frame.at(kept_ink_xy[0] + 1, kept_ink_xy[1] + 11)
          check "read_kept_ink: the pixel right of the caret is #{kept_ink_beside} too, so it is not a 1 px caret" do
            kept_ink_beside != kept_ink_want
          end
        end
      when "read_focus"
        # #476: `read_focus yes` -- the reading view has the keys and the
        # tree row is dimmed; `read_focus no` -- the tree has them.
        focus_want = parts[1] == "yes"
        check "expected read_focus #{parts[1]}, got #{@manifest.read_focus?}" do
          @manifest.read_focus? == focus_want
        end
      when "read_only"
        # #563: `read_only yes` -- this file was written by a newer burl
        # and the banner is up; `read_only no` -- it was not.
        only_want = parts[1] == "yes"
        check "expected read_only #{parts[1]}, got #{@manifest.read_only?}" do
          @manifest.read_only? == only_want
        end
      when "read_only_message"
        # #563: the banner's sentence, which is how a scenario tells the
        # resting wording from the refusal flash. **That distinction is
        # the whole reason this is a separate directive**: an edit
        # gesture that changes nothing looks exactly like one that was
        # never delivered, and the wording is the only thing on screen
        # that can tell them apart.
        message_want = line.partition(" ")[2]
        check "expected read_only_message #{message_want.inspect}, " \
              "got #{@manifest.read_only_message.inspect}" do
          @manifest.read_only_message == message_want
        end
      when "read_selection"
        # #476: `read_selection *italic* aside` -- the source the reading
        # selection covers, which is exactly what Ctrl+C copies;
        # `read_selection none` for no selection.
        selection_want = line.partition(" ")[2]
        selection_want = "" if selection_want == "none"
        check "expected read_selection #{selection_want.inspect}, got #{@manifest.read_selection_text.inspect}" do
          @manifest.read_selection_text == selection_want
        end
      when "find_results"
        # The hit count, which is deliberately *not* the drawn-row count
        # (section headers are rows and are not results) and is the only
        # assertion available at all for a scenario whose whole point is
        # that a query found nothing.
        want = parts[1].to_i
        check "expected #{want} find result(s), got #{@manifest.find_results}" do
          @manifest.find_results == want
        end
      when "note_find_open"
        want_open = parts[1]? == "true"
        check "note_find_open: expected #{want_open}, got #{@manifest.note_find_open}" do
          @manifest.note_find_open == want_open
        end
      when "note_find_query", "note_find_label"
        # Rest of line, like `find_query`: a label has spaces in it.
        nf_want = line.split(' ', 2)[1]? || ""
        got = parts[0] == "note_find_query" ? @manifest.note_find_query : @manifest.note_find_label
        check "#{parts[0]}: expected #{nf_want.inspect}, got #{got.inspect}" do
          got == nf_want
        end
      when "note_find_case_sensitive"
        want_case = parts[1]? == "true"
        check "note_find_case_sensitive: expected #{want_case}, got #{@manifest.note_find_case_sensitive}" do
          @manifest.note_find_case_sensitive == want_case
        end
      when "note_find_bands"
        # Match bands painted this frame: a match scrolled out of view, or
        # in a hidden done task, has none (F8).
        want_bands = parts[1].to_i
        check "expected #{want_bands} note_find band(s), got #{@manifest.note_find_bands}" do
          @manifest.note_find_bands == want_bands
        end
      when "note_find_current_band"
        want_band = parts[1..4].map(&.to_i)
        check "note_find_current_band: expected #{want_band}, got #{@manifest.note_find_current_band.inspect}" do
          @manifest.note_find_current_band == want_band
        end
      when "find_notice"
        # Rest of line: the sentence a `:n` query showed, or `none`.
        notice_want = line.split(' ', 2)[1]?
        notice_want = nil if notice_want == "none"
        check "find_notice: expected #{notice_want.inspect}, got #{@manifest.find_notice.inspect}" do
          @manifest.find_notice == notice_want
        end
      when "find_missing"
        # The number F7 says names no note, or `none`: the line drawn above
        # `no results` (plan 410 slice 3), which no row rule can see.
        missing_want = parts[1]? == "none" ? nil : parts[1]?
        check "find_missing: expected #{missing_want.inspect}, got #{@manifest.find_missing.inspect}" do
          @manifest.find_missing == missing_want
        end
      when "find_query", "find_scope"
        # Rest of line, unquoted, like `row N title` -- a query may
        # contain spaces, and asserting it is what lets a scenario claim
        # it typed `one` rather than merely that *something* is in the
        # box.
        find_want = line.split(' ', 2)[1]? || ""
        got = parts[0] == "find_query" ? @manifest.find_query : @manifest.find_scope
        check "#{parts[0]}: expected #{find_want.inspect}, got #{got.inspect}" do
          got == find_want
        end
      when "tasks_count"
        # How many tasks the lit chip selected -- the number the panel's
        # own header prints, and the only thing that can say a filter
        # actually filtered. Deliberately not the drawn-row count: a
        # note header is a row on screen and is not a task, exactly as a
        # find section header is not a result.
        want = parts[1].to_i
        check "expected #{want} task(s), got #{@manifest.tasks_count}" do
          @manifest.tasks_count == want
        end
      when "tasks_filter"
        # Which chip is lit, as its label (`all`, `+burl`, `@errands`).
        # Rest of line, unquoted, like `find_query` -- a tag is whatever
        # somebody typed and may contain anything but whitespace, and
        # the same latitude costs nothing.
        #
        # This is the assertion no golden can make: a tag view and the
        # unfiltered list are the same rows drawn the same way with
        # fewer of them, so a photograph cannot tell "filtered to +burl"
        # from "this file has two tasks in it".
        tasks_want = line.split(' ', 2)[1]? || ""
        check "tasks_filter: expected #{tasks_want.inspect}, got #{@manifest.tasks_filter.inspect}" do
          @manifest.tasks_filter == tasks_want
        end
        # The search drawer (#496, #499). `search_open true|false`; the
        # string ones take the rest of the line (`none` for empty); the two
        # lists are comma-separated in draw order, `none` for empty.
      when "search_open"
        want_open = parts[1] == "true"
        check "search_open: expected #{want_open}, got #{@manifest.search_open}" do
          @manifest.search_open == want_open
        end
        # `search_transient true|false` (#507): whether the drawer holds
        # its one unkept search reference. `false` after Escape, after
        # `x`, and after `Save as view`, which is what makes "exactly one
        # transient" a claim a frame can check rather than a count.
      when "search_transient"
        want_transient = parts[1] == "true"
        check "search_transient: expected #{want_transient}, got #{@manifest.search_transient}" do
          @manifest.search_transient == want_transient
        end
        # The filters row (#507): `search_filter_open true|false`,
        # `search_filter_text <text|none>`, `search_picker_selected N`;
        # `search_tags` is a list like `search_scope`; `search_picker` is
        # ` | `-separated rows spelt `label count`.
      when "search_filter_open"
        want_filter = parts[1] == "true"
        check "search_filter_open: expected #{want_filter}, got #{@manifest.search_filter_open}" do
          @manifest.search_filter_open == want_filter
        end
      when "search_filter_text"
        want = line.split(' ', 2)[1]? || ""
        want = "" if want == "none"
        check "search_filter_text: expected #{want.inspect}, got #{@manifest.search_filter_text.inspect}" do
          @manifest.search_filter_text == want
        end
      when "search_picker_selected"
        want_index = parts[1].to_i
        check "search_picker_selected: expected #{want_index}, got #{@manifest.search_picker_selected}" do
          @manifest.search_picker_selected == want_index
        end
        # **`search_tags` asserts every term, not every tag.** The
        # manifest field it reads is `terms`; this name is a deferred
        # rename, not a narrower assertion -- forty expectation files
        # spell it and two lanes are moving that corpus. Because the
        # check is full-list equality, a rule naming only the tags of
        # a query that also holds a pair fails rather than passing, so
        # the stale name cannot hide a chip.
      when "search_tags", "search_picker", "search_groups"
        want_raw = line.split(' ', 2)[1]? || ""
        want_raw = "" if want_raw == "none"
        # `search_picker` rows are ` | `-separated, `body_actions`' way,
        # because a row's label can carry a comma: the fixture's own
        # `@desk,` is one, and a comma-split would read it as two rows.
        # `search_groups` rows are ` | `-separated for `search_picker`'s
        # reason and one more: a group row is itself a comma-separated
        # list of terms, so a comma-split would read one group as many.
        separator = parts[0] == "search_tags" ? ", " : " | "
        want_list = want_raw.split(separator).map(&.strip).reject(&.empty?)
        got_list = case parts[0]
                   when "search_tags"   then @manifest.search_tags
                   when "search_groups" then @manifest.search_groups
                   else                      @manifest.search_picker
                   end
        check "#{parts[0]}: expected #{want_list.inspect}, got #{got_list.inspect}" do
          got_list == want_list
        end
        # `search_case true|false` (#507 AC 4): case sensitivity, which
        # is a fact of the query in its own right now rather than a
        # thing welded to `search_match`. Both are asserted because
        # neither implies the other any more -- that is the whole of AC
        # 4, and a frame that says only `search_match regex` no longer
        # says whether `Start` matches `start`.
      when "search_case"
        want_case = parts[1] == "true"
        check "search_case: expected #{want_case}, got #{@manifest.search_case}" do
          @manifest.search_case == want_case
        end
      when "search_archived"
        # `search_archived true|false` -- whether the drawer's query opts
        # archived notes in (#538).
        #
        # The only manifest assertion this feature has for the person's
        # gesture. The band it produces lives in the results document,
        # which no manifest field reports, so this says "the toggle did
        # what the click asked" and the scenario's golden says "and the
        # pane drew a band because of it". Neither carries the other's
        # half.
        want_archived = parts[1] == "true"
        check "search_archived: expected #{want_archived}, got #{@manifest.search_archived}" do
          @manifest.search_archived == want_archived
        end
      when "search_focus", "search_text", "search_query", "search_match", "search_lines", "search_status"
        want = line.split(' ', 2)[1]? || ""
        want = "" if want == "none"
        got = case parts[0]
              when "search_focus" then @manifest.search_focus
              when "search_text"  then @manifest.search_text
              when "search_query" then @manifest.search_query
              when "search_match" then @manifest.search_match
              when "search_lines" then @manifest.search_lines
              else                     @manifest.search_status
              end
        check "#{parts[0]}: expected #{want.inspect}, got #{got.inspect}" { got == want }
      when "search_kinds", "search_scope", "search_views"
        want_raw = line.split(' ', 2)[1]? || ""
        want_raw = "" if want_raw == "none"
        want_list = want_raw.split(", ").map(&.strip).reject(&.empty?)
        got_list = case parts[0]
                   when "search_kinds" then @manifest.search_kinds
                   when "search_scope" then @manifest.search_scope
                   else                     @manifest.search_views
                   end
        check "#{parts[0]}: expected #{want_list.inspect}, got #{got_list.inspect}" { got_list == want_list }
      when "tasks_tags"
        # The whole derived vocabulary, comma-separated and in drawing
        # order -- the same shape `menu` uses, and asserted in full for
        # the same reason: this list is the one part of the feature that
        # is a *computation* rather than a layout, and the claim worth
        # making is that the chips came out of the file's own text.
        # Order is part of it (projects, then contexts, each sorted).
        #
        # Split on `", "` and not on `','` like `menu`/`backlinks`
        # above, and that is this list's own hazard rather than a
        # style choice: a todo.txt tag is `\S+`, so `@desk,` is a legal
        # tag *ending in a comma* -- the demo fixture contains one, and
        # a bare comma split turned it into `@desk` plus an empty
        # string. Whitespace is exactly what a tag cannot contain, so
        # comma-space is unambiguous where comma is not.
        tags_raw = line.split(' ', 2)[1]? || ""
        # `tasks_tags none` for a file with no tags in it, the same
        # spelling `menu`/`backlinks`/`links_out` use for their empty
        # case -- a bare key with nothing after it is too easy to read
        # as an unfinished line.
        tags_raw = "" if tags_raw == "none"
        tags_want = tags_raw.split(", ").map(&.strip).reject(&.empty?)
        check "expected tags #{tags_want.inspect}, got #{@manifest.tasks_tags.inspect}" do
          @manifest.tasks_tags == tags_want
        end
      when "dictionary_words"
        # The words #252's panel is holding, comma-separated and in
        # drawing order (`Dictionary#words` sorts `COLLATE NOCASE`).
        # `dictionary_words none` for an empty list, the spelling
        # `tasks_tags` and `menu` already use.
        #
        # Overlapping `rows`/`row n title` on purpose rather than by
        # accident: those see only what is on *screen*, so a scrolled
        # list or an empty one cannot be asserted by them at all, and an
        # armed row's title is the question rather than the word. This
        # is the list itself.
        words_raw = line.split(' ', 2)[1]? || ""
        words_raw = "" if words_raw == "none"
        words_want = words_raw.split(", ").map(&.strip).reject(&.empty?)
        check "expected words #{words_want.inspect}, got #{@manifest.dictionary_words.inspect}" do
          @manifest.dictionary_words == words_want
        end
      when "dictionary_armed"
        # Which word the panel has asked about and not yet removed, or
        # `none`. The assertion no golden can make: armed and unarmed
        # differ in a colour and a question mark, and the *state* is the
        # whole safety of the gesture -- a frame drawing `forget teh?`
        # over a model that thinks nothing is armed means the next
        # Delete removes a word nobody was asked about.
        armed_raw = line.split(' ', 2)[1]? || ""
        armed_want = armed_raw == "none" ? "" : armed_raw
        check "dictionary_armed: expected #{armed_want.inspect}, " \
              "got #{@manifest.dictionary_armed.inspect}" do
          @manifest.dictionary_armed == armed_want
        end
      when "archive_armed"
        # Which note the tree has asked about archiving and not yet
        # archived, or `none` (#538). `dictionary_armed`'s assertion one
        # panel over, and it matters more here: that gesture forgets a
        # word, and this one reparents a note and makes it read-only. A frame drawing
        # `Archive "Foo"? it becomes read-only` over a model that
        # thinks nothing is armed means the next press destroys versions
        # with no question having been asked.
        #
        # A title, and titles contain spaces -- so this splits once and
        # takes the whole remainder, exactly as `dictionary_armed` does
        # for a word that cannot. Getting that wrong would silently
        # compare against the first word of the title and pass on
        # anything sharing it.
        archive_raw = line.split(' ', 2)[1]? || ""
        archive_want = archive_raw == "none" ? "" : archive_raw
        check "archive_armed: expected #{archive_want.inspect}, " \
              "got #{@manifest.archive_armed.inspect}" do
          @manifest.archive_armed == archive_want
        end
      when "delete_armed"
        # Which note the delete guard is asking about, or `none`
        # (app_delete_guard.cr), on `archive_armed`'s terms.
        delete_raw = line.split(' ', 2)[1]? || ""
        delete_want = delete_raw == "none" ? "" : delete_raw
        check "delete_armed: expected #{delete_want.inspect}, " \
              "got #{@manifest.delete_armed.inspect}" do
          @manifest.delete_armed == delete_want
        end
      when "file_browser_open"
        # The file browser's list (#78), on `link_picker`'s precedent
        # directly above and for its reason: the panel's rows are not in
        # `rows`, so before this the golden was the only thing asserting
        # anything about them.
        browser_flag = parts[1] == "true"
        check "expected file_browser_open #{browser_flag}, got #{@manifest.file_browser_open}" do
          @manifest.file_browser_open == browser_flag
        end
      when "file_browser_selected"
        # The selected entry **by name**, because the manifest's `rows`
        # are the visible window and an index into all entries would not
        # line up with them. `none` for a panel with no selection.
        browser_sel = line.split(' ', 2)[1]? || ""
        browser_sel = "" if browser_sel == "none"
        check "expected file_browser_selected #{browser_sel.inspect}, " \
              "got #{@manifest.file_browser_selected.inspect}" do
          @manifest.file_browser_selected == browser_sel
        end
      when "file_browser_links", "file_browser_focus", "file_browser_base_url", "file_browser_links_hint"
        # Export HTML's Links choice (#583, app_export_links.cr): the
        # choice (`relative`/`absolute`), which control has the keyboard
        # (`name`/`links`/`base`), the Base URL as typed and the hint line
        # as drawn. The rest of the line is the value; `none` is empty.
        want = line.split(' ', 2)[1]? || ""
        want = "" if want == "none"
        got = case parts[0]
              when "file_browser_links"    then @manifest.file_browser_links
              when "file_browser_focus"    then @manifest.file_browser_focus
              when "file_browser_base_url" then @manifest.file_browser_base_url
              else                              @manifest.file_browser_links_hint
              end
        check "expected #{parts[0]} #{want.inspect}, got #{got.inspect}" do
          got == want
        end
      when "file_browser_path"
        # The directory line under the title, as drawn: the harness pins
        # the run's temp folder to `~/notes/work` (#248, plan 1607).
        path_want = line.split(' ', 2)[1]? || ""
        check "expected file_browser_path #{path_want.inspect}, " \
              "got #{@manifest.file_browser_path.inspect}" do
          @manifest.file_browser_path == path_want
        end
      when "file_browser_rows"
        # The rows as drawn, `, `-separated, each `<mark> <name>` -- so
        # naming the rows names their marks (#249) in the same breath.
        # The four marks are `parent`, `directory`, `database`, `file`.
        #
        # **These are the VISIBLE rows, not every entry**, which is what
        # makes "is the selected row still on screen" answerable here
        # rather than by counting scanlines of the highlight colour
        # inside the region's bbox (#52). If the name on
        # `file_browser_selected` is in this list, it is on screen.
        browser_raw = line.split(' ', 2)[1]? || ""
        browser_raw = "" if browser_raw == "none"
        browser_want = browser_raw.split(", ").map(&.strip).reject(&.empty?)
        check "expected file_browser_rows #{browser_want.inspect}, " \
              "got #{@manifest.file_browser_rows.inspect}" do
          @manifest.file_browser_rows == browser_want
        end
      when "link_picker_open"
        # The wikilink dropdown (ticket #41). Worth its own rule because
        # this surface has no column of its own: its rows are not in
        # `rows` (they are not outline rows), so without these four the
        # *only* thing asserting that a dropdown appeared at all would be
        # the golden.
        picker_flag = parts[1] == "true"
        check "expected link_picker_open #{picker_flag}, got #{@manifest.link_picker_open}" do
          @manifest.link_picker_open == picker_flag
        end
      when "link_picker_query"
        # What the *results* were computed from, which the 120ms debounce
        # is allowed to leave one keystroke behind what has been typed --
        # so this is the assertion that the query actually ran, not merely
        # that characters arrived.
        picker_want = line.split(' ', 2)[1]? || ""
        picker_want = "" if picker_want == "none"
        check "expected link_picker_query #{picker_want.inspect}, got #{@manifest.link_picker_query.inspect}" do
          @manifest.link_picker_query == picker_want
        end
      when "link_picker_selected"
        picker_index = parts[1].to_i
        check "expected link_picker_selected #{picker_index}, got #{@manifest.link_picker_selected}" do
          @manifest.link_picker_selected == picker_index
        end
      when "link_picker_rows"
        # Comma-separated, in drawn order, each `Title - tree / path` for
        # a candidate that has ancestors and bare for one that does not.
        # The path half is the whole disambiguation story -- two notes
        # called "Notes" differ *only* there -- and `Create note "X"` is
        # the create-on-miss row, which is the one row here that is an
        # offer rather than a match.
        picker_rows_want = line.split(' ', 2)[1]? || ""
        picker_rows_want = "" if picker_rows_want == "none"
        expected_picker = picker_rows_want.split(',').map(&.strip).reject(&.empty?)
        check "expected link picker rows #{expected_picker.inspect}, got #{@manifest.link_picker_rows.inspect}" do
          @manifest.link_picker_rows == expected_picker
        end
      when "recipe_lint"
        # Plan 430 slice 2: one lint mark the body pane holds, written as
        # the manifest writes it -- `line:start-end message`, 1-based line,
        # buffer columns -- which is also `burl_recipe_lint`'s mark.
        lint_want = line.split(' ', 2)[1]? || ""
        check "expected recipe lint mark #{lint_want.inspect} among #{@manifest.recipe_lint.inspect}" do
          @manifest.recipe_lint.includes?(lint_want)
        end
      when "recipe_lint_count"
        lint_count = parts[1].to_i
        check "expected #{lint_count} recipe lint marks, got #{@manifest.recipe_lint.size}: #{@manifest.recipe_lint.inspect}" do
          @manifest.recipe_lint.size == lint_count
        end
      when "recipe_reason_rows"
        # The drawn half: how many reason rows the frame laid out under
        # marked lines (one per marked line).
        reason_rows = parts[1].to_i
        check "expected #{reason_rows} recipe reason rows, got #{@manifest.recipe_reason_rows}" do
          @manifest.recipe_reason_rows == reason_rows
        end
      when "recipe_fix_buttons"
        # RECIPEFIX: the lines whose reason has a fix button, as
        # `4,5,6`, or `none`.
        fix_want = parts[1] == "none" ? [] of Int32 : parts[1].split(',').map(&.to_i)
        check "expected fix buttons on lines #{fix_want}, got #{@manifest.recipe_fix_buttons}" do
          @manifest.recipe_fix_buttons == fix_want
        end
      when "recipe_complete_open"
        rc_open_want = parts[1] == "true"
        check "expected recipe completer open #{rc_open_want}, got #{@manifest.recipe_complete_open}" do
          @manifest.recipe_complete_open == rc_open_want
        end
      when "recipe_complete_stage"
        check "expected recipe completer stage #{parts[1].inspect}, got #{@manifest.recipe_complete_stage.inspect}" do
          @manifest.recipe_complete_stage == parts[1]
        end
      when "recipe_complete_rows"
        # How many rows the list holds, every one, drawn or scrolled past.
        rc_count = parts[1].to_i
        check "expected #{rc_count} recipe completer rows, got #{@manifest.recipe_complete_rows.inspect}" do
          @manifest.recipe_complete_rows.size == rc_count
        end
      when "recipe_complete_row"
        # `recipe_complete_row N text  detail`: row N exactly as the
        # manifest writes it, the detail after two spaces.
        rc_index = parts[1].to_i
        rc_row_want = line.split(' ', 3)[2]? || ""
        check "expected recipe completer row #{rc_index} #{rc_row_want.inspect}, got #{@manifest.recipe_complete_rows[rc_index]?.inspect}" do
          @manifest.recipe_complete_rows[rc_index]? == rc_row_want
        end
      when "recipe_complete_doc"
        # One doc line, `label text`, among those under the rows.
        rc_doc_want = line.split(' ', 2)[1]? || ""
        check "expected recipe completer doc line #{rc_doc_want.inspect} among #{@manifest.recipe_complete_doc.inspect}" do
          @manifest.recipe_complete_doc.includes?(rc_doc_want)
        end
      when "recipe_complete_footer"
        rc_footer_want = line.split(' ', 2)[1]? || ""
        check "expected recipe completer footer #{rc_footer_want.inspect}, got #{@manifest.recipe_complete_footer.inspect}" do
          @manifest.recipe_complete_footer == rc_footer_want
        end
      when "recipe_hover_row"
        # The row a step card is shown for (RL8 unit 7), 0-based; -1 for none.
        rh_want = (line.split(' ', 2)[1]? || "").to_i
        check "expected a step card on row #{rh_want}, got #{@manifest.recipe_hover_row}" do
          @manifest.recipe_hover_row == rh_want
        end
      when "recipe_hover_below_row"
        # The body's visual row the step card opens under (frame u7-04): the
        # last of the rows drawn under its line, its mark's reason among them.
        rhb_want = (line.split(' ', 2)[1]? || "").to_i
        check "expected the step card under visual row #{rhb_want}, got #{@manifest.recipe_hover_below_row} (its line ends on row #{@manifest.recipe_hover_line_row})" do
          @manifest.recipe_hover_below_row == rhb_want
        end
      when "recipe_hover_line"
        # One line of the step card, as `recipe_hover_lines` gives it.
        rh_line = line.split(' ', 2)[1]? || ""
        check "expected step card line #{rh_line.inspect} among #{@manifest.recipe_hover_lines.inspect}" do
          @manifest.recipe_hover_lines.includes?(rh_line)
        end
      when "recipe_name_lit"
        # Every lit place of a recipe's name, as `line:column`, in order;
        # `none` when none is.
        rn_want = line.split[1..].reject("none")
        check "expected lit names at #{rn_want.inspect}, got #{@manifest.recipe_name_lit.inspect}" do
          @manifest.recipe_name_lit == rn_want
        end
      when "recipe_name_line"
        # One line of a name's card, as `recipe_name_card_lines` gives it.
        rn_line = line.split(' ', 2)[1]? || ""
        check "expected name card line #{rn_line.inspect} among #{@manifest.recipe_name_lines.inspect}" do
          @manifest.recipe_name_lines.includes?(rn_line)
        end
      when "kb_selected"
        # The key bindings view's selected row by keymap mode and action
        # names, `kb_selected Tree next-action`; `kb_selected none` for no
        # row. A scenario that counts downs to its row names it here, so a
        # row inserted above it fails a rule, not only a golden.
        kb_want = line.split(' ', 2)[1]? || ""
        kb_want = "" if kb_want == "none"
        check "expected key bindings row #{kb_want.inspect} selected, got #{@manifest.kb_selected.inspect}" do
          @manifest.kb_selected == kb_want
        end
      when "away_keeps_at_least"
        # A refused write kept the text while the notebook was away at
        # least this many times, before the quit (whose own keep this does
        # not count). A lower bound, never an exact count: the body
        # autosaver also ticks on each frame's real time, so a slow run's
        # write can be refused, and the text kept, once more than the
        # script asks for (measured: 2 on a full-corpus run).
        keeps_want = parts[1].to_i
        check "expected at least #{keeps_want} keep(s) on a refused write while away, got #{@manifest.away_keeps}" do
          @manifest.away_keeps >= keeps_want
        end
      when "recovered_contains"
        # A file in the scenario's recovered folder holds this text: an
        # edit the app kept because it could not write it (the notebook
        # moved away, replaced). The harness passes the folder as
        # RENDER_RECOVERED_DIR; the text is the rest of the line.
        kept_want = line.split(' ', 2)[1]? || ""
        kept_dir = ENV["RENDER_RECOVERED_DIR"]? || ""
        kept = Dir.exists?(kept_dir) ? Dir.children(kept_dir).sort.map { |f| File.read(File.join(kept_dir, f)) } : [] of String
        check "expected a recovered file holding #{kept_want.inspect}, found #{kept.size} file(s) in #{kept_dir.inspect}" do
          !kept_want.empty? && kept.any?(&.includes?(kept_want))
        end
      when "recipe_run_bar"
        # Plan 430 slice 3: the RUN bar as `label | buttons | right`.
        run_bar_want = line.split(' ', 2)[1]? || ""
        check "expected RUN bar #{run_bar_want.inspect}, got #{@manifest.recipe_run_bar.inspect}" do
          @manifest.recipe_run_bar == run_bar_want
        end
      when "recipe_run_panel"
        check "expected RUN panel #{parts[1].inspect}, got #{@manifest.recipe_run_panel.inspect}" do
          @manifest.recipe_run_panel == parts[1]
        end
      when "recipe_run_status"
        run_status_want = parts[1]? || ""
        check "expected run status #{run_status_want.inspect}, got #{@manifest.recipe_run_status.inspect}" do
          @manifest.recipe_run_status == run_status_want
        end
      when "recipe_run_step"
        # `recipe_run_step N text`: row N of the STEPS column, exactly.
        run_step_index = parts[1].to_i
        run_step_want = line.split(' ', 3)[2]? || ""
        check "expected STEPS row #{run_step_index} #{run_step_want.inspect}, got #{@manifest.recipe_run_steps[run_step_index]?.inspect}" do
          @manifest.recipe_run_steps[run_step_index]? == run_step_want
        end
      when "recipe_run_steps"
        # `recipe_run_steps N`: the STEPS column has exactly N rows, so a
        # row that must not be drawn under the last step is checked too
        # (RL8, frame rl8-14: no count-changed line when the count held).
        run_steps_want = parts[1].to_i
        check "expected #{run_steps_want} STEPS rows, got #{@manifest.recipe_run_steps.inspect}" do
          @manifest.recipe_run_steps.size == run_steps_want
        end
      when "recipe_run_line"
        # One line of the right column, the preview or the accept panel,
        # exactly.
        run_line_want = line.split(' ', 2)[1]? || ""
        check "expected run line #{run_line_want.inspect} among #{@manifest.recipe_run_lines.inspect}" do
          @manifest.recipe_run_lines.includes?(run_line_want)
        end
      when "recipe_run_marks"
        # The recipe lines carrying run marks, `3:ok,4:next`, or `none`.
        run_marks_want = parts[1]? || "none"
        run_marks_want = "" if run_marks_want == "none"
        check "expected run marks #{run_marks_want.inspect}, got #{@manifest.recipe_run_marks.inspect}" do
          @manifest.recipe_run_marks == run_marks_want
        end
      when "link_picker_archived"
        # Which picker rows carry the archived marker (#538), by index,
        # comma-separated in drawn order -- `none` for a picker where no
        # candidate is archived.
        #
        # **`none` is the arm that matters most here**, and it is the one
        # a corpus with nothing archived would satisfy for free. The
        # picker is the one surface that ALWAYS offers archived notes --
        # no filter, no opt-out -- so a scenario with an archived note
        # and a scenario without it must produce different lines here, or
        # the marker is being asserted by a fixture rather than by the
        # code. The two together are the control; either alone is not.
        #
        # Indices rather than titles because a title can repeat: two
        # notes called "Notes" is the exact case the picker's `detail`
        # exists for, and an assertion keyed on the title would be
        # ambiguous in the one situation this pane is built around.
        archived_want = line.split(' ', 2)[1]? || ""
        archived_want = "" if archived_want == "none"
        expected_archived = archived_want.split(',').map(&.strip).reject(&.empty?).map(&.to_i)
        check "expected archived picker rows #{expected_archived.inspect}, " \
              "got #{@manifest.link_picker_archived.inspect}" do
          @manifest.link_picker_archived == expected_archived
        end
      when "settings_shaders"
        # Rest of line, unquoted -- the sentence has spaces in it by
        # nature. The row is drawn only in `Mode::Settings`, so a rule
        # using this on any other scenario asserts against "" and says
        # so, rather than quietly matching a stale frame.
        shader_row_want = line.split(' ', 2)[1]? || ""
        check "expected settings shader row #{shader_row_want.inspect}, " \
              "got #{@manifest.settings_shader_message.inspect}" do
          @manifest.settings_shader_message == shader_row_want
        end
      when "settings_shader_button"
        # The label, and "none" for a file with no shaders, which draws no
        # button. Since review 2045 item 2 A an untrusted file's row says
        # "Enable"; pair it with `settings_shader_warning`, since "Enable
        # is only ever offered with the warning on screen" is the
        # security property here, not a layout detail.
        shader_btn_want = line.split(' ', 2)[1]? || "none"
        check "expected settings shader button #{shader_btn_want.inspect}, " \
              "got #{@manifest.settings_shader_button.inspect}" do
          @manifest.settings_shader_button == shader_btn_want
        end
      when "settings_shader_warning"
        # `settings_shader_warning <text>` or `none` -- the muted line
        # drawn under the shader row, which is in the form only while the
        # file has shaders that are not enabled (review 2045 item 2 A).
        warn_want = line.split(' ', 2)[1]? || "none"
        warn_got = @manifest.settings_shader_warning
        warn_got = "none" if warn_got.empty?
        check "expected settings shader warning #{warn_want.inspect}, got #{warn_got.inspect}" do
          warn_got == warn_want
        end
      when "shader_offer"
        # `shader_offer <sentence>` or `none`: the gold strip's words as
        # drawn, and none when the strip is down (SHADER-TRUST, REVIEW
        # 2247 items 2 and 4).
        offer_want = line.split(' ', 2)[1]? || "none"
        offer_got = @manifest.shader_offer_message
        offer_got = "none" if offer_got.empty?
        check "expected shader offer #{offer_want.inspect}, got #{offer_got.inspect}" do
          offer_got == offer_want
        end
      when "shader_states"
        # `shader_states <name:why> ...`, every shader's answer in the
        # file's order: off, stopped, signed, allowed or waiting.
        states_want = line.split(' ', 2)[1]? || ""
        check "expected shader states #{states_want.inspect}, got #{@manifest.shader_states.inspect}" do
          @manifest.shader_states == states_want
        end
      when "settings_menu"
        # The settings panel's popup strip, comma-separated and in drawn
        # order, each row spelled `label=action` -- `settings_menu Edit
        # theme...=theme-editor, Tracing...=tracing, Close=escape`.
        #
        # Split on comma rather than on the whole line, like `menu` and
        # `backlinks`: a label contains spaces (`Edit theme...`) and
        # never a comma.
        want_strip = line.split(' ', 2)[1]? || ""
        want_strip = "" if want_strip == "none"
        expected_strip = want_strip.split(',').map(&.strip).reject(&.empty?)
        check "settings_menu: expected #{expected_strip.inspect}, " \
              "got #{@manifest.settings_menu.inspect}" do
          @manifest.settings_menu == expected_strip
        end
      when "tracing_enabled"
        # The checkbox, as a **setting** rather than as pixels -- and it
        # is the assertion ADR-0044 §7 is entirely about. A ticked box
        # and an unticked one are twelve pixels apart to a diff, and the
        # difference between them is whether this editor is talking to
        # the network.
        tracing_on_want = parts[1] == "true"
        check "expected tracing_enabled #{tracing_on_want}, " \
              "got #{@manifest.tracing_enabled}" do
          @manifest.tracing_enabled == tracing_on_want
        end
      when "tracing_endpoint", "tracing_ca_file", "tracing_status"
        # Rest of line, unquoted, and "none" for the empty value -- the
        # same convention `row N title` and `footer_file` use. All three
        # contain spaces, slashes or both by nature.
        #
        # `tracing_status` is the sentence the panel **drew**, so it is
        # `""` outside `Mode::Tracing` and a rule naming it elsewhere
        # fails on the value rather than on a missing key.
        tracing_want = line.split(' ', 2)[1]? || ""
        tracing_want = "" if tracing_want == "none"
        tracing_got = case parts[0]
                      when "tracing_endpoint" then @manifest.tracing_endpoint
                      when "tracing_ca_file"  then @manifest.tracing_ca_file
                      else                         @manifest.tracing_status
                      end
        check "#{parts[0]}: expected #{tracing_want.inspect}, " \
              "got #{tracing_got.inspect}" do
          tracing_got == tracing_want
        end
      when "identity"
        # `identity <field> <value>` -- one field of `App#manifest_identity`:
        # `global` ("off" or the name), `file` ("follows" or "pinned"),
        # and while the walkthrough is open `step`, `title`, `options`
        # (labels joined by " | "), `choice`, `go`, `scope`, `name`,
        # `passphrase_length` and `error`. With a pairing box open, the
        # `person_` fields of `App#manifest_person`; `person_rows_detail` is
        # the Type their code rows' second lines, joined by " | ". Compared
        # as text; `""` is written as an empty value. A field the manifest
        # lacks names the ones it has, so a typo cannot pass.
        identity_key = parts[1]
        identity_want = parts[2..].join(' ')
        identity_want = "" if identity_want == %("")
        identity_got = @manifest.identity[identity_key]?
        check "identity #{identity_key}: expected #{identity_want.inspect}, got #{(identity_got || "no such field (have: #{@manifest.identity.keys.join(", ")})").inspect}" do
          identity_got == identity_want
        end
      when "tracing_state", "tracing_focus"
        # One token each. `tracing_state` is `none` for a process with no
        # tracer installed and a `Burl::OTel::State` member otherwise;
        # `tracing_focus` is `endpoint`, `ca`, or empty outside the
        # panel, spelled `none` here like every other empty value.
        tracing_tok_want = parts[1]? || "none"
        tracing_tok_want = "" if tracing_tok_want == "none" && parts[0] == "tracing_focus"
        tracing_tok_got = parts[0] == "tracing_state" ? @manifest.tracing_state : @manifest.tracing_focus
        check "#{parts[0]}: expected #{tracing_tok_want.inspect}, " \
              "got #{tracing_tok_got.inspect}" do
          tracing_tok_got == tracing_tok_want
        end
      when "session_file"
        # Rest of line, unquoted, like `footer_file` below. The footer
        # says "no file" for an in-memory session whatever sits at its
        # path, so this is how a scenario shows that a file it seeded
        # at that path was there (plan 285, A4).
        session_want = line.split(' ', 2)[1]? || ""
        check "session_file: expected #{session_want.inspect}, got #{@manifest.session_file.inspect}" do
          @manifest.session_file == session_want
        end
      when "footer_file", "footer_save", "footer_chip"
        # Rest of line, unquoted, like `row N title` -- these strings
        # contain spaces by nature (`scenario.burl - 20.0 KB - 6 notes`).
        # Asserting them is what lets a scenario claim it reached a
        # particular *state* rather than merely some text of about the
        # right width: `writing 20.0 KB...` and `saved 14:32` are two
        # frames apart and a golden alone cannot say which one it caught.
        footer_want = line.split(' ', 2)[1]? || ""
        got = case parts[0]
              when "footer_file" then @manifest.footer_file
              when "footer_save" then @manifest.footer_save
              else                    @manifest.footer_chip
              end
        check "#{parts[0]}: expected #{footer_want.inspect}, got #{got.inspect}" do
          got == footer_want
        end
      when "backlinks"
        # The CONTEXT column's BACKLINKS rows, as drawn, comma-separated
        # and in drawn order -- `backlinks A nested note, Second root
        # note`, or `backlinks none` for a note nothing links to.
        #
        # Worth asserting separately from the golden because the two
        # states this column has to get right differ by a few dozen
        # pixels of text in one corner of the frame: a golden proves
        # the corner changed, and only this says it changed to the right
        # two titles rather than to some other note's.
        want_backlinks = line.split(' ', 2)[1]? || ""
        want_backlinks = "" if want_backlinks == "none"
        expected_backlinks = want_backlinks.split(',').map(&.strip).reject(&.empty?)
        # Compared against the *marker-stripped* titles: the row is
        # drawn as `<- Getting started` (the ASCII stand-in for the
        # mockup's `↩`, see App::CONTEXT_BACKLINK_MARKER), and an
        # expectation file that had to spell the marker would be
        # asserting a decoration rather than a link.
        got_backlinks = @manifest.backlinks.map { |t| t.lchop("<- ") }
        check "backlinks: expected #{expected_backlinks.inspect}, got #{got_backlinks.inspect}" do
          got_backlinks == expected_backlinks
        end
      when "path_row"
        # The heading above the text, its titles comma-separated, root
        # first: `path_row Groceries`, or `path_row none` while it is not
        # shown (plan 2623 slice 2b, the heading after a waiting rename).
        want_path = line.split(' ', 2)[1]? || ""
        want_path = "" if want_path == "none"
        expected_path = want_path.split(',').map(&.strip).reject(&.empty?)
        check "path_row: expected #{expected_path.inspect}, got #{@manifest.path_row.inspect}" do
          @manifest.path_row == expected_path
        end
      when "context_side"
        # The CONTEXT column's side (plan 285 HV2): `context_side
        # history`, or `context_side context`.
        want_side = line.split(' ', 2)[1]? || ""
        check "context_side: expected #{want_side.inspect}, got #{@manifest.context_side.inspect}" do
          @manifest.context_side == want_side
        end
      when "history"
        # The HISTORY side's rows as drawn, joined by ` ; ` since a title
        # or a detail can hold a comma: `history [x] with the notes under
        # it ; TODAY ; 10:42 Welcome edited / +1 line [Roll back]`, or
        # `history none` when the side is not drawn.
        want_history = line.split(' ', 2)[1]? || ""
        expected_history = want_history == "none" ? [] of String : want_history.split(" ; ").map(&.strip)
        check "history: expected #{expected_history.inspect}, got #{@manifest.history.inspect}" do
          @manifest.history == expected_history
        end
      when "history_band"
        # The band over an old version, or `history_band none`.
        want_band = line.split(' ', 2)[1]? || ""
        want_band = "" if want_band == "none"
        check "history_band: expected #{want_band.inspect}, got #{@manifest.history_band.inspect}" do
          @manifest.history_band == want_band
        end
      when "searches", "filters", "views"
        # #497's SEARCHES rows and the FILTERS rows under them, as
        # drawn, comma-separated and in drawn order --
        # `searches TASKS  4 x`, or `searches none` for a session
        # holding no references.
        #
        # **Asserted after truncation, which is the point.** A reference
        # row is query + scope + count + `x` fitted into 208 pixels at
        # the 220 default and 158 at the 170 minimum, and note 81 §14 Q1
        # is explicit that every width from 170 up must draw
        # everything. A rule against the untruncated text would pass at
        # both widths and prove nothing about either; this one fails the
        # moment the fitting changes what a reader can actually read.
        #
        # #507's `views` joins them on identical terms: the saved-view
        # band at the top of the outline column, its rows as drawn,
        # chevron and indent included -- `views > Open burl work | v
        # Inbox |     +burl`. The chevron is in the string because
        # expanded-versus-collapsed is what AC 6 is about, and a golden
        # renders that difference as three pixels.
        #
        # The three share an arm because they are the same shape three
        # times -- a list of drawn strings from one section -- and more
        # arms would be the same eight lines with one word changed.
        #
        # **Rows are separated by ` | `, not by a comma**, which every
        # other list directive in this file uses. That is not
        # gratuitous: **a comma is content here.** A scope label joins
        # several notes with `", "` (`Examples, -Welcome`) and the kinds
        # row joins its words the same way, so a comma-separated
        # expectation cannot tell one row containing a comma from two
        # rows. It was written with commas first and
        # `searches-kinds-filtered` failed as
        # `expected ["tasks", "tags"], got ["tasks, tags"]` -- the
        # grammar eating its own content, on the first frame that had
        # any. `backlinks` and `attachments` above have the same latent
        # hazard and have not met it, because a note title with a comma
        # in it is rarer than a two-word list.
        want_rows = line.split(' ', 2)[1]? || ""
        want_rows = "" if want_rows == "none"
        expected_rows = want_rows.split(" | ").map(&.strip).reject(&.empty?)
        got_rows = case parts[0]
                   when "searches" then @manifest.searches
                   when "filters"  then @manifest.filters
                   else                 @manifest.views
                   end
                     .map(&.strip)
        check "#{parts[0]}: expected #{expected_rows.inspect}, got #{got_rows.inspect}" do
          got_rows == expected_rows
        end
      when "links_out"
        # The CONTEXT column's LINKS OUT rows (D7, ticket #1), as drawn,
        # comma-separated and in drawn order: resolved links first,
        # ordered by title the way `Notes#links_out` returns them, then
        # dangling ones with the `(new)` suffix they are drawn with.
        # `links_out none` for a note that points nowhere.
        #
        # The suffix is deliberately *not* stripped, unlike the `-> `
        # marker below it: `(new)` is not decoration, it is the whole
        # difference between a link and a typo, and an expectation that
        # could not tell those apart would pass on either.
        want_links = line.split(' ', 2)[1]? || ""
        want_links = "" if want_links == "none"
        expected_links = want_links.split(',').map(&.strip).reject(&.empty?)
        got_links = @manifest.links_out.map { |t| t.lchop("-> ") }
        check "links_out: expected #{expected_links.inspect}, got #{got_links.inspect}" do
          got_links == expected_links
        end
      when "context_calls", "context_used_by", "context_fence_calls"
        # Plan 430, VERBLINKS: the section's header and rows as drawn,
        # joined by " | " -- `context_calls v CALLS (1) | => Archive both
        # | = Rename (built-in)` -- or `absent` for a frame that drew no
        # such section. The header is compared, so a count or a collapsed
        # chevron is part of the claim.
        want_section = line.split(' ', 2)[1]? || ""
        got_section = case parts[0]
                      when "context_calls"   then @manifest.context_calls
                      when "context_used_by" then @manifest.context_used_by
                      else                        @manifest.context_fence_calls
                      end
        expected_section = want_section == "absent" ? nil : want_section.split(" | ").map(&.strip)
        check "#{parts[0]}: expected #{expected_section.inspect}, got #{got_section.inspect}" do
          got_section == expected_section
        end
      when "body_verbs"
        # Plan 430, VERBLINKS: the verb notes the body's verb-ink runs
        # follow to, comma-separated in draw order, or `none`. A verb
        # whose words wrap, or are split by a value, is one entry per run.
        want_verbs = line.split(' ', 2)[1]? || ""
        want_verbs = "" if want_verbs == "none"
        expected_verbs = want_verbs.split(',').map(&.strip).reject(&.empty?)
        got_verbs = @manifest.body_verbs.map(&.target)
        check "expected body verbs #{expected_verbs.inspect}, got #{got_verbs.inspect}" do
          got_verbs == expected_verbs
        end
      when "annotations"
        # `annotations <n>` -- how many ANNOTATIONS rows were drawn (plan
        # 185 slice 3); 0 where the section is absent, which is every note
        # with no remark.
        want_annotation_rows = parts[1].to_i
        check "annotations: expected #{want_annotation_rows} rows, got #{@manifest.annotations.inspect}" do
          @manifest.annotations.size == want_annotation_rows
        end
      when "guidance_waiting"
        # `guidance_waiting true|false` -- whether the open guidance box
        # draws its text as written, because it waits for a press.
        want_guidance_waiting = parts[1]? == "true"
        check "expected guidance_waiting #{want_guidance_waiting}, got #{@manifest.guidance_waiting}" do
          @manifest.guidance_waiting == want_guidance_waiting
        end
      when "guidance_box_row"
        # `guidance_box_row <text>` -- a row the guidance box drew this
        # frame reads exactly <text>.
        want_guidance_box_row = line.split(' ', 2)[1]? || ""
        check "expected a guidance box row #{want_guidance_box_row.inspect}, got #{@manifest.guidance_box_rows.inspect}" do
          @manifest.guidance_box_rows.includes?(want_guidance_box_row)
        end
      when "guidance_below"
        # `guidance_below <the line>` or `guidance_below none` -- the line
        # at the box's foot that says how much of a waiting text is below.
        want_guidance_below = line.split(' ', 2)[1]? || ""
        want_guidance_below = "" if want_guidance_below == "none"
        check "expected guidance_below #{want_guidance_below.inspect}, got #{@manifest.guidance_below.inspect}" do
          @manifest.guidance_below == want_guidance_below
        end
      when "guidance_notice"
        # `guidance_notice <the sentence>` or `guidance_notice none` -- what
        # the guidance box draws above its text (DESIGN 2658), whole. `none`
        # is a box that draws no sentence, and a frame with no box open.
        want_guidance_notice = line.split(' ', 2)[1]? || ""
        want_guidance_notice = "" if want_guidance_notice == "none"
        check "expected guidance_notice #{want_guidance_notice.inspect}, got #{@manifest.guidance_notice.inspect}" do
          @manifest.guidance_notice == want_guidance_notice
        end
      when "guidance_standing"
        # `guidance_standing none|same|lines_differ|not_in_force` -- how the
        # selected note's guidance lines stand against its stored text.
        want_guidance_standing = parts[1]? || ""
        check "expected guidance_standing #{want_guidance_standing}, got #{@manifest.guidance_standing}" do
          @manifest.guidance_standing == want_guidance_standing
        end
      when "guidance_row"
        # `guidance_row <i> <row as drawn>` -- one GUIDANCE row, whole,
        # marker included: `->[ show ]`, or on a fork's top note `from
        # home, read-only` above it (plan 412, F1b). One row per rule, as
        # `annotation` below, because that mark holds a comma.
        guidance_index = parts[1].to_i
        want_guidance_row = line.split(' ', 3)[2]? || ""
        check "guidance_row #{guidance_index}: expected #{want_guidance_row.inspect}, got #{@manifest.guidance_rows[guidance_index]?.inspect}" do
          @manifest.guidance_rows[guidance_index]? == want_guidance_row
        end
      when "annotation"
        # `annotation <i> <row as drawn>` -- one row, whole: `| first words
        # 2` for a line, `| (line deleted) snapshot [x]` for an orphan. One
        # row per rule, because a row's words may hold a comma.
        annotation_index = parts[1].to_i
        want_annotation_row = line.split(' ', 3)[2]? || ""
        check "annotation #{annotation_index}: expected #{want_annotation_row.inspect}, got #{@manifest.annotations[annotation_index]?.inspect}" do
          @manifest.annotations[annotation_index]? == want_annotation_row
        end
      when "annotations_toggle"
        # `annotations_toggle [expand all]` / `[collapse all]`, or `none`
        # where the header carries no button (frame C6).
        want_annotations_toggle = line.split(' ', 2)[1]? || ""
        want_annotations_toggle = "" if want_annotations_toggle == "none"
        check "annotations_toggle: expected #{want_annotations_toggle.inspect}, got #{@manifest.annotations_toggle.inspect}" do
          @manifest.annotations_toggle == want_annotations_toggle
        end
      when "decorate_current", "decorate_picked", "decorate_line", "decorate_chain"
        # Decorate mode's manifest (plan 186 slice 9): the region the
        # pointer names (after any climb), the region a click picked, the
        # mode line's words, and the chain under the pointer innermost
        # first joined with " < ". `none` for an absent value.
        want_decorate = line.split(' ', 2)[1]? || ""
        want_decorate = "" if want_decorate == "none"
        got_decorate = case parts[0]
                       when "decorate_current" then @manifest.decorate_current
                       when "decorate_picked"  then @manifest.decorate_picked
                       when "decorate_line"    then @manifest.decorate_line
                       else                         @manifest.decorate_chain.join(" < ")
                       end
        check "#{parts[0]}: expected #{want_decorate.inspect}, got #{got_decorate.inspect}" do
          got_decorate == want_decorate
        end
      when "bind_rows"
        # The bind panel's list, comma-separated, "none (undecorated)" first.
        want_bind_rows = (line.split(' ', 2)[1]? || "").split(',').map(&.strip).reject(&.empty?)
        check "bind_rows: expected #{want_bind_rows.inspect}, got #{@manifest.bind_rows.inspect}" do
          @manifest.bind_rows == want_bind_rows
        end
      when "bind_selected"
        # The selected row of the bind panel; -1 when no panel is up.
        want_bind_selected = parts[1].to_i
        check "bind_selected: expected #{want_bind_selected}, got #{@manifest.bind_selected}" do
          @manifest.bind_selected == want_bind_selected
        end
      when "bind_preview"
        # `bind_preview <shader>`, or `none` when nothing is previewed.
        want_preview = parts[1]? || "none"
        got_preview = @manifest.bind_preview.empty? ? "none" : @manifest.bind_preview
        check "bind_preview: expected #{want_preview}, got #{got_preview}" do
          got_preview == want_preview
        end
      when "bind_reach"
        # `bind_reach <state>`, the manifest's words for the reach row.
        want_reach = line.split(' ', 2)[1]? || "none"
        check "bind_reach: expected #{want_reach.inspect}, got #{@manifest.bind_reach.inspect}" do
          @manifest.bind_reach == want_reach
        end
      when "bind_hints"
        # `bind_hints <n>` -- shader rows wearing "not trusted - preview off".
        want_hints = parts[1].to_i
        check "bind_hints: expected #{want_hints}, got #{@manifest.bind_hints}" do
          @manifest.bind_hints == want_hints
        end
      when "binding"
        # `binding <region> <shader>` -- the bindings table, read back by
        # the app after the frame; `none` for a region with no row.
        binding_region = parts[1]
        want_binding = parts[2]? || "none"
        got_binding = @manifest.bindings[binding_region]? || "none"
        check "binding #{binding_region}: expected #{want_binding}, got #{got_binding}" do
          got_binding == want_binding
        end
      when "shader_editor"
        # `shader_editor <name>`, or `none` when it is not open (plan 186
        # slice 10). A new shader's name is its name field's text.
        want_se = parts[1]? || "none"
        got_se = @manifest.shader_editor_name.empty? ? "none" : @manifest.shader_editor_name
        check "shader_editor: expected #{want_se}, got #{got_se}" do
          got_se == want_se
        end
      when "shader_compiled"
        # `ok`, `failed`, `not-yet` (opened, not compiled), or `closed`.
        want_sc = parts[1]? || ""
        check "shader_compiled: expected #{want_sc}, got #{@manifest.shader_compiled}" do
          @manifest.shader_compiled == want_sc
        end
      when "shader_marked"
        # The source lines the log marks, comma-separated; `none` for none.
        want_sm = (parts[1]? || "none") == "none" ? [] of Int32 : parts[1].split(',').map(&.to_i)
        check "shader_marked: expected #{want_sm.inspect}, got #{@manifest.shader_marked.inspect}" do
          @manifest.shader_marked == want_sm
        end
      when "shader_dirty"
        want_sd = parts[1]? == "true"
        check "shader_dirty: expected #{want_sd}, got #{@manifest.shader_dirty}" do
          @manifest.shader_dirty == want_sd
        end
      when "shader_log_line"
        # `shader_log_line <i> <text>`: the log's line i (from 0), exactly.
        sl_index = parts[1].to_i
        want_sl = line.split(' ', 3)[2]? || ""
        got_sl = @manifest.shader_log[sl_index]? || "(no line #{sl_index})"
        check "shader_log_line #{sl_index}: expected #{want_sl.inspect}, got #{got_sl.inspect}" do
          got_sl == want_sl
        end
      when "citations"
        # The CONTEXT column's CITATIONS rows (plan note 188, slice 6, frame
        # C4), as drawn, comma-separated, in number order: `1  A nested note`,
        # the number and two spaces and the source's title. A missing line's
        # row keeps the title as written and says `(line missing)`, as its
        # LINKS OUT row does. `citations none` where the section is absent --
        # which is every note with no reference inside a sentence.
        want_cites = line.split(' ', 2)[1]? || ""
        want_cites = "" if want_cites == "none"
        expected_rows = want_cites.split(',').map(&.strip).reject(&.empty?)
        check "citations: expected #{expected_rows.inspect}, got #{@manifest.citations.inspect}" do
          @manifest.citations == expected_rows
        end
      when "body_scroll"
        # `body_scroll <rows>` -- how far the body pane is scrolled. A
        # citation's marker and its CITATIONS row both scroll to its card;
        # a scrolled body and a short one photograph alike, so this is the
        # number that says the click moved it (`context_scroll`'s reason).
        want_rows = parts[1].to_i
        check "expected body_scroll #{want_rows}, got #{@manifest.body_scroll}" do
          @manifest.body_scroll == want_rows
        end
      when "task_counts"
        # The CONTEXT column's TASKS count row (ticket #293), as drawn:
        #
        #   task_counts 3 open - 4 done
        #   task_counts                 <- the section is not drawn here
        #
        # The rest of the line unquoted, like `todo_project` below --
        # the row's own separator is ` - `, so a comma split would be
        # measuring nothing, and a bare keyword asserts the empty string
        # the way it does there. That empty form is half of what this
        # rule is for: "a prose note grows no TASKS section" is a claim
        # only the absent case can make, and it is the decision #293
        # made against `TASKS (0)`.
        #
        # This is the assertion no golden can make, and the column has
        # no sharper case of it: the section is two numbers. Ink under
        # LINKS OUT proves the section drew; only this proves it drew
        # `3 open - 4 done` rather than `4 open - 3 done`, which is the
        # same glyphs in the same places.
        want_counts = line.split(' ', 2)[1]? || ""
        check "task_counts: expected #{want_counts.inspect}, got #{@manifest.task_counts.inspect}" do
          @manifest.task_counts == want_counts
        end
      when "completed_tasks"
        # #296's reading-view filter, on the frame that drew its button:
        #
        #   completed_tasks hidden    <- the done tasks are off screen
        #   completed_tasks shown     <- the button is there, unpressed
        #   completed_tasks           <- there is no button on this frame
        #
        # One word, so this could have been a `parts[1]` rule; it splits
        # like `task_counts` above anyway, because the empty form is the
        # one that needs a spelling and `parts[1]` on a bare keyword is
        # an `IndexError` rather than `""`.
        #
        # **This is the rule the whole ticket rests on**, and it is the
        # widest gap between a golden and a claim anywhere in this file.
        # Hiding a note's finished tasks removes rows from the body
        # pane, and no pixel distinguishes "a task was filtered out"
        # from "the note is shorter than you thought" -- a photograph of
        # three tasks says nothing about a fourth. Pair it with
        # `task_counts` (which is deliberately *not* filtered: the count
        # is what tells the reader the hidden rows exist) and with
        # `body_text` (which proves nothing was written), and the three
        # lines together say the thing #296 is about: the rows went, the
        # filter is why, and the file still says what it said.
        #
        # The word is the state, not the button's label -- see
        # `TaskList.filter_label`, whose label names the verb and would
        # read backwards here.
        want_filter = line.split(' ', 2)[1]? || ""
        check "completed_tasks: expected #{want_filter.inspect}, " \
              "got #{@manifest.completed_tasks.inspect}" do
          @manifest.completed_tasks == want_filter
        end
      when "todo_labels"
        # The CONTEXT column's TODO section, as its four labels were
        # drawn, comma-separated and in row order --
        # `todo_labels PRIORITY, DUE, PROJECT 1/2, CONTEXT 1/3` -- or
        # `todo_labels none` for a frame where the section is absent.
        #
        # The `1/3` is ticket #182 and it is what this rule is for. The
        # PROJECT and CONTEXT controls name the *first* tag of their
        # kind and edit that one in place, deliberately (#178), and
        # before this they looked exactly like controls that named all
        # of them. A golden can only say that some grey glyphs beside
        # the word PROJECT changed; this says the row admits to three
        # projects and names one.
        #
        # Same comma split and same `none` spelling as `attachments`
        # and `links_out` below and above: a label never contains a
        # comma, and an empty list has to be *sayable* or "the section
        # is not drawn here" is an assertion no scenario can make.
        want_todo = line.split(' ', 2)[1]? || ""
        want_todo = "" if want_todo == "none"
        expected_todo = want_todo.split(',').map(&.strip).reject(&.empty?)
        check "todo_labels: expected #{expected_todo.inspect}, got #{@manifest.todo_labels.inspect}" do
          @manifest.todo_labels == expected_todo
        end
      when "todo_project", "todo_context", "todo_pairs", "todo_tag_panel",
           "todo_pairs_panel", "todo_ike"
        # The TODO section's two tag rows and its editor (ticket #183),
        # its PAIRS row (#284), that row's editor (#285) and the
        # quadrant those chips write (#325), each the
        # rest of the line unquoted, like `hint` and `footer_file` -- a
        # tag is `\S+` and may contain a comma (`@desk,` is in the demo
        # fixture), so the comma split the sections above use would cut
        # one in half.
        #
        #   todo_project +family +urgent
        #   todo_context @phone (3)
        #   todo_pairs rec:1m id:7
        #   todo_tag_panel REMOVE +family | ADD +burl +docs (2 more)
        #   todo_pairs_panel REMOVE rec:1m id:7 | IKE DO SCHEDULE DELEGATE DROP | SET
        #   todo_ike schedule
        #
        # `todo_ike` is the odd one and is the sharpest: it is read off
        # the *line* through `Burl::Ike` rather than off any control, so
        # it says the pair went onto the text rather than that four
        # chips were drawn. It is also the only one of the six that is
        # not about a control being open -- a scenario can click a
        # quadrant, close the panel, and still assert what it did.
        #
        # The bare keyword with nothing after it asserts the empty
        # string, which is what the rows say when the section is not
        # drawn and what either panel says when it is shut.
        #
        # `todo_pairs_panel`'s third part is the refusal the editor is
        # drawing, and the assertion that a bad token was *refused* --
        # kept in the field with a message under it, rather than
        # written or silently dropped -- is one the body text alone
        # cannot make, since "unchanged" is also what a commit that did
        # nothing looks like. The field's own text is `field_text`.
        #
        # These are the assertions a golden cannot make. `+family
        # +urgent` and `+family` differ by seven grey glyphs in a 100px
        # box; the difference between them is whether burl's one
        # tag-editing control still edits one tag of a set. `todo_pairs`
        # is the same shape with a subtraction in it: `rec:1m id:7` on
        # a line that also carries `due:` and `pri:A` says those two
        # went to their own rows rather than being listed twice.
        want_tag = line.split(' ', 2)[1]? || ""
        got_tag = case parts[0]
                  when "todo_project"     then @manifest.todo_project
                  when "todo_context"     then @manifest.todo_context
                  when "todo_pairs"       then @manifest.todo_pairs
                  when "todo_pairs_panel" then @manifest.todo_pairs_panel
                  when "todo_ike"         then @manifest.todo_ike
                  else                         @manifest.todo_tag_panel
                  end
        check "#{parts[0]}: expected #{want_tag.inspect}, got #{got_tag.inspect}" do
          got_tag == want_tag
        end
      when "attachments"
        # The CONTEXT column's ATTACHMENTS rows, as drawn,
        # comma-separated and in drawn order (`Attachments#list` orders
        # by filename across all three storage shapes, so this is a
        # stable list, not an incidental one) --
        # `attachments outline.md (1.2 KB), talk.pdf (link)`, or
        # `attachments none` for a note with nothing attached.
        #
        # Nothing is stripped, unlike the backlinks branch above: an
        # attachment row has no marker to strip (see
        # `App::CONTEXT_ATTACHMENT_MARKER`, which is deliberately the
        # empty string), and the size suffix that *is* there is content
        # rather than decoration -- it is the half of the row that comes
        # from the database rather than from the filename, and the only
        # thing separating an embedded file from a `(link)` shortcut on
        # screen. An expectation that dropped it would pass against a
        # column that had lost every size.
        want_attachments = line.split(' ', 2)[1]? || ""
        want_attachments = "" if want_attachments == "none"
        expected_attachments = want_attachments.split(',').map(&.strip).reject(&.empty?)
        check "attachments: expected #{expected_attachments.inspect}, got #{@manifest.attachments.inspect}" do
          @manifest.attachments == expected_attachments
        end
      when "svg_reoffers"
        # Plan 418 slice 1b: the CONTEXT column's "+ copy its N pictures"
        # rows (frame 1b-3), as drawn, comma-separated, or `none`.
        want_reoffers = line.split(' ', 2)[1]? || ""
        want_reoffers = "" if want_reoffers == "none"
        expected_reoffers = want_reoffers.split(',').map(&.strip).reject(&.empty?)
        check "svg_reoffers: expected #{expected_reoffers.inspect}, got #{@manifest.svg_reoffers.inspect}" do
          @manifest.svg_reoffers == expected_reoffers
        end
      when "svg_reoffer_scans"
        # burl-ff's finding A on 4c991163: the "+ copy" rows were
        # recomputed every frame, each a full scan of each SVG. The count
        # over a run, exactly: it moves only when something the rows
        # depend on does.
        want_scans = line.split(' ', 2)[1]?.try(&.strip.to_i?)
        check "svg_reoffer_scans: expected #{want_scans.inspect}, got #{@manifest.svg_reoffer_scans}" do
          !want_scans.nil? && @manifest.svg_reoffer_scans == want_scans
        end
      when "menu"
        # The system menu's rows, comma-separated and in drawn order --
        # `menu New database..., Open database..., Open recent >, ...`,
        # or `menu none` for a frame with the menu closed.
        #
        # The assertion a golden cannot make (ticket #11): "Open recent"
        # replaces the dropdown's rows with the *names of the user's own
        # databases*, and a pixel diff can only say that a panel of about
        # the right size changed. This says the list held `scenario.burl`
        # and nothing else.
        #
        # Split on comma rather than on the whole line, like `backlinks`
        # and `attachments` above: a menu label contains spaces
        # (`New database...`) and never a comma.
        want_menu = line.split(' ', 2)[1]? || ""
        want_menu = "" if want_menu == "none"
        expected_menu = want_menu.split(',').map(&.strip).reject(&.empty?)
        check "menu: expected #{expected_menu.inspect}, got #{@manifest.menu.inspect}" do
          @manifest.menu == expected_menu
        end
      when "menu_chords"
        # `menu_chords Save=Ctrl+S, Quit=Ctrl+Q`: the File menu rows that show
        # a chord, in drawn order, as `label=chord` (#189). Split on comma:
        # a comma key reads `Ctrl+,`, so the split is on comma and space.
        want_chords = (line.split(' ', 2)[1]? || "").split(", ").map(&.strip).reject(&.empty?)
        check "menu_chords: expected #{want_chords.inspect}, got #{@manifest.menu_chords.inspect}" do
          @manifest.menu_chords == want_chords
        end
      when "menu_notes"
        # `menu_notes Read and accept (1)...=Assistants and recipes wait until
        # you accept`: the File menu rows with a line under the label, in
        # drawn order, as `label=line` (REVIEW 3101). Split on " | ", as a
        # line may hold a comma; `menu_notes none` for a menu without one.
        want_notes = (line.split(' ', 2)[1]? || "")
        want_notes = "" if want_notes == "none"
        expected_notes = want_notes.split(" | ").map(&.strip).reject(&.empty?)
        check "menu_notes: expected #{expected_notes.inspect}, got #{@manifest.menu_notes.inspect}" do
          @manifest.menu_notes == expected_notes
        end
      when "notices"
        # The session's notice history, newest first, as `time text`
        # entries joined by " | " -- `notices 14:32:00 b | 14:32:00 a`, or
        # `notices none` for an empty log (plan 285 SLICE 4). Split on the
        # bar, not a comma: a notice's own words hold commas.
        want_notices = (line.split(' ', 2)[1]? || "")
        want_notices = "" if want_notices == "none"
        expected_notices = want_notices.split(" | ").map(&.strip).reject(&.empty?)
        check "notices: expected #{expected_notices.inspect}, got #{@manifest.notices.inspect}" do
          @manifest.notices == expected_notices
        end
      when "tree_filter"
        # The tree filter box's text: `tree_filter start`, or
        # `tree_filter none` for a closed box (DESK-TREENAV, plan 285).
        want_filter = (line.split(' ', 2)[1]? || "")
        want_filter = "" if want_filter == "none"
        check "tree_filter: expected #{want_filter.inspect}, got #{@manifest.tree_filter.inspect}" do
          @manifest.tree_filter == want_filter
        end
      when "menu_highlight"
        # The File menu row the keyboard has highlighted, by its label:
        # `menu_highlight Open database...`, or `menu_highlight none`.
        want_highlight = line.split(' ', 2)[1]? || ""
        want_highlight = "" if want_highlight == "none"
        check "menu_highlight: expected #{want_highlight.inspect}, got #{@manifest.menu_highlight.inspect}" do
          @manifest.menu_highlight == want_highlight
        end
      when "popup_highlight"
        # `menu_highlight`'s spelling, for the mouse-opened menus.
        want_popup = line.split(' ', 2)[1]? || ""
        want_popup = "" if want_popup == "none"
        check "popup_highlight: expected #{want_popup.inspect}, got #{@manifest.popup_highlight.inspect}" do
          @manifest.popup_highlight == want_popup
        end
      when "context_menu_highlight"
        want_parent = line.split(' ', 2)[1]? || ""
        want_parent = "" if want_parent == "none"
        check "context_menu_highlight: expected #{want_parent.inspect}, got #{@manifest.context_menu_highlight.inspect}" do
          @manifest.context_menu_highlight == want_parent
        end
      when "context_submenu"
        # The tree context menu's submenu (#481), spelled like `menu`
        # above: `context_submenu as info, as link`, or
        # `context_submenu none` for a frame with none open.
        #
        # **This rule exists because a scenario could not fail the way
        # the feature broke.** `Copy reference >` resolved its press
        # through `PopupMenu#click`, which closes the menu on any press,
        # so a real click dismissed the parent and opened nothing -- and
        # `mode`, `rows`, `selected` and every tree row read identically
        # whether the submenu opened or not. There was no rule that
        # could go red, and the only other witness was a golden that had
        # not been recorded yet.
        want_sub = line.split(' ', 2)[1]? || ""
        want_sub = "" if want_sub == "none"
        expected_sub = want_sub.split(',').map(&.strip).reject(&.empty?)
        check "context_submenu: expected #{expected_sub.inspect}, " \
              "got #{@manifest.context_submenu.inspect}" do
          @manifest.context_submenu == expected_sub
        end
      when "context_menu"
        # The tree context menu's own rows, in drawn order, spelled like
        # `context_submenu` above -- or `context_menu none` for a frame
        # with it shut.
        #
        # Whole-list equality, never membership, because the order is
        # the thing being asserted: `Delete` has to be the last row
        # (`CONTEXT_MENU_ENTRIES`), and a rule that only checked which
        # rows exist would stay green through the regression that moved
        # it.
        want_ctx = line.split(' ', 2)[1]? || ""
        want_ctx = "" if want_ctx == "none"
        expected_ctx = want_ctx.split(',').map(&.strip).reject(&.empty?)
        check "context_menu: expected #{expected_ctx.inspect}, " \
              "got #{@manifest.context_menu.inspect}" do
          @manifest.context_menu == expected_ctx
        end
      when "hint"
        # The file browser's hint line, as the panel holds it *before*
        # wrapping: `hint could not use scenario.burl: no common root...`.
        # Rest of line, unquoted, like `footer_file` above.
        #
        # The invariant already fails if what was drawn is not this in
        # full, so this is the other half of the same subject: *which*
        # message the panel is showing. Worth stating on a frame whose
        # point is the message -- a golden proves some grey text of
        # about that shape is in the panel, and only this says the
        # refusal is the no-common-root one rather than the empty-forest
        # one beside it, or that the "Attach file" panel names its own
        # button rather than telling the user to press "Open".
        #
        # It is also what makes a rewrite of those strings show up as an
        # edit somebody makes on purpose. #195 rewrote them from another
        # file without anything saying so.
        hint_want = line.split(' ', 2)[1]? || ""
        check "hint: expected #{hint_want.inspect}, got #{@manifest.hint_full.inspect}" do
          @manifest.hint_full == hint_want
        end
      when "serve_intro"
        # The stopped Serve panel's sentence, whole (#420, #433). Rest of
        # line, exact, as `hint` is: which count it says is the claim.
        intro_want = line.split(' ', 2)[1]? || ""
        check "serve_intro: expected #{intro_want.inspect}, got #{@manifest.serve_intro_full.inspect}" do
          @manifest.serve_intro_full == intro_want
        end
      when "serve_words"
        # The running Serve panel's `this machine's words` line, whole
        # (REVIEW 2558 item 5). Rest of line, exact: the words are the
        # claim, and an empty rest says no line was drawn (identity off).
        words_want = line.split(' ', 2)[1]? || ""
        check "serve_words: expected #{words_want.inspect}, got #{@manifest.serve_words.inspect}" do
          @manifest.serve_words == words_want
        end
      when "serve_sign_line"
        # The running Serve panel's line about this computer's key, whole
        # (SIGNBTN). Rest of line, exact: a sentence cut by the wrap reads
        # shorter than the one asked for, and an empty rest says no line
        # was drawn.
        sign_line_want = line.split(' ', 2)[1]? || ""
        check "serve_sign_line: expected #{sign_line_want.inspect}, got #{@manifest.serve_sign_line.inspect}" do
          @manifest.serve_sign_line == sign_line_want
        end
      when "serve_code", "serve_code_button", "serve_asked"
        # The code half of the running panel (REVIEW 2939). Rest of line,
        # exact; an empty rest says none was drawn.
        code_want = line.split(' ', 2)[1]? || ""
        code_got = case line.split(' ', 2)[0]
                   when "serve_code"        then @manifest.serve_code
                   when "serve_code_button" then @manifest.serve_code_button
                   else                          @manifest.serve_asked
                   end
        check "#{line.split(' ', 2)[0]}: expected #{code_want.inspect}, got #{code_got.inspect}" do
          code_got == code_want
        end
      when "code_use"
        # `code_use N TEXT`: the Nth line of the notice that a code was used,
        # its buttons last; `code_use none` says it was not drawn.
        parts = line.split(' ', 3)
        if parts[1]? == "none"
          check "code_use: expected no notice, got #{@manifest.code_uses.inspect}" { @manifest.code_uses.nil? }
        else
          use_got = @manifest.code_uses.try(&.[parts[1].to_i]?)
          check "code_use #{parts[1]}: expected #{parts[2]?.inspect}, got #{use_got.inspect}" { use_got == parts[2]? }
        end
      when "serve_sign_button"
        # The button under that line, by its label, `!` before a greyed
        # one. An empty rest says no button was drawn.
        sign_button_want = line.split(' ', 2)[1]? || ""
        check "serve_sign_button: expected #{sign_button_want.inspect}, got #{@manifest.serve_sign_button.inspect}" do
          @manifest.serve_sign_button == sign_button_want
        end
      when "merge_preview"
        # `merge_preview <source> <notes> <blocks> <conflicts>`, and
        # `merge_preview_base <rest of line>` below for the sentence.
        #
        # One key for the four numbers because they are one claim: this
        # is what draining that file would do. Splitting them would let
        # a scenario assert the conflict count and quietly stop
        # asserting which file it was about, which is the half that
        # makes the rest mean anything.
        check "merge_preview: expected #{parts[1..4].join(" ")}, got " \
              "#{@manifest.merge_preview_source} #{@manifest.merge_preview_notes} " \
              "#{@manifest.merge_preview_blocks} #{@manifest.merge_preview_conflicts}" do
          @manifest.merge_preview_source == parts[1] &&
            @manifest.merge_preview_notes == parts[2].to_i &&
            @manifest.merge_preview_blocks == parts[3].to_i &&
            @manifest.merge_preview_conflicts == parts[4].to_i
        end
      when "held_forks_rows"
        # `held_forks_rows <title> | <served> | <holds> ; ...`: the panel's
        # cards in order, one per ` ; `.
        rows_want = (line.split(' ', 2)[1]? || "").split(" ; ").reject(&.empty?)
        check "held_forks_rows: expected #{rows_want.inspect}, got #{@manifest.held_forks_rows.inspect}" do
          @manifest.held_forks_rows == rows_want
        end
      when "held_forks_confirm"
        want = line.split(' ', 2)[1]? || ""
        check "held_forks_confirm: expected #{want.inspect}, got #{@manifest.held_forks_confirm.inspect}" do
          @manifest.held_forks_confirm == want
        end
      when "merge_preview_lines"
        # `merge_preview_lines <kind>  <text> | <kind>  <text> ...`: the
        # preview's lines, all of them, in order (plan 1009,
        # TABLE-RESOLVE, R1). ` | ` separates them, since a line holds
        # spaces.
        preview_lines_want = (line.split(' ', 2)[1]? || "").split(" | ").reject(&.empty?)
        check "merge_preview_lines: expected #{preview_lines_want.inspect}, got #{@manifest.merge_preview_lines.inspect}" do
          @manifest.merge_preview_lines == preview_lines_want
        end
      when "merge_preview_shown", "merge_preview_count"
        # `merge_preview_shown <row> | <row> ...`: the rows the panel drew
        # after its fit, all of them, in drawing order: the heading
        # "outside the fork", `(blank)` for the blank row under a fork's
        # outside rows, each change as `<kind>  <text>`, and "... and N
        # more". `merge_preview_count <line> | <line>`: a fork's count
        # line as wrapped, and nothing after it for a panel that draws
        # none (plan 280, PREVIEWGAPS).
        preview_rows_want = (line.split(' ', 2)[1]? || "").split(" | ").reject(&.empty?)
        preview_rows_got = parts[0] == "merge_preview_shown" ? @manifest.merge_preview_shown : @manifest.merge_preview_count
        check "#{parts[0]}: expected #{preview_rows_want.inspect}, got #{preview_rows_got.inspect}" do
          preview_rows_got == preview_rows_want
        end
      when "merge_preview_declined"
        # `merge_preview_declined <n>` (#376): how many reorders the drain
        # would decline. A scenario that photographs the footer after Apply
        # asserts this on the frame before it, so a fixture that reordered
        # nothing cannot pass as a footer that stayed silent.
        want = parts[1].to_i
        check "merge_preview_declined: expected #{want}, got #{@manifest.merge_preview_declined}" do
          @manifest.merge_preview_declined == want
        end
      when "import_stop_row", "import_stop_button", "import_stop_pull_row", "import_stop_preview"
        # Plan 2542, REBUILDWAY: rest of line, as drawn; nothing after the
        # word asserts the frame draws none.
        want = line.split(' ', 2)[1]? || ""
        got = @manifest.import_stop[parts[0].lchop("import_stop_")]? || ""
        check "#{parts[0]}: expected #{want.inspect}, got #{got.inspect}" do
          got == want
        end
      when "merge_preview_base"
        # The sentence #430's fields are rendered into, asserted as text
        # -- because the failure it exists to catch is a *wording* one.
        # The first draft printed the raw `fork:a77f28...` name, which
        # is unreadable and is the same failure as the bare hash #430
        # replaced; a golden showed it and no rule could have.
        want = line.split(' ', 2)[1]? || ""
        check "merge_preview_base: expected #{want.inspect}, " \
              "got #{@manifest.merge_preview_base.inspect}" do
          @manifest.merge_preview_base == want
        end
      when "merge_preview_title", "merge_preview_fork", "merge_preview_outside", "merge_preview_linked",
           "merge_preview_attachments", "merge_preview_settings", "merge_preview_identity",
           "merge_preview_decoration", "merge_preview_trust", "merge_preview_trusted"
        # `merge_preview_identity` is plan 412 F4a's link-statements line,
        # and with nothing after it asserts the panel draws none.
        # Plan 412 F2: the panel's title, and a fork's file line and the
        # line naming the notes it left alone, each asserted as text for
        # `merge_preview_base`'s reason. The fork line is the whole one,
        # before the panel cuts its title to fit. F2b adds the line a fork
        # whose folder was not found carries.
        # `merge_preview_attachments` is ADR-0055's count line, and with
        # nothing after it asserts the panel draws none.
        # `merge_preview_settings` is the file-settings line (plan 285
        # SETTINGSCOUNT) as drawn, after fitting, the same way.
        # `merge_preview_decoration` is plan 1857 FORKDECOR's head and rows,
        # joined by " | ", and empty when the panel draws none.
        # `merge_preview_trust` is the trust line (REVIEW 3054) and
        # `merge_preview_trusted` the line of what trusted gives, each as
        # drawn, and with nothing after it asserts the panel draws none.
        want = line.split(' ', 2)[1]? || ""
        got = case parts[0]
              when "merge_preview_title"       then @manifest.merge_preview_title
              when "merge_preview_fork"        then @manifest.merge_preview_fork
              when "merge_preview_outside"     then @manifest.merge_preview_outside
              when "merge_preview_attachments" then @manifest.merge_preview_attachments
              when "merge_preview_settings"    then @manifest.merge_preview_settings
              when "merge_preview_identity"    then @manifest.merge_preview_identity
              when "merge_preview_decoration"  then @manifest.merge_preview_decoration
              when "merge_preview_trust"       then @manifest.merge_preview_trust
              when "merge_preview_trusted"     then @manifest.merge_preview_trusted
              else                                  @manifest.merge_preview_linked
              end
        check "#{parts[0]}: expected #{want.inspect}, got #{got.inspect}" do
          got == want
        end
      when "selected"
        want = parts[1].to_i
        check "expected row #{want} selected, got #{@manifest.selected}" do
          @manifest.selected == want
        end
      when "row"
        index = parts[1].to_i
        field = parts[2]
        # Rest of line, so titles may contain spaces without quoting.
        want = parts[3..].join(' ')
        row = @manifest.row(index)
        if row.nil?
          @checked += 1
          @failures << "#{path}:#{lineno}: no row #{index} was drawn"
          next
        end
        case field
        when "title"
          check "row #{index} title: expected #{want.inspect}, got #{row.title.inspect}" do
            row.title == want
          end
        when "text"
          check "row #{index} text: expected #{want.inspect}, got #{row.text.inspect}" do
            row.text == want
          end
        when "depth"
          check "row #{index} depth: expected #{want}, got #{row.depth}" do
            row.depth == want.to_i
          end
        when "marker"
          # "none" spells the empty marker, which is otherwise an
          # invisible trailing token and easy to write by accident.
          expected = want == "none" ? "" : want
          check "row #{index} marker: expected #{expected.inspect}, got #{row.marker.inspect}" do
            row.marker == expected
          end
        when "count"
          # `row N count <k>` -- how many notes the section on that row
          # holds (#538): every note under it, at any depth (REVIEW 2078
          # Q2), so a collapsed row can expand into fewer rows than this.
          #
          # **The reason this directive exists rather than asserting the
          # title.** The row draws its title and then the count after it,
          # but `title` in the manifest is `notes.title` -- the note's own
          # title, `Archive` -- so a count drawn into the string and
          # nowhere else would be visible to a golden and invisible to
          # every rule. A golden can see that a number is drawn; it
          # cannot say the number is 3 rather than 8. This field is what
          # makes the number itself able to go red.
          #
          # **A row with no section fails by name**, which is the
          # no-standing half: the manifest omits the key for every
          # ordinary note, so `row 3 count 0` against a leaf reports that
          # the row has no count rather than quietly comparing against a
          # zero nobody wrote. A guard that fires where it has no
          # standing is invisible to every test built around it firing
          # where it should.
          if actual = row.section_count
            check "row #{index} count: expected #{want}, got #{actual}" do
              actual == want.to_i
            end
          else
            @checked += 1
            @failures << "#{path}:#{lineno}: row #{index} has no count -- " \
                         "it is not a section row"
          end
        when "id", "id_bbox", "id_ink", "title_clip"
          # `row N id <text>|none`, `row N id_bbox x y w h`,
          # `row N id_ink hint|row`, `row N title_clip <x>`: the note id
          # the row drew at the pane's right edge, and where its title
          # was cut (#354). The last three fail by name on a row that
          # drew no id, which is the usual mistake: a rule aimed at a
          # frame with ids off.
          id_info = row.note_id
          if !row.note_id_reported
            @checked += 1
            @failures << "#{path}:#{lineno}: row #{index} reports no note_id -- " \
                         "the manifest predates note ids"
          elsif field == "id"
            got_id = id_info.try(&.text) || "none"
            check "row #{index} id: expected #{want.inspect}, got #{got_id.inspect}" do
              got_id == want
            end
          elsif id_info.nil?
            @checked += 1
            @failures << "#{path}:#{lineno}: row #{index} drew no note id"
          elsif field == "id_bbox"
            want_box = parts[3..].map(&.to_i?)
            if want_box.size != 4 || want_box.any?(&.nil?)
              @checked += 1
              @failures << "#{path}:#{lineno}: id_bbox wants four integers (x y w h), got #{parts[3..].join(' ').inspect}"
            else
              expected_box = want_box.map(&.not_nil!)
              check "row #{index} id_bbox: expected #{expected_box.inspect}, got #{id_info.bbox.inspect}" do
                id_info.bbox == expected_box
              end
            end
          elsif field == "id_ink"
            check "row #{index} id_ink: expected #{want.inspect}, got #{id_info.ink.inspect}" do
              id_info.ink == want
            end
          else
            check "row #{index} title_clip: expected #{want}, got #{id_info.clip_x}" do
              id_info.clip_x == want.to_s.to_i?
            end
          end
        when "icon"
          # `row N icon <value>` -- what `notes.icon` holds for the note
          # on that row (ADR-0023 §4, ticket #123), as stored, in the
          # `marker:`/`shader:` namespace `Burl::UI::Icon` defines.
          #
          # "none" spells the default, the same way it does for `marker`
          # directly below, and for the same reason: the empty value is
          # otherwise an invisible trailing token that is easy to write
          # by accident and impossible to read back.
          #
          # This is deliberately not `marker`: `marker` is the chevron
          # the row spells, and this is what the note carries. Since
          # #122 there is a third, `slot_paint` below, for what the
          # frame actually did with it. A rule can assert that an icon
          # was written, and separately that it was *painted*, without
          # asserting one pixel about what a GPU made of it -- which is
          # the whole test story ADR-0023 §4 asks for.
          expected = want == "none" ? "" : want
          check "row #{index} icon: expected #{expected.inspect}, got #{row.icon.inspect}" do
            row.icon == expected
          end
        when "slot_paint"
          # `row N slot_paint marker|glyph|shader|none` -- what went into
          # the slot (ADR-0023 §3, ticket #122).
          #
          # The assertion that holds the shader boundary without a
          # golden: `icon shader:diamond` plus `slot_paint marker` is a
          # row burl declined to run GLSL for, which is every untrusted
          # file, every shader a file has lost, and every source that
          # would not compile. `slot_paint shader` is the opposite claim
          # and is still not a claim about pixels -- a quad was queued
          # and drawn under its own uniforms, and what it looks like is
          # the shader author's business.
          check "row #{index} slot_paint: expected #{want.inspect}, got #{row.slot_paint.inspect}" do
            row.slot_paint == want
          end
        when "slot_bbox"
          # `row N slot_bbox x y w h` -- where the expansion marker was
          # drawn (ADR-0023 §4, ticket #120). The companion of `marker`
          # above, and the half of the pair a golden cannot make: a pixel
          # diff can see that a chevron is present, and has no way to say
          # which rectangle belongs to it. Once an icon can be a shader
          # the rectangle is the *only* thing worth asserting, because
          # the picture is deliberately not asserted at all.
          #
          # Exact, not a containment test. The slot's edges are computed
          # from the same two floats the glyphs were drawn at, so they
          # are reproducible to the pixel, and "roughly there" would let
          # the marker drift a column at a time without ever failing.
          want_rect = parts[3..].map(&.to_i?)
          if want_rect.size != 4 || want_rect.any?(&.nil?)
            @checked += 1
            @failures << "#{path}:#{lineno}: slot_bbox wants four integers (x y w h), got #{parts[3..].join(' ').inspect}"
            next
          end
          # A row that drew no slot fails by name rather than crashing on
          # a nil: the find panel's results and a row being renamed both
          # legitimately have none, so this is a rule aimed at the wrong
          # row far more often than it is a bug in the drawing.
          unless got_rect = row.slot_bbox
            @checked += 1
            @failures << "#{path}:#{lineno}: row #{index} drew no slot (marker #{row.marker.inspect}, rendered_as #{row.rendered_as.inspect})"
            next
          end
          expected_rect = want_rect.map(&.not_nil!)
          check "row #{index} slot_bbox: expected #{expected_rect.inspect}, got #{got_rect.inspect}" do
            got_rect == expected_rect
          end
        when "rendered_as"
          # The one row field that is asserted *because* the invariants
          # above stop asserting things: `"occluded"` is what switches
          # off the ink, solid-block and selection-colour rules for a
          # row, so a scenario whose point is that a panel covers a row
          # has nothing left that fails if the covering is forgotten --
          # the rules simply go quiet. Stating it here turns "these rules
          # were skipped" into a claim that can itself be wrong, which is
          # the only way an expectation about an overlay's *reach* can
          # fail loudly (ticket #73).
          check "row #{index} rendered_as: expected #{want.inspect}, got #{row.rendered_as.inspect}" do
            row.rendered_as == want
          end
        else
          @checked += 1
          @failures << "#{path}:#{lineno}: unknown row field #{field.inspect}"
        end
      else
        @checked += 1
        @failures << "#{path}:#{lineno}: unknown rule #{parts[0].inspect}"
      end
    end
    region_counts
  end

  # The `disc_*` rules, against the Serve panel's list as drawn (plan 411,
  # D1-2). Every text is the rest of the line, exact, as `hint` is, and
  # `none` stands for nothing drawn:
  #
  #   disc_state <Looking|NoRoute|Filtered|Nothing|Listed>
  #   disc_header <status left of "Look again">
  #   disc_look_again <enabled|greyed>
  #   disc_reason <the empty box's headline>
  #   disc_detail <the explanation under it, whole>
  #   disc_looking <the first look's "N s of 3">
  #   disc_address <what the address field holds>
  #   disc_rows <count>
  #   disc_row <i> name|detail <text>
  #   disc_row <i> tags <tag,tag,...>     right to left, as drawn
  #   disc_row <i> look <plain|hover|selected|dim|pulling>
  private def disc_expectation(parts : Array(String), line : String) : Nil
    disc = @manifest.discovery
    unless disc
      check "#{parts[0]}: expected a discovery list, but none was drawn" { false }
      return
    end
    rest = line.split(' ', 2)[1]? || ""
    text = ->(v : JSON::Any?) { v.try(&.as_s?) || "none" }
    case parts[0]
    when "disc_rows"
      got = disc["rows"].as_a.size
      check "disc_rows: expected #{parts[1]}, got #{got}" { got == parts[1].to_i }
    when "disc_row"
      i = parts[1].to_i
      field = parts[2]
      want = line.split(' ', 4)[3]? || ""
      row = disc["rows"].as_a[i]?
      got = if row.nil?
              "no row #{i}"
            elsif field == "tags"
              row["tags"].as_a.map(&.as_s).join(',')
            else
              text.call(row[field]?)
            end
      check "disc_row #{i} #{field}: expected #{want.inspect}, got #{got.inspect}" { got == want }
    else
      key = parts[0].lchop("disc_")
      got = text.call(disc[key]?)
      got = "" if key == "header" && got == "none"
      check "#{parts[0]}: expected #{rest.inspect}, got #{got.inspect}" { got == rest }
    end
  end

  # The `send_*` rules, against the Serve panel's Send as drawn (plan 412
  # F3-P2). Texts are the rest of the line, exact; `none` is nothing:
  #
  #   send_title <the panel's title>
  #   send_stage <ask|related|sending>
  #   send_error <the red refusal, whole>
  #   pull_error <Pull's red line under the fields, whole>
  #   web_server <text>                  the warning at an https:// address,
  #                                      its lines that are whole in view
  #   pull_host_lines <count>            Pull's host line, as wrapped
  #   pull_host_line <i> <text>
  #   send_note <the host's answer to a send that landed, whole>
  #   send_buttons <label|label|label>   left to right; `!` greyed, `~` a label
  #   send_lines <count>                 Send's wrapped lines under the fields
  #   send_line <i> <text>
  #   send_paired <i> <name: detail>     "Admitted without a code"'s row i
  #                                      (plan 411 PAIR), as drawn
  private def send_expectation(parts : Array(String), line : String) : Nil
    send = @manifest.send
    unless send
      check "#{parts[0]}: expected the Serve panel, but none was drawn" { false }
      return
    end
    rest = line.split(' ', 2)[1]? || ""
    lines = send["lines"].as_a.map(&.as_s)
    case parts[0]
    when "send_buttons"
      got = send["buttons"].as_a.map(&.as_s).join('|')
      check "send_buttons: expected #{rest.inspect}, got #{got.inspect}" { got == rest }
    when "send_lines"
      check "send_lines: expected #{parts[1]}, got #{lines.size} (#{lines.inspect})" { lines.size == parts[1].to_i }
    when "send_line"
      want = line.split(' ', 3)[2]? || ""
      got = lines[parts[1].to_i]? || "no line #{parts[1]}"
      check "send_line #{parts[1]}: expected #{want.inspect}, got #{got.inspect}" { got == want }
    when "pull_host_lines", "pull_host_line"
      host = send["pull_host"]?.try(&.as_a.map(&.as_s)) || [] of String
      if parts[0] == "pull_host_lines"
        check "pull_host_lines: expected #{parts[1]}, got #{host.size} (#{host.inspect})" { host.size == parts[1].to_i }
      else
        want = line.split(' ', 3)[2]? || ""
        got = host[parts[1].to_i]? || "no line #{parts[1]}"
        check "pull_host_line #{parts[1]}: expected #{want.inspect}, got #{got.inspect}" { got == want }
      end
    when "send_paired"
      want = line.split(' ', 3)[2]? || ""
      paired = send["paired"]?.try(&.as_a.map(&.as_s)) || [] of String
      got = paired[parts[1].to_i]? || "no row #{parts[1]}"
      check "send_paired #{parts[1]}: expected #{want.inspect}, got #{got.inspect}" { got == want }
    else
      got = send[parts[0].lchop("send_")]?.try(&.as_s?) || "none"
      check "#{parts[0]}: expected #{rest.inspect}, got #{got.inspect}" { got == rest }
    end
  end

  # The half of the `region` directive a single line cannot state: a
  # name that emits N rectangles has N lines. **The count tracks the
  # fixture, not the code**: give a scenario another marked row, another
  # cursor or another filter group and its `.rules` needs another line --
  # this check is what says so, rather than the extra rectangle passing
  # unasserted. Checked only for names the
  # file mentions, so a scenario that says nothing about a region still
  # says nothing; a name nobody asserts is `region-drawn-check`'s
  # business, not this one's.
  private def region_counts : Nil
    @region_lines.each do |name, stated|
      emitted = @manifest.regions.count { |r| r.name == name }
      next if emitted.zero? # already failed line by line as "no such region"
      check "region #{name}: the .rules states #{stated} rectangle(s), the name emits #{emitted}" do
        stated == emitted
      end
    end
  end

  # A region recorded, then painted over by a covering panel, fails
  # unless the scenario's `.rules` says `covered_by_design <name> <panel>
  # <count>`. The recorded rectangle is all `region_count` and
  # `region-drawn-check` see, so a region hidden this way still counts as
  # drawn: Decorate's name tag went under the file browser and every rule
  # passed (plan 283 backlog, 2026-10-14).
  #
  # A covering panel is region-drawn-check rule 5's: a `panel.<name>`
  # drawn with its `panel.<name>.border` ring. It paints where its FIRST
  # ring rectangle is recorded, over the bounding box of its ring
  # rectangles (`#panel_rings`). The `panel.<name>` rectangle cannot stand
  # in for either. It is emitted with the layout regions, ahead of every
  # drawn region (`App#frame_regions`), so its place in the list says
  # nothing about when it painted. And it carries a pixel of slack outside
  # the ring that nothing paints (`App#layout_regions`), so a caret ending
  # on that row would read as covered. The panel's own `panel.<name>.*`
  # regions and the `panel` alias are its content, not something it
  # covers.
  #
  # A drawn region fails when any part of it is under the panel, and the
  # failure gives the fraction hidden: a name tag straddling the panel's
  # edge is the same bug as one under it whole. A layout region fails only
  # when it is under the panel whole, because a pane with a modal over
  # part of it is what a modal is; the manifest's `layout_regions` says
  # which leading entries those are. They include the context pane's
  # surface regions (`context.guidance`, `context.backlinks`,
  # `context.attachments`, `context.links_out`, `context.tasks`,
  # `context.reflow`, `context.todo`), which therefore fail only when
  # covered whole. No threshold on the fraction tells design from bug:
  # the context column's rules, which modals cover by design, are 5.9% to
  # 97.9% hidden across the corpus (plan 283, lane-283c, 2026-10-30).
  #
  # Blind, by construction, to a surface that covers without being a
  # covering panel (a menu, a card, the drawer), to a covering panel that
  # draws no ring, and to a layout region painted late, which always sits
  # first in the list (plan 283 backlog, lane-283b).
  #
  # A declaration states how many rectangles of the name the panel covers,
  # wholly or in part, as a `region` line does: a name can emit one
  # rectangle per row, so a second one going under the panel fails rather
  # than riding on the first.
  def coverings : Nil
    regions = @manifest.regions
    layout_count = @manifest.layout_regions
    rings = panel_rings

    if layout_count.nil? && !rings.empty?
      check "this manifest has no layout_regions, so a region partly under " \
            "#{rings.keys.join(", ")} cannot be told from a pane box; record it again" do
        false
      end
    end

    covered = {} of {String, String} => Array({Array(Int32), Float64})
    rings.each do |panel, (first_ring, paint)|
      has_panel_region = regions.any? { |r| r.name == panel }
      check "#{panel}.border is drawn with no #{panel} region, so nothing can be " \
            "judged as under it" do
        has_panel_region
      end
      next unless has_panel_region
      px, py, pw, ph = paint
      regions[0...first_ring].each_with_index do |r, i|
        next if r.name == "panel" || r.name == panel || r.name.starts_with?("#{panel}.")
        ax, ay, aw, ah = r.bbox
        next if aw <= 0 || ah <= 0
        over_w = Math.min(ax + aw, px + pw) - Math.max(ax, px)
        over_h = Math.min(ay + ah, py + ph) - Math.max(ay, py)
        next if over_w <= 0 || over_h <= 0
        hidden = (over_w * over_h) / (aw * ah).to_f
        next if hidden < 1.0 && (layout_count.nil? || i < layout_count)
        (covered[{r.name, panel}] ||= [] of {Array(Int32), Float64}) << {r.bbox, hidden}
      end
    end

    covered.each do |(name, panel), hits|
      next if @covered_by_design.any? { |(n, p, _, _)| n == name && p == panel }
      at = hits.map { |(bbox, _)| bbox.to_s }.join(", ")
      paint_box = rings[panel][1]
      how = if hits.all? { |(_, share)| share >= 1.0 }
              "lies entirely inside it at #{paint_box}, so the panel is drawn over it"
            else
              shares = hits.map { |(_, share)| "#{(share * 100).round(1)}%" }.join(", ")
              "lies partly inside it at #{paint_box} (#{shares} hidden), so the panel " \
              "is drawn over that part"
            end
      check "region #{name} at #{at} is recorded before #{panel} paints and #{how}; if " \
            "that is the design, say `covered_by_design #{name} #{panel} #{hits.size}` " \
            "in the .rules" do
        false
      end
    end

    @covered_by_design.each do |(name, panel, stated, where)|
      found = (covered[{name, panel}]? || [] of {Array(Int32), Float64}).map(&.[0])
      check "#{where}: covered_by_design #{name} #{panel} #{stated}, but this frame draws " \
            "#{found.size} #{name} rectangle(s) under that panel" \
            "#{found.empty? ? "" : " (#{found.join(", ")})"}" do
        found.size == stated
      end
    end
  end

  # Each covering panel's first ring rectangle's index in the regions
  # list, and the bounding box of all its ring rectangles, which is the
  # area the panel paints.
  private def panel_rings : Hash(String, {Int32, Array(Int32)})
    out = {} of String => {Int32, Array(Int32)}
    @manifest.regions.each_with_index do |r, i|
      m = r.name.match(/\A(panel\.[^.]+)\.border\z/)
      next unless m
      rx, ry, rw, rh = r.bbox
      if seen = out[m[1]]?
        sx, sy, sw, sh = seen[1]
        left, top = Math.min(sx, rx), Math.min(sy, ry)
        right, bottom = Math.max(sx + sw, rx + rw), Math.max(sy + sh, ry + rh)
        out[m[1]] = {seen[0], [left, top, right - left, bottom - top]}
      else
        out[m[1]] = {i, [rx, ry, rw, rh]}
      end
    end
    out
  end
end

manifest_path = ARGV[0]?
frame_path = ARGV[1]?
expect_path = ARGV[2]?

unless manifest_path && frame_path
  STDERR.puts "usage: render-rules <manifest.json> <frame.ppm> [expectations.rules]"
  exit 2
end

manifest = Manifest.new(manifest_path)
frame = Frame.load_ppm(frame_path)
rules = Rules.new(manifest, frame)

rules.invariants
rules.expectations(expect_path) if expect_path && File.exists?(expect_path)
rules.coverings

if rules.failures.empty?
  puts "    #{rules.checked} rule(s) passed"
  exit 0
end

rules.failures.each { |f| puts "    RULE FAIL: #{f}" }
puts "    #{rules.failures.size} of #{rules.checked} rule(s) failed"
exit 1
