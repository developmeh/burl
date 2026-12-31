require "./text_editor"

module RaylibWidgets
  # A memo over whatever a `TextEditor` is currently holding, whose
  # validity is decided by **content** and never by a frame counter or
  # a hand-written `invalidate!` call at every mutation site.
  #
  # The one type in this shard that depends on another one in it, which
  # is what makes it belong here rather than beside its caller: it reads
  # `TextEditor#line_count`/`#line` and nothing else. "The body buffer"
  # below is burl's name for the editor this was written against; every
  # word of the argument holds for any `TextEditor` with more mutation
  # sites than a reader can keep in their head.
  #
  # ## Why content, and not a revision number
  #
  # The obvious shape is a `@body_revision` integer bumped wherever the
  # buffer changes. It is also the shape this repo has watched fail
  # three times under a different name: an invariant spread across
  # every mutation site fails *silently* the first time one call site
  # forgets it (HANDOFF's "the one call site nobody remembered"; it is
  # also exactly why ADR-0016 reversed per-device counters in favour
  # of a content hash). The body buffer has more mutation sites than
  # anywhere else in the app -- every keystroke path, undo, redo,
  # paste, the rich-text toolbar, a format switch, an external reload
  # -- and a stale structural view is not a crash, it is a note that
  # renders as somebody else's text.
  #
  # It also has to survive contact with ADR-0016 part 3: once blocks
  # land, "what changed" stops being a monotonic counter over one
  # buffer and becomes a set of dirty blocks. A memo keyed on the
  # content it was computed from narrows to per-block naturally; a memo
  # keyed on a frame or a revision counter has to be rewritten.
  #
  # ## What "content" costs, and why it is not the text
  #
  # The cheap-looking key is `TextEditor#text`, and it is a trap:
  # that method is `@lines.join('\n')`, so *asking* whether the buffer
  # changed would allocate the whole buffer every frame -- which is a
  # large share of the very GC churn ticket #33 measured (30.4% of
  # cycles in `libgc` with a 60 KB note open).
  #
  # So the key is the buffer's **line objects**, compared by identity.
  # Crystal `String`s are immutable and `TextEditor` edits by replacing
  # whole line strings (`@lines[row] = line[0, col] + ch + ...`), so:
  #
  #   - same object at the same index => same characters, always;
  #   - different object => *maybe* the same characters, and the memo
  #     recomputes. A wasted recompute, never a wrong answer.
  #
  # That makes validation `line_count` pointer comparisons with no
  # allocation at all, against a re-parse or a re-tokenise of the whole
  # buffer. The snapshot holds references to the very strings the
  # editor holds -- it copies no characters and keeps nothing alive
  # that the editor was not already keeping alive.
  #
  # ## The rest of the key
  #
  # `K` is everything *other than the buffer text* that the memoised
  # value was computed from, compared with `==`. For the structural
  # view that is the note's format, its id, the font size and the pane
  # width (both feed the word wrap), and the rich-text spans. For the
  # tokeniser it is `Nil`: tokens depend on nothing but the characters.
  #
  # Anything a memoised value reads and this key does not name is a
  # bug of exactly the kind this class exists to make hard, so keep
  # the key beside the computation rather than here.
  class BodyMemo(T, K)
    @lines : Array(String)
    @key : K?
    @value : T?

    # Cheap counters so a spec (and burl's `ui/bench/body_frame_bench.cr`)
    # can assert *that the memo hit*, rather than only that it
    # returned the right answer -- a memo that recomputes every time
    # is still correct, and is the failure mode worth catching.
    getter hits : Int32 = 0
    getter misses : Int32 = 0

    # `#forget!` is a second copy of these four: Crystal counts an ivar as set
    # only when `initialize` assigns it itself, not through a call.
    def initialize
      @lines = [] of String
      @key = nil
      @value = nil
      @primed = false
    end

    # True once something has been computed and stored. Separate from
    # `@value` because `T` is legitimately nilable for the structural
    # view: "there is no structural rendering for this note" is a real
    # cached answer, not an empty cache.
    getter? primed : Bool

    # The memoised value for `editor`'s current contents under `key`,
    # computing it through the block only when one of the two moved.
    #
    # The block receives the line snapshot rather than reaching for
    # `TextEditor#text` again, so a caller that wants the joined
    # buffer joins the same array the key was taken from -- there is
    # no window in which the two could be different strings.
    def get(editor : TextEditor, key : K, & : Array(String) -> T) : T
      if @primed && @key == key && lines_unchanged?(editor)
        @hits += 1
        return @value.as(T)
      end
      @misses += 1
      lines = Array(String).new(editor.line_count) { |i| editor.line(i) }
      value = yield lines
      @lines = lines
      @key = key
      @value = value
      @primed = true
      value
    end

    # Drops the cached value. Nothing in the app needs to call this --
    # that is the whole point of keying on content -- and it exists
    # for specs and for a future caller that has a *reason* the key
    # cannot express. If you find yourself calling it from a mutation
    # site, the key is missing a field instead.
    # `#initialize` sets the same four.
    def forget! : Nil
      @lines = [] of String
      @key = nil
      @value = nil
      @primed = false
    end

    def reset_stats! : Nil
      @hits = 0
      @misses = 0
    end

    # `same?`, not `==`, and not only for the allocation argument above.
    # **The identity comparison is also what keeps a post-swap hit
    # unreachable in burl.** `App#reset_to!` unloads every texture
    # (`@textures.clear`) while `@body_structured_memo`'s cached spans
    # still hold those textures by value. It survives that only because a
    # swap installs a NEW editor, and the reopened note's lines are new
    # String objects, so this misses. Loosened to `==`, equal text would
    # hit and draw freed texture ids: the second route to #477's symptom.
    # `body_memo_spec.cr`, "misses on equal text in a fresh editor", pins it.
    private def lines_unchanged?(editor : TextEditor) : Bool
      return false unless @lines.size == editor.line_count
      @lines.each_with_index do |line, i|
        return false unless line.same?(editor.line(i))
      end
      true
    end
  end
end
