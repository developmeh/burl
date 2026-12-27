module BurlMd
  # `[[Target]]` extraction: the pure half of D7 (ticket #1).
  #
  # Deliberately a module of plain functions over a `String`, knowing
  # nothing about SQLite, note ids or resolution. `Notes#sync_links!`
  # turns what this finds into `links` rows; the UI uses the *same*
  # results to colour the source it is drawing and to work out which
  # link the caret is inside. One scanner, three consumers -- because a
  # highlighter that disagreed with the extractor about where a link
  # ends would draw a link over text that never became one.
  #
  # ## What counts as a link
  #
  #     [[Storage engine]]           -> target "Storage engine"
  #     [[Storage engine|the notes]] -> target "Storage engine", label "the notes"
  #
  # Whitespace around either part is trimmed, so `[[ Storage engine ]]`
  # and `[[Storage engine]]` are the same link. An empty target
  # (`[[]]`, `[[|label]]`, `[[   ]]`) is not a link at all.
  #
  # ## The bound form: `[[Text::id]]` (ticket #43, ADR-0016 part 2)
  #
  #     [[Storage engine::0191f3...]]        -> target "Storage engine", id "0191f3..."
  #     [[Storage engine::0191f3...|notes]]  -> ... and label "notes"
  #
  # The id half is a `notes.stable_id`: exactly 32 lowercase hex
  # characters, the one rendering ADR-0016 part 1 allows anywhere. The
  # **id is authoritative and the text is presentation** -- a bound link
  # keeps pointing at the same note after a rename, and the text half is
  # what keeps the raw file readable with stock `sqlite3` and in every
  # text export (ADR-0011's recovery ladder, which a bare `[[::id]]`
  # would gut).
  #
  # **Parsed from the right**, and that is the whole reason a title
  # containing `::` is safe -- which is the question ADR-0016 left open.
  # The label comes off first at the *first* `|` (the split this parser
  # has always used, kept rather than re-decided), then the id comes off
  # the *tail* of what is left. `[[C++::the basics]]` has a tail that is
  # not 32 hex characters, so the whole thing is text and the link is
  # unbound; only a suffix that is exactly `::` plus 32 lowercase hex is
  # ever read as an id. A title that genuinely ends that way is
  # ambiguous by construction and resolves as bound -- an accepted
  # collision, not an oversight, and the only one this grammar has.
  #
  # `[[::0191f3...]]` -- an id with no text at all -- is deliberately
  # *not* a link, for the same reason `[[]]` is not: the text half is
  # required, and degrading to literal prose is better than a link
  # nothing but burl can read.
  #
  # ## Two openers on one line: the last one wins
  #
  #     [[a [[b]]   -> one link to *b*, with `[[a ` left as prose
  #
  # A `]]` pairs with the **last** unclosed `[[` before it (ticket #61),
  # and everything before that opener stays ordinary text. It read the
  # other way round until #61: the *first* opener paired with the
  # eventual `]]`, so the link's text half was every character from that
  # first `[[` onwards.
  #
  # Nobody types `[[a [[b]]` on purpose, which is how the old reading
  # lasted; #41's picker made it easy to produce by accident. Type
  # `[[no and [[Sec`, accept a candidate, and the line becomes
  # `[[no and [[Second root note::<id>]]` -- bound to exactly the right
  # note and reading as garbage. That is the worse half to get wrong:
  # the id is machinery nothing displays, while the text is what stock
  # `sqlite3` and every text export show (ADR-0011's recovery ladder).
  #
  # The last opener is what the picker itself chose
  # (`LinkPicker.opening` completes the innermost unclosed `[[`, the one
  # the caret is in) and what a person reading the line sees, so this
  # makes three readings agree that used to be two against one. The
  # alternatives both lose. Refusing to complete while an earlier opener
  # is on the line blocks a reasonable action, and leaves the identical
  # text parsing wrong when it is typed by hand rather than completed.
  # Closing the earlier opener rewrites characters the person can see
  # and did not ask to change, which is the line `Notes#rename` and
  # `.bind` are both built not to cross.
  #
  # Text after the `]]` is scanned as usual, so `[[a [[b]] c]]` is one
  # link to *b* between two runs of prose.
  #
  # A link never spans a newline. That is a real decision, not an
  # oversight: an unclosed `[[` is a normal thing to have in a document
  # being typed, and a scanner that let it run to the next `]]` anywhere
  # below would swallow paragraphs of prose into one enormous "target"
  # and light them up as a link while the user was still typing the
  # opening brackets.
  #
  # There is no escape syntax and no code-fence awareness in v1: a
  # `[[like this]]` inside a fenced code block *is* extracted. Both are
  # deliberate omissions rather than forgotten ones -- an escape only
  # matters once someone wants literal `[[` in prose, and skipping code
  # fences means this module would have to know a note's `format` and
  # parse it, which is exactly the coupling keeping it a plain string
  # scanner avoids.
  module WikiLinks
    OPEN  = "[["
    CLOSE = "]]"

    # What separates a link's text half from its id half, and how long an
    # id is. 32 lowercase hex characters, no dashes -- the single
    # rendering of a `notes.stable_id` (ADR-0016 part 1), shared by the
    # column, this grammar and the content hash. A dashed UUID here would
    # be a *different* identifier for the same note.
    ID_SEPARATOR = "::"
    ID_LENGTH    = 32

    # Characters an id suffix occupies: `::` plus the id. Fixed, because
    # the id's length is.
    ID_SUFFIX_SIZE = ID_SEPARATOR.size + ID_LENGTH

    # One `[[...]]` occurrence. `start`/`size` are in *characters*, not
    # bytes, and cover the brackets as well as the text between them --
    # they are what a caret position or a click gets compared against,
    # and both of those are character offsets in `TextEditor`.
    #
    # `id` is the stable id this link is bound to, or nil for an unbound
    # one. `id_at` is where that suffix begins -- and it is meaningful
    # either way: for a bound link it is where `::` actually is (what a
    # renderer eliding the id needs), for an unbound one it is where an
    # id *would* be inserted (what the binder needs). One field answers
    # both questions because they are the same offset.
    #
    # `transclude` is the `![[Text::id]]` form -- see `.transclusion`.
    record Ref,
      target : String,
      label : String?,
      start : Int32,
      size : Int32,
      id : String?,
      id_at : Int32,
      transclude : Bool = false do
      # What a reader should see: the label when there is one, the
      # target otherwise. Never the id -- that half is machinery, and
      # nothing displays it.
      def display : String
        label || target
      end

      # Is this link carrying a stable id?
      def bound? : Bool
        !id.nil?
      end

      # What makes this link *the same link* as another one (ticket #58):
      # the id when there is one, the text when there is not.
      #
      # The id half is authoritative and the text half is presentation
      # (ADR-0016 part 2), so two bound links to one note are one link
      # however differently they read -- which is the ordinary state of a
      # note that mentioned something twice and was renamed once, since
      # `#resync_referrers!` rewrites neither spelling. Text is the
      # identity only for an unbound link, where it is the only identity
      # there is.
      #
      # A pair rather than a bare `String` so that an unbound link whose
      # text happens to *look* like an id cannot collide with a bound one
      # that has it. That is a contrived note title and a real bug, and
      # the pair costs nothing.
      #
      # And `transclude` beside them (plan note 188, slice 2): under `![[`
      # the id names a *line*, under `[[` a *note*, so `[[X::<id>]]` and
      # `![[X::<id>]]` are two links that share 32 characters and nothing
      # else. Keyed on the id alone, whichever came first swallowed the
      # other -- a plain link written before an embed of the same id cost
      # the embed its `ref` row and its LINKS OUT listing.
      def identity : {String?, String?, Bool}
        {id, bound? ? nil : target, transclude}
      end

      # Characters the id suffix occupies inside this link: 34 when
      # bound, 0 when not. The half-open range `id_at...id_end` is
      # exactly what a renderer hiding the id has to skip.
      def id_size : Int32
        bound? ? ID_SUFFIX_SIZE : 0
      end

      def id_end : Int32
        id_at + id_size
      end

      # This link exactly as it appears in `body`, minus the id.
      #
      # For anything that has to fall back to showing the raw link --
      # `Burl::HtmlExport` leaves a link it cannot resolve as literal
      # text, which is how CommonMark gives "a dangling link stays
      # plain" for free -- because *the id is never displayed*. Not a
      # re-rendering from the parsed parts: whitespace, the label
      # separator and everything else a person typed comes back
      # character for character, and only the 34 characters nobody typed
      # are dropped.
      def literal(body : String) : String
        return body[start, size] unless bound?
        body[start, id_at - start] + body[id_end, end_index - id_end]
      end

      # Character index one past the closing bracket -- the half-open
      # end of `start...end_index`, so `#contains?` and every caller
      # doing range arithmetic agree on the boundary.
      def end_index : Int32
        start + size
      end

      # Is character offset `pos` inside this link?
      #
      # Inclusive of both ends, unlike the half-open range above, and on
      # purpose: this answers "would Ctrl+Enter follow this link", and a
      # caret sitting immediately after the final `]` is still visually
      # on the link -- the same latitude every editor gives the caret at
      # the end of a word.
      def contains?(pos : Int32) : Bool
        pos >= start && pos <= end_index
      end

      # Is character offset `pos` *on* this link -- half-open, so the
      # offset one past the final `]` is not.
      #
      # The click-shaped question, where `#contains?` is the
      # caret-shaped one, and the difference is not pedantry. A caret
      # sits *between* characters and deserves the latitude
      # `#contains?` gives it; a click names a glyph, and the pixel ->
      # character step it arrives through
      # (`App#visual_column_for_pixel`) clamps every pixel past the end
      # of a line to that line's last column. So a line ending in a
      # link would answer "yes, this link" for a click anywhere in the
      # empty half of the pane beside it -- text the user can see is
      # blank. Following a link from a blank space is worse than not
      # following it at all, which is why the two questions get two
      # methods rather than one with an opinion.
      def covers?(pos : Int32) : Bool
        pos >= start && pos < end_index
      end
    end

    # The positions `.extract` looked at, for a spec that bounds them.
    class Work
      property steps : Int64 = 0_i64
    end

    # Every link in `body`, in the order they appear.
    #
    # Duplicates are kept: two `[[Storage engine]]`s in one note are two
    # occurrences, because the UI has to colour both. Callers that want
    # each link once (`Notes#sync_links!` does) ask `.distinct`, which
    # owns the one correct rule for what "the same link twice" means.
    def self.extract(body : String, work : Work? = nil) : Array(Ref)
      refs = [] of Ref
      chars = body.chars
      i = 0
      while i < chars.size - 1
        work.try { |w| w.steps += 1 }
        unless chars[i] == '[' && chars[i + 1] == '['
          i += 1
          next
        end
        # Scan for the closing pair, stopping at the end of the line --
        # see the class comment on why an unclosed `[[` must not run on.
        #
        # A further `[[` on the way *takes the closer over* (ticket #61):
        # `open` follows the last opener seen, so the `]]` pairs with
        # that one and the openers before it are abandoned as text. They
        # cannot be picked up by a later pass and are not meant to be --
        # the only `]]` that could have closed them is the one just
        # consumed.
        open = i
        j = i + 2
        close = nil.as(Int32?)
        while j < chars.size - 1
          work.try { |w| w.steps += 1 }
          break if chars[j] == '\n'
          if chars[j] == ']' && chars[j + 1] == ']'
            close = j
            break
          end
          open = j if chars[j] == '[' && chars[j + 1] == '['
          j += 1
        end
        # The line, or the text, ended with no closer, so no opener before
        # `j` can close either: the scan goes on from there.
        unless close
          i = j
          next
        end
        if ref = parse(chars[(open + 2)...close].join, open, close + 2 - open)
          refs << transclusion(ref, chars, open)
        end
        # Past the closing brackets, so `[[a]]` cannot be re-entered
        # from inside itself and `]]` is never read as the start of
        # anything.
        i = close + 2
      end
      refs
    end

    # `text` with each link as it reads: `[[Plan::<id>]]` is `[[Plan]]`. For
    # text burl shows as it is, such as a title or a line of the run panel;
    # a body keeps the ids, which its view hides.
    def self.as_read(text : String) : String
      return text unless text.includes?(ID_SEPARATOR)
      chars = text.chars
      cursor = 0
      String.build do |io|
        extract(text).each do |ref|
          next unless ref.bound?
          (cursor...ref.id_at).each { |at| io << chars[at] }
          cursor = ref.id_end
        end
        (cursor...chars.size).each { |at| io << chars[at] }
      end
    end

    # Every link in `body` once, in first-appearance order -- what a
    # reconciler wants, and ordered rather than a `Set` so that anything
    # built from it (an error message, a test) is deterministic.
    #
    # **Distinct by `Ref#identity` -- the note a link names, not the text
    # it reads as** (ticket #58). Deduping on the text was the whole
    # story before `[[Text::id]]`; since ticket #43 it is a partial view
    # of the body, and wrong in both directions. Two links reading the
    # same can point at different notes, so text collapses a pair that is
    # really two; two reading differently -- a spelling from before a
    # rename beside one from after -- point at the same note, so text
    # keeps a pair that is really one.
    #
    # `Ref`s rather than target strings for the same reason the id is the
    # key. Every consumer of this list resolves what it gets, and
    # resolution is `Notes#resolve_ref` -- id first, title only as a
    # fall-back -- which a bare string cannot be asked for. A caller that
    # really does want text can `.map(&.target)` and will at least be
    # *choosing* the lossy view.
    #
    # The `Ref` kept is the **first** occurrence, so its offsets point at
    # text that is really there -- callers that carry a link's position
    # (the dangling column keys on `{id, target}`, and a future one may
    # want to scroll to it) get a link the body actually contains, not a
    # synthesised one.
    #
    # A bound and an unbound link to the same note stay two entries: this
    # module resolves nothing and cannot know the text half names the
    # note the id does. Both callers want them apart anyway -- the
    # unbound one dangles until something binds it, the bound one never
    # did.
    def self.distinct(body : String) : Array(Ref)
      seen = Set({String?, String?, Bool}).new
      extract(body).select { |ref| seen.add?(ref.identity) }
    end

    # The link containing character offset `pos`, or nil -- "what would
    # Ctrl+Enter follow from here".
    def self.at(body : String, pos : Int32) : Ref?
      extract(body).find(&.contains?(pos))
    end

    # The link *on* character offset `pos`, or nil -- "what did this
    # click land on" (ticket #17). The half-open counterpart of `.at`;
    # see `Ref#covers?` for why a click and a caret are not asking the
    # same question.
    def self.on(body : String, pos : Int32) : Ref?
      extract(body).find(&.covers?(pos))
    end

    # `ref` widened over a `!` written immediately before its `[[` and
    # marked `transclude`, or `ref` unchanged (plan note 188, slice 1).
    #
    #     ![[A nested note::0191f3...|Depth 2]] -> line 0191f3..., drawn in place
    #
    # Under `![[` the id half names a **line** (`blocks.stable_id`); under
    # `[[` it names a **note**. Both are 32 lowercase hex, so nothing here
    # can tell them apart and nothing tries: the prefix says which table
    # to look in. A line id written without it is a bound note link that
    # dangles, as it did before this form existed.
    #
    # **Only a bound link becomes an embed.** `![[Title]]` names no line,
    # and resolving it by title to a whole note is a later slice (the
    # plan's decision E); until then it stays a `!` of prose beside an
    # ordinary link.
    #
    # `start` and `size` cover the `!`, so everything that treats a link
    # as one run -- the caret's atomic token, the source view's colour,
    # `#literal` -- treats the embed as one run without knowing the
    # prefix exists. `id_at` is absolute and the id did not move.
    #
    # **`\![[...]]` is not an embed** (the coordinator's ruling,
    # 2026-09-26): a backslash before the `!` is CommonMark's escape and
    # says "this `!` is a character". An odd run of backslashes escapes
    # it, an even run is escaped backslashes and leaves it an embed --
    # CommonMark's own counting. cmark consumes the backslash, so the
    # reading view asks this of the raw source span, not of the text
    # node it drew.
    private def self.transclusion(ref : Ref, chars : Array(Char), open : Int32) : Ref
      return ref unless ref.bound? && embed_prefixed?(chars, open)
      ref.copy_with(start: ref.start - 1, size: ref.size + 1, transclude: true)
    end

    # Is the `[[` at `open` written with an embed's `!` -- one immediately
    # before it that no backslash escapes? The embed prefix alone, bound
    # or not: `.transclusion` asks it of a bound link, `.bind` of an
    # unbound one (#575).
    private def self.embed_prefixed?(chars : Array(Char), open : Int32) : Bool
      return false unless open > 0 && chars[open - 1] == '!'
      slashes = 0
      at = open - 2
      while at >= 0 && chars[at] == '\\'
        slashes += 1
        at -= 1
      end
      slashes.even?
    end

    private def self.parse(inner : String, start : Int32, size : Int32) : Ref?
      # Right to left, in two steps. `#partition` splits on the *first*
      # `|`, which is what this has always done and is kept rather than
      # re-decided -- a label may contain `|`, a target may not. Then the
      # id comes off the tail of the target half, which is the step that
      # makes `::` inside a title harmless.
      raw_target, separator, raw_label = inner.partition('|')
      # `\|` is the separator written so a GFM table cell does not end at
      # it (plan 188's backlog): the backslash is the escape's, not the
      # target's. Dropped from the end only, so the id's offset, counted
      # from the start, is unchanged and a bind lands before it.
      raw_target = raw_target.rchop if !separator.empty? && raw_target.ends_with?('\\')
      text, id, id_offset = split_id(raw_target)
      target = text.strip
      return nil if target.empty?
      label = raw_label.strip
      Ref.new(target, label.empty? ? nil : label, start, size,
        id, start + OPEN.size + id_offset)
    end

    # `{text, id, offset}` for a link's target half: the presentation
    # text, the stable id if there is one, and the offset *within
    # `raw`* where the id suffix sits (bound) or belongs (unbound).
    #
    # Trailing whitespace is measured off before the tail is examined, so
    # `[[Storage engine::0191... ]]` is bound and an id inserted into
    # `[[Storage engine ]]` lands against the text rather than against
    # the bracket. Leading whitespace is left where it is, because the
    # offset is counted from the start.
    private def self.split_id(raw : String) : {String, String?, Int32}
      trimmed = raw.rstrip
      cut = trimmed.size - ID_SUFFIX_SIZE
      if cut >= 0
        tail = trimmed[cut..]
        if tail.starts_with?(ID_SEPARATOR)
          id = tail[ID_SEPARATOR.size..]
          return {trimmed[0, cut], id, cut} if stable_id?(id)
        end
      end
      {raw, nil, trimmed.size}
    end

    # Exactly 32 lowercase hex characters. Uppercase is deliberately not
    # accepted: one rendering everywhere (ADR-0016 part 1), so
    # `[[Thing::ABCD...]]` is a title that happens to contain `::`, not a
    # link bound to a differently-spelled id.
    private def self.stable_id?(text : String) : Bool
      return false unless text.size == ID_LENGTH
      text.each_char.all? { |c| c.ascii_number? || ('a' <= c <= 'f') }
    end

    # `body` with a `::<id>` written into every unbound link the block
    # resolves, plus the `{at, size}` insertions that produced it -- in
    # *original* `body` offsets, ascending, which is what a caller
    # keeping character-offset data (`notes.rich_spans`) in step needs.
    #
    # The block is called once per unbound link and returns the stable id
    # to bind, or nil to leave it alone. Already-bound links are never
    # touched, which is the whole of what makes re-running this a no-op.
    #
    # Nothing visible changes: this inserts the invisible half of a link
    # and never rewrites, reorders or re-spaces a character a reader can
    # see. `Notes#bind_link_ids!` is where that distinction is argued
    # against `Notes#rename`'s promise not to edit anyone's prose.
    #
    # **`![[Title]]` is never bound** (#575). The block answers with a
    # *note* id, and under `![[` an id names a *line*: binding one wrote
    # `![[Title::<note id>]]`, which `.transclusion` then read as an embed
    # of a line no note has -- the card went dangling and, since slice 2,
    # `Notes#reconcile_links!` deleted the edge the unbound link had had.
    # Until the plan's decision E (a whole-note embed by title) says what
    # `![[Title]]` means, it stays what `.transclusion` says it is: a `!`
    # of prose beside an ordinary, unbound link, resolved by title. An
    # escaped `\![[Title]]` is an ordinary link and binds as one.
    def self.bind(body : String, & : Ref -> String?) : {String, Array({Int32, Int32})}
      insertions = [] of {Int32, Int32}
      cursor = 0
      chars = body.chars
      offsets = byte_offsets(body)
      bytes = body.to_slice
      bound = String.build do |io|
        extract(body).each do |ref|
          next if ref.bound?
          next if embed_prefixed?(chars, ref.start)
          id = yield ref
          next unless id
          io.write(bytes[offsets[cursor]...offsets[ref.id_at]])
          io << ID_SEPARATOR << id
          # Measured from what was actually written rather than assumed
          # to be `ID_SUFFIX_SIZE`: these offsets are what shifts
          # `rich_spans`, and a length that disagreed with the text by
          # one would corrupt styling silently, which is the worst
          # failure available here.
          insertions << {ref.id_at, ID_SEPARATOR.size + id.size}
          cursor = ref.id_at
        end
        io.write(bytes[offsets[cursor]..])
      end
      {bound, insertions}
    end

    # Where each of `text.chars` begins in its bytes, and the end of the text.
    # A rewrite copies the bytes between two of them, so a byte that is not
    # part of a character is kept as it is.
    private def self.byte_offsets(text : String) : Array(Int32)
      offsets = [] of Int32
      reader = Char::Reader.new(text)
      while reader.pos < text.bytesize
        offsets << reader.pos
        reader.next_char
      end
      offsets << text.bytesize
    end
  end
end
