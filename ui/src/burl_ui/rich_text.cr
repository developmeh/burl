require "json"
require "burl-backend/burl/rich_spans"

module Burl
  module UI
    # burl's own minimal rich-text model: bold/italic/colour runs held
    # *beside* a note's plain-text body rather than as markers inside it.
    #
    # **This is not RTF.** `.rtf` the file format is explicitly out of
    # scope; this is a handful of character offsets serialised as JSON
    # into `notes.rich_spans` (see backend/db/schema.sql).
    #
    # ## Why the spans live outside `body`
    #
    # `body` stays exactly what it was — the plain text — which is what
    # keeps `notes_fts` (an external-content FTS5 index over `title` and
    # `body`) indexing words rather than markup, and keeps any plain-text
    # export path working with the formatting silently dropped instead of
    # leaking `\b{...}` noise into it. Losing formatting on export is an
    # accepted v1 gap. The cost of the choice is this file: offsets into a
    # buffer the user is actively editing have to be re-mapped after every
    # edit, which is what `#shift` is.
    #
    # ## Raylib-free on purpose
    #
    # Same constraint `markdown.cr` next door and `Todotxt` (its own
    # zero-dependency shard since #280) hold to: nothing in here has
    # heard of a font, a colour *type*, or a pixel, so
    # `ui/spec/rich_text_spec.cr` runs under a bare `crystal spec` with no
    # GPU and no display. A colour is three bytes, and it is
    # `app_draw.cr`'s job to turn that into a `Raylib::Color`. The
    # position-shifting algorithm is the whole risk in this feature, and
    # keeping it here is what makes it testable exhaustively rather than
    # by screenshot.
    module RichText
      # One styled run over `[from, to)` — a **half-open** character range
      # into the note body's plain text, counted in characters (not bytes),
      # the same unit `RaylibWidgets::TextEditor` counts columns in.
      #
      # Half-open, and not `start`/`end`, for two separate reasons. Half-open
      # so an empty run is exactly `from == to` and adjacent runs share one
      # number instead of disagreeing by one. `from`/`to` rather than the
      # `start`/`end` pair this would read most naturally as because `end`
      # is a Crystal keyword and cannot be a method name — the same
      # `EditSpan#from`/`#to` naming `TextEditor` already uses for the same
      # reason.
      #
      # `colour` is `nil` for "whatever the renderer's default body colour
      # is", not black: a note should follow the theme unless it was
      # explicitly given a colour.
      # What a colour argument to `.apply` can say, which is one thing
      # more than a colour (#101).
      #
      # `nil` already means "leave this attribute alone" -- every B and
      # every I press passes `color: nil` and must not disturb a colour
      # -- so there was no value that meant *remove* one. A user who
      # reddened a word could not un-redden it; the only escape was
      # another colour, and there is no black swatch.
      #
      # The argument therefore has three meanings, and this type is how
      # it says so: absent, a colour, or `Clear`. #101 lists that third
      # meaning as the cost of keeping one entry point. It is the point:
      # the domain has exactly three, and the alternatives -- a second
      # `clear_color : Bool` that can contradict the colour beside it, or
      # a separate `#clear` verb that drifts the first time somebody
      # clears bold and sets italic in one gesture -- both make an
      # illegal state representable in order to keep the signature short.
      enum ColorOp
        # **Not a colour and not "no colour yet"**: a caller that does not
        # want to touch the colour passes `nil`, the way it always did.
        # This value is a request to remove whatever colour is there.
        Clear
      end

      # The colour argument's full type. Named because it appears in
      # `.apply` and in everything that forwards to it, and a widened
      # union spelled out at each is a union somebody narrows by accident.
      alias ColorArg = Tuple(UInt8, UInt8, UInt8) | ColorOp | Nil

      # The one span kind burl understands beyond styling (#91).
      #
      # A string rather than an enum, because it is matched against data
      # this parser is required to survive not understanding: an enum
      # would have to decide what an unrecognised value means, and the
      # answer piece 1 established is "carry it and say nothing".
      IMAGE_KIND = "image"

      # The character an image span anchors on (#91).
      #
      # U+FFFC OBJECT REPLACEMENT CHARACTER, ruled by Paul: *"an object
      # with properties so I can't really type it"*. Un-typability is
      # the property being bought, and it is bought against a specific
      # failure -- a marker a person can retype invites them to after an
      # accidental delete, and retyping produces no image, because
      # nothing parses the body for image syntax and #91's founding
      # principle is that richtext has none. A legible marker would have
      # looked authoritative and been a shadow.
      #
      # It is one character because `#normalize` rejects an empty span,
      # and it is in `Fonts::CODEPOINTS` because an unbaked codepoint
      # draws as `?`. DejaVuSans covers it (`fff9-fffd`, measured).
      #
      # **The path lives in the span and the body carries only the
      # anchor** -- the same decision seen from two sides. Nobody can
      # forge an image by typing, and the source is a property that a
      # future gesture can repoint without touching a character.
      IMAGE_ANCHOR = '\uFFFC'

      record Span,
        from : Int32,
        to : Int32,
        bold : Bool = false,
        italic : Bool = false,
        color : Tuple(UInt8, UInt8, UInt8)? = nil do
        include JSON::Serializable

        # **Keys this parser does not understand are kept, not dropped**
        # (#91).
        #
        # `JSON::Serializable` ignores an unrecognised key silently, so a
        # column carrying `{"from":6,"to":11,"kind":"image","src":"cat.png"}`
        # parsed to a `Span` with no styling on it -- and `#plain?` below
        # then called it worthless and `#normalize` dropped it. The column
        # parses CLEANLY, which is exactly why it took the destructive
        # branch of `RichText.write_back`: preservation there is gated on
        # `unreadable`, and an unknown key does not make a column
        # unreadable.
        #
        # Measured before this line was written, on a stored column
        # carrying one bold span and one image span, one character typed:
        #
        #     RichText.read     unreadable? false   spans 1
        #     write_back        [{"from":1,"to":6,"bold":true,"italic":false}]
        #     RichSpans.remap   [{"from":1,"to":6,...},{"from":7,"to":12,"kind":"image",...}]
        #
        # `backend/`'s remap had it right all along -- it moved the
        # unknown span's offsets from 6,11 to 7,12 -- so the offsets were
        # never the problem. **This mixin generalises the OTHER half**:
        # `serialize(spans)` is the branch that handles a styling edit,
        # and it can now carry data it does not understand while doing it.
        include JSON::Serializable::Unmapped

        def empty? : Bool
          to <= from
        end

        # Whether two runs carry the same styling (so a normalise pass may
        # fuse them). Deliberately not `==`, which also compares offsets.
        #
        # `json_unmapped` counts (#91). Two runs that differ only in a key
        # this parser cannot read are not the same run, and fusing them
        # would merge one span's unknown payload into its neighbour's
        # extent -- silently, since neither side can be inspected here.
        def same_style?(other : Span) : Bool
          bold == other.bold && italic == other.italic && color == other.color &&
            json_unmapped == other.json_unmapped
        end

        # True when this run carries no styling at all — the result of
        # applying a style and then applying its opposite, and not worth
        # storing or drawing.
        #
        # **An unknown key makes a run worth keeping** (#91). Without
        # that clause a span whose only content is unrecognised is
        # indistinguishable from one whose styling was just removed, and
        # `#normalize` drops both.
        def plain? : Bool
          !bold && !italic && color.nil? && json_unmapped.empty?
        end

        # A placed object, not styling: a run with a `kind` (an image, #91).
        # Two of them side by side are two objects, so `#normalize` never
        # fuses two such runs, even when every key matches -- two adjacent
        # copies of one picture are two pictures (plan 279 slice 2).
        def placed? : Bool
          json_unmapped.has_key?("kind")
        end

        # This run at new offsets, carrying everything about it --
        # including the keys this parser cannot read.
        #
        # Every reconstruction in this file goes through here or
        # `#restyled`, because there are nine of them and a `Span.new`
        # written by hand silently drops `json_unmapped`. That is the
        # defect this ticket is fixing, so reintroducing it one line at a
        # time is the obvious way to fail.
        #
        # **Not `.tap`**, and this is measured rather than feared: `Span`
        # is a struct, `Object#tap` yields a COPY and returns the
        # original, so `Span.new(...).tap { |s| s.json_unmapped = ... }`
        # compiles, reads naturally, and produces an empty
        # `json_unmapped`. Measured side by side, same source span, one
        # carrying `{"kind":"image"}`:
        #
        #     via tap:   {}
        #     via local: {"kind" => JSON::Any("image")}
        #
        # A local is what makes the assignment stick.
        def at(new_from : Int32, new_to : Int32) : Span
          moved = Span.new(new_from, new_to, bold, italic, color)
          moved.json_unmapped = json_unmapped
          moved
        end

        # This run at new offsets with new styling, carrying the same
        # unreadable payload. `#apply`'s overlap case: the person changed
        # the bold on a run that may also be an image anchor.
        def restyled(new_from : Int32, new_to : Int32,
                     new_bold : Bool, new_italic : Bool,
                     new_color : Tuple(UInt8, UInt8, UInt8)?) : Span
          moved = Span.new(new_from, new_to, new_bold, new_italic, new_color)
          moved.json_unmapped = json_unmapped
          moved
        end

        # The image this span anchors, or nil for every other span
        # (#91).
        #
        # **Read out of `json_unmapped`, not declared as a field**, and
        # that is the whole design. A `kind : String?` field would make
        # burl's own parser the definition of what a span may be -- and a
        # span of some future kind would stop being unreadable data that
        # travels and start being a field with an unexpected value. The
        # forward-compatibility piece 1 bought is spent the moment the
        # known kinds are privileged in the type.
        #
        # So `image` is a *view* over data the parser still does not
        # understand. burl reads the one kind it knows and carries every
        # other kind untouched, by the same mechanism, with no branch
        # between them.
        #
        # **Styling on an image anchor is allowed and is inert**, and
        # that is a fact about the code rather than a rule being made.
        # `.apply` carries the payload across a restyle, so bolding a
        # run that contains an anchor keeps the image -- and the anchor
        # character is not drawn, the image is drawn in its place, so
        # bold on a glyph nobody paints has no visible effect. No guard
        # forbids it: a branch refusing a legal state would need its own
        # no-standing case and would be silent on every frame in the
        # corpus.
        #
        # **Handed forward to the layout piece:** a MEASUREMENT path may
        # still consult that character's face -- width, wrap, hit test --
        # even though its glyph is never painted. That is #95/#96's third
        # consequence in a new place, where richtext measured every row
        # on the regular atlas and was exact until it was not.
        def image_src : String?
          return nil unless json_unmapped["kind"]?.try(&.as_s?) == IMAGE_KIND
          json_unmapped["src"]?.try(&.as_s?)
        end

        def image? : Bool
          !image_src.nil?
        end
      end

      # What `.parse` learned on the way to its answer (#545).
      #
      # `unreadable` is the distinction the flush needs and `.parse`
      # alone cannot express: **"this column parsed to no spans" and
      # "this column could not be parsed" are the same empty array.**
      # Writing the first back is correct; writing the second back
      # destroys every span in the note, because `Array(Span).from_json`
      # is all-or-nothing and one bad element discards the rest.
      record Reading, spans : Array(Span), unreadable : Bool do
        def readable? : Bool
          !unreadable
        end
      end

      # Parses `notes.rich_spans` **and says whether it could**.
      #
      # Tolerant by design, and that has not changed: this column is
      # stored data, a note whose spans are corrupt should render as
      # unstyled text rather than take the app down mid-frame, and
      # `rich_text_spec.cr` pins that `.parse` does not raise because it
      # runs inside draw. What changed is that the caller can now tell
      # the two empties apart.
      def self.read(json : String) : Reading
        return Reading.new([] of Span, false) if json.blank?
        spans = Array(Span).from_json(json)
        unless spans.all? { |s| Burl::RichSpans::OFFSETS.includes?(s.from) && Burl::RichSpans::OFFSETS.includes?(s.to) } # rule:offsets
          return Reading.new([] of Span, true)
        end
        Reading.new(normalize(spans), false)
      rescue JSON::Error
        # `JSON::Error` covers both halves: `JSON::ParseException` for
        # text that is not JSON at all, and `JSON::SerializableError` for
        # JSON of the wrong shape -- a span missing the required `from`
        # or `to`, which have no defaults, or with a number there that 32
        # bits do not hold.
        Reading.new([] of Span, true)
      end

      # Parses `notes.rich_spans` for drawing. Never raises, and cannot
      # distinguish an empty column from an unreadable one -- callers
      # that write the result back must use `.read` instead, or they will
      # persist the emptying (#545).
      def self.parse(json : String) : Array(Span)
        read(json).spans
      end

      # What the flush writes into `notes.rich_spans` (#545).
      #
      # **A named decision rather than a branch inside `#flush_body!`,
      # for two reasons.** `App` is in no spec binary's require graph, so
      # logic left inline there cannot be asserted at all -- and the
      # thing being decided here is exactly the thing that was wrong: a
      # `rescue` that happened to return an empty array was doing the
      # deciding, and nobody had written down that it was a decision.
      #
      # Readable column: this buffer's spans, as before.
      #
      # Unreadable column: **the stored bytes, remapped** --
      # never this buffer's parse, which is empty precisely because the
      # column could not be read. `Burl::RichSpans.remap` works
      # element-wise, so elements carrying `from`/`to` are shifted
      # against the edit while anything it cannot read passes through
      # byte for byte.
      #
      # Not "leave it untouched", which was the first ruling and was
      # wrong: unreadability is a property of `Array(Span).from_json`
      # being all-or-nothing, not of the data, so the common case is good
      # elements with one bad one among them. Unshifted, those good
      # offsets go stale on the first edit and the first repair paints
      # bold over the wrong characters -- the corruption deferred rather
      # than avoided.
      def self.write_back(stored : String?, unreadable : Bool,
                          spans : Array(Span), before : String,
                          after : String) : String?
        return serialize(spans) unless unreadable
        Burl::RichSpans.remap(stored, before, after)
      end

      # An image anchored at the character at `at` (#91).
      #
      # **One character wide, and that is forced rather than chosen.**
      # `#normalize` opens with `spans.reject(&.empty?)`, and `#empty?`
      # is `to <= from` -- so a zero-width span is discarded by the first
      # pass that touches it. An image therefore cannot be an insertion
      # point between two characters; it has to OCCUPY one. That
      # constraint comes out of code that shipped long before this
      # ticket, and it is the reason #91 asks for "an anchor character in
      # the body" rather than an anchor position.
      #
      # **Which character that is, this method does not decide.** It
      # says the character at `at` is an image; what that character is in
      # the body text -- an existing one, or a sentinel burl inserts --
      # is the anchor model, and the anchor model is open (#523).
      def self.image(at : Int32, src : String) : Span
        span = Span.new(at, at + 1)
        span.json_unmapped = {
          "kind" => JSON::Any.new(IMAGE_KIND),
          "src"  => JSON::Any.new(src),
        }
        span
      end

      def self.serialize(spans : Array(Span)) : String
        normalize(spans).to_json
      end

      # Re-maps every span after an edit that replaced `removed_len`
      # characters at `edit_start` with `inserted_len` new ones.
      #
      # This is the load-bearing function of the whole feature.
      # `TextEditor` knows nothing about spans — it edits a plain buffer —
      # so `App` calls this after every edit to keep its span list in step
      # with the text, exactly the way `EditController`/`TreeView` keep
      # derived state in step with the notes table elsewhere here.
      #
      # ## The rules, and why these ones
      #
      # Every endpoint is mapped independently, and both mappings fall out
      # of one three-way comparison against the replaced region
      # `[edit_start, edit_end)`:
      #
      #   from:  before the region  -> unchanged
      #          at/after its end   -> slid by `inserted_len - removed_len`
      #          inside it          -> collapses to just past the insertion
      #   to:    at/before the start-> unchanged
      #          at/after its end   -> slid by the same delta
      #          inside it          -> collapses back to the edit point
      #
      # A run whose two endpoints meet (or cross) is dropped: a delete that
      # subsumed it left nothing to style.
      #
      # **The boundary rule for a pure insert is the one real judgement
      # call**, and it is *exclusive at both edges*: text typed exactly at
      # a bold run's start, or exactly at its end, is **not** bold. Only
      # text typed strictly inside it joins it. That is what every
      # mainstream editor does — you can always type your way out of a
      # formatted run by walking to its edge — and the alternative
      # (inclusive at the end) makes bold formatting impossible to escape
      # by typing, which is a far more annoying bug than the reverse. It
      # falls out of the table above for free: with `removed_len == 0` the
      # region is empty, so `from >= edit_end` catches an insert *at* the
      # run's start (sliding the whole run forward), and `to <= edit_start`
      # catches one *at* its end (leaving it alone).
      def self.shift(spans : Array(Span), edit_start : Int32,
                     removed_len : Int32, inserted_len : Int32) : Array(Span)
        return spans if removed_len.zero? && inserted_len.zero?
        edit_end = edit_start + removed_len
        delta = inserted_len - removed_len
        result = [] of Span
        spans.each do |s|
          from = if s.from < edit_start
                   s.from
                 elsif s.from >= edit_end
                   slid(s.from, delta)
                 else
                   edit_start + inserted_len
                 end
          to = if s.to <= edit_start
                 s.to
               elsif s.to >= edit_end
                 slid(s.to, delta)
               else
                 edit_start
               end
          result << s.at(from, to) if to > from
        end
        result
      end

      # `offset` moved by `delta`, and no further than the last offset a
      # span can name.
      private def self.slid(offset : Int32, delta : Int32) : Int32
        (offset.to_i64 + delta).clamp(Burl::RichSpans::OFFSETS).to_i
      end

      # The **display projection** of `spans` for a body that is drawn
      # with `cuts` taken out of it — ticket #62.
      #
      # `cuts` are `{at, size}` in ascending, non-overlapping *body*
      # character offsets: the `::<32 hex>` halves of the bound links on
      # the line (`BodyDisplay.runs`, lifted to whole-body offsets). The
      # result is the same styling counted in the columns of the text
      # that is actually on screen.
      #
      # ## Why this is `#shift` and not new arithmetic
      #
      # Hiding a run *is* a deletion, and `#shift` already answers "where
      # did every endpoint go after `removed_len` characters left at
      # `edit_start`" — with `inserted_len` zero it is exactly this
      # question. Every case that looks like it needs special handling
      # falls out of the table `#shift` documents, and falls out
      # identically for the real edit and for this pretend one:
      #
      #   - a bold run covering a whole `[[Text::id]]` keeps its start
      #     and slides its end back, so it covers `[[Text]]`;
      #   - a run that *ends* inside the id collapses that end to the
      #     cut, so it styles the visible half and stops;
      #   - a run that *starts* inside it collapses its start likewise;
      #   - a run wholly inside the id is dropped, which is right — it
      #     styles nothing that is drawn.
      #
      # Descending order is the whole subtlety: every cut is stated in
      # the *original* body's coordinates, and applying the earliest
      # first would invalidate the offsets of all the rest. Working
      # backwards leaves every not-yet-applied cut's offset untouched.
      #
      # **Nothing here mutates `spans`.** `#shift` builds a fresh array
      # of fresh (immutable) `Span` records, and this returns whichever
      # array the last fold produced. The caller's list — which is
      # `App#rich_spans`, the offsets that get serialised back into
      # `notes.rich_spans` — is the input and stays the input. A display
      # projection that wrote itself back would be a note whose stored
      # formatting drifts 34 columns left every time it is drawn.
      def self.hide(spans : Array(Span), cuts : Array({Int32, Int32})) : Array(Span)
        return spans if spans.empty? || cuts.empty?
        # Not `out`: that is a Crystal keyword (the `out` parameter of a
        # C binding), and passing a local of that name as an argument is
        # a parse error rather than a name clash -- `body_display.cr`
        # gets away with the same name only because it never passes it.
        mapped = spans
        cuts.reverse_each { |(at, size)| mapped = shift(mapped, at, size, 0) }
        mapped
      end

      # The `(edit_start, removed_len, inserted_len)` triple describing the
      # change from `before` to `after`, derived by trimming the common
      # prefix and the common suffix.
      #
      # `TextEditor` does not hand its caller an edit descriptor — its
      # `EditSpan` is private and exists only for its own multi-cursor
      # bookkeeping — so this compares the buffer before and after instead.
      # That is exact for the lengths (`removed`/`inserted` are computed
      # from the real sizes, so no offset can ever drift) and exact for the
      # region whenever an edit touched one contiguous place, which is
      # every single-cursor edit.
      #
      # **Multi-cursor is deliberately coarse**: two carets typing at once
      # change two disjoint places, and prefix/suffix trimming reports the
      # one region spanning both. Spans caught between the two carets are
      # then treated as sitting inside a replaced region and dropped. That
      # loses formatting rather than corrupting offsets — the text either
      # side still maps exactly — and multi-cursor editing of a *richtext*
      # note is the rarest corner this feature has. Recorded as a known v1
      # gap rather than papered over.
      #
      # `Burl::RichSpans.diff` is a second copy, left as one because rich text
      # is to be dropped.
      def self.diff(before : String, after : String) : {Int32, Int32, Int32}
        return {0, 0, 0} if before == after
        # Character-wise, not byte-wise: span offsets are character
        # offsets, and a multi-byte edit would otherwise report a start
        # that lands mid-codepoint.
        old_chars = before.chars
        new_chars = after.chars
        prefix = 0
        limit = {old_chars.size, new_chars.size}.min
        while prefix < limit && old_chars[prefix] == new_chars[prefix]
          prefix += 1
        end
        # Bounded by what the prefix already claimed, so a shared
        # character is never counted into both ends -- "a" -> "aa" would
        # otherwise report a prefix of 1 *and* a suffix of 1 over a
        # one-character string and produce a negative removed length.
        suffix = 0
        while suffix < limit - prefix &&
              old_chars[old_chars.size - 1 - suffix] == new_chars[new_chars.size - 1 - suffix]
          suffix += 1
        end
        {prefix, old_chars.size - prefix - suffix, new_chars.size - prefix - suffix}
      end

      # Folds a style over `[from, to)`, merging with whatever is already
      # there rather than replacing it: a `nil` argument means "leave this
      # attribute alone", so bolding an already-italic run gives a
      # bold-italic run and not a bold one.
      #
      # This is what a toolbar button calls, and it lives here — not in
      # `app_draw.cr` — precisely because "split the runs the selection
      # cuts through, restyle the overlap, fill the gaps, fuse what now
      # matches" is the fiddly part, and the fiddly part is the part that
      # should be specced without a window open.
      #
      # **Clearing works, and this comment used to say it did not** (#101).
      # What stood here was:
      #
      #   > v1 gap: attributes can be *set* but not cleared, because
      #   > `nil` already means "don't touch". Un-bolding needs a second
      #   > verb (a `clear` taking explicit falses) and no toolbar button
      #   > asks for it yet.
      #
      # Wrong about two of the three. `bold` and `italic` are `Bool?` and
      # the merge below is `bold.nil? ? s.bold : bold`, so an explicit
      # `false` has always passed straight through -- and `#normalize`
      # then drops the run entirely, because a span with nothing on it is
      # `plain?`. Clearing bold and italic round-trips and always did.
      # Nothing called it: `bold: false` appeared nowhere in `ui/src` and
      # nowhere in `ui/spec`, so the behaviour was not merely unwired, it
      # was unasserted, which is why a false comment could sit on top of
      # it. ADR-0020's Context had already recorded the correction; the
      # comment was never updated to match, and `app_rich_text.cr` copied
      # it onward **citing this file for authority**.
      #
      # It was right about colour, and that is now fixed rather than
      # documented: `color` takes `ColorArg`, so `ColorOp::Clear` removes
      # one while `nil` still means "leave it alone". See that type.
      def self.apply(spans : Array(Span), from : Int32, to : Int32,
                     bold : Bool? = nil, italic : Bool? = nil,
                     color : ColorArg = nil) : Array(Span)
        base = normalize(spans)
        return base if to <= from

        # The colour argument's three meanings, resolved in one place
        # (#101). `nil` keeps whatever the run already had, `Clear`
        # removes it, a tuple sets it -- and text the selection covers
        # that had no run at all has nothing to keep, so both `nil` and
        # `Clear` leave it uncoloured there. Written as one method rather
        # than inline at the three merge sites below, because those sites
        # disagree about `nil` and agree about `Clear`, which is exactly
        # the shape somebody copies wrong.
        fresh = color.is_a?(Tuple) ? color : nil

        pieces = [] of Span
        cursor = from
        base.each do |s|
          # The part of `s` left of the selection keeps its own styling.
          pieces << s.at(s.from, {s.to, from}.min) if s.from < from
          lo = {s.from, from}.max
          hi = {s.to, to}.min
          if lo < hi
            # Unstyled text between the previous run and this one still
            # has to receive the new style, or bolding a selection that
            # straddles a plain gap would come out striped.
            pieces << Span.new(cursor, lo, bold || false, italic || false, fresh) if cursor < lo
            # `#restyled`, not `Span.new`: this is the run the selection
            # OVERLAPS, so it keeps whatever this parser could not read
            # about it while taking the styling the person just asked for
            # (#91). Bolding a word must not delete an image anchored in
            # it.
            pieces << s.restyled(lo, hi,
              bold.nil? ? s.bold : bold,
              italic.nil? ? s.italic : italic,
              merge_color(color, s.color))
            cursor = hi
          end
          pieces << s.at({s.from, to}.max, s.to) if s.to > to
        end
        pieces << Span.new(cursor, to, bold || false, italic || false, fresh) if cursor < to
        normalize(pieces)
      end

      # The colour a run ends up with, given what the caller asked for and
      # what the run already carried. Exhaustive over `ColorArg` on
      # purpose: adding a fourth meaning to that type should stop the
      # compiler here rather than fall through to "leave it alone".
      private def self.merge_color(asked : ColorArg,
                                   existing : Tuple(UInt8, UInt8, UInt8)?) : Tuple(UInt8, UInt8, UInt8)?
        case asked
        in Nil                        then existing
        in ColorOp                    then nil
        in Tuple(UInt8, UInt8, UInt8) then asked
        end
      end

      # Sorted, non-overlapping, gap-preserving, no empties, adjacent runs
      # with identical styling fused, and fully-plain runs dropped (they
      # are indistinguishable from the absence of a run and only cost
      # storage).
      #
      # Overlaps are resolved **last one wins**, which is what makes this
      # safe to run over hand-edited or otherwise untrusted JSON straight
      # out of the database: whatever the input looks like, everything
      # downstream — `#shift`, `#apply`, and the renderer — gets to assume
      # a tidy sorted list and needs no defensive cases of its own.
      def self.normalize(spans : Array(Span)) : Array(Span)
        live = spans.reject(&.empty?)
        return [] of Span if live.empty?

        # Every offset any run starts or stops at, so the elementary
        # intervals between consecutive cuts are each covered by a fixed
        # set of runs — no interval can be half-inside one.
        cuts = Set(Int32).new
        live.each { |s| cuts << s.from; cuts << s.to }
        sorted = cuts.to_a.sort!

        out = [] of Span
        # Which run in `live` the last piece came from: pieces of one run
        # always rejoin, and pieces of two runs rejoin only when neither is
        # a placed object (`Span#placed?`).
        last_from = -1
        sorted.each_cons(2) do |(lo, hi)|
          # Last writer wins, hence `reverse_each ... break`.
          winner = nil
          index = -1
          (live.size - 1).downto(0) do |i|
            s = live[i]
            if s.from <= lo && s.to >= hi
              winner = s
              index = i
              break
            end
          end
          next unless winner
          next if winner.plain?
          piece = winner.at(lo, hi)
          last = out.last?
          joins = last && last.to == lo &&
                  (index == last_from || (!winner.placed? && !last.placed? && last.same_style?(piece))) # rule:placednofuse
          if last && joins
            out[-1] = last.at(last.from, hi)
          else
            out << piece
          end
          last_from = index
        end
        out
      end

      # The styling over `[from, to)`, re-based so that `from` becomes 0.
      #
      # Spans are offsets into the whole body, but both things that draw
      # them work on one piece of it at a time: a logical line (the
      # read-only structural view), or one soft-wrapped segment of one
      # (the editing view). Each needs "the styling of *this* piece, in
      # this piece's own columns", and re-deriving that at both call
      # sites is two chances to get the clipping off by one.
      #
      # Clips rather than drops at the edges, so a run straddling a
      # newline or a wrap boundary styles its share of both pieces
      # instead of vanishing from whichever one doesn't contain it whole.
      def self.slice(spans : Array(Span), from : Int32, to : Int32) : Array(Span)
        result = [] of Span
        return result if to <= from
        normalize(spans).each do |s|
          lo = {s.from, from}.max
          hi = {s.to, to}.min
          next if hi <= lo
          result << s.at(lo - from, hi - from)
        end
        result
      end

      # The styling in force at each character of `[0, length)`, as
      # `{from, to, span?}` runs that tile the range exactly with no gaps —
      # what a renderer walks. `nil` in the third slot is unstyled text.
      #
      # Tiling exactly (rather than handing back only the styled parts) is
      # the same contract `app_draw.cr`'s `token_runs` already keeps for
      # syntax highlighting, and for the same reason: the draw loop walks
      # the runs instead of the string, so a gap would be text that
      # silently never got drawn.
      def self.runs(spans : Array(Span), length : Int32) : Array({Int32, Int32, Span?})
        result = [] of {Int32, Int32, Span?}
        return result if length <= 0
        at = 0
        normalize(spans).each do |s|
          from = s.from.clamp(0, length)
          to = s.to.clamp(0, length)
          next if to <= from || to <= at
          from = {from, at}.max
          result << {at, from, nil} if from > at
          result << {from, to, s}
          at = to
        end
        result << {at, length, nil} if at < length
        result
      end
    end
  end
end
