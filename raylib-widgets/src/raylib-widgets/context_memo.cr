module RaylibWidgets
  # A reference, compared by **identity**, together with the size it had
  # at the moment the fingerprint was taken.
  #
  # The identity half is what makes a key cheap: comparing two arrays
  # with `==` walks them, and the arrays this is used on are a frame's
  # worth of tree rows and a note's whole outbound-link list. Comparing
  # the *object* is one pointer test, and it answers a different but
  # sufficient question -- "is this literally the array I was handed
  # last time?" A rebuilt array that happens to hold identical values
  # reads as different and costs one wasted recompute; nothing reads as
  # the same when it is not. That is `BodyMemo`'s trade exactly (see
  # its header: "different object => *maybe* the same characters, and
  # the memo recomputes"), and the same reasoning applies for the same
  # reason.
  #
  # Holding the reference rather than only its `object_id` is
  # load-bearing and not an accident of style. An `object_id` kept
  # alone would let the array be collected and a *different* array be
  # allocated at that address, at which point two unrelated snapshots
  # compare equal and the memo serves a stale answer. Keeping the
  # reference keeps the address reserved for as long as the memo could
  # ever compare against it.
  #
  # The size is the other half, and it exists because an array can be
  # emptied *in place*: burl's `App#reset_to!` calls `@links_out.clear`
  # rather than reassigning, which leaves the identity intact while
  # changing every answer derived from it. `@size` is copied out at
  # snapshot time, so the key taken before the clear and the key taken
  # after it disagree even though both name one object.
  # Generic over the element type only because Crystal will not take
  # `Reference` as the type of an instance variable ("use a more
  # specific type"); nothing in here reads an element, and `.of` means
  # no caller has to write the parameter out.
  struct Fingerprint(T)
    getter ref : Array(T)
    getter size : Int32

    def self.of(array : Array(T)) : Fingerprint(T)
      new(array, array.size)
    end

    def initialize(@ref : Array(T), @size : Int32)
    end

    def ==(other : Fingerprint(T)) : Bool
      @size == other.size && @ref.same?(other.ref)
    end
  end

  # A memo over a value that is expensive to derive and cheap to
  # *decide the freshness of*, on the rule `BodyMemo` established for
  # burl's body pane (tickets #33/#34) and for the same reason:
  #
  #   **validity is decided by a key derived from state, never by a
  #   counter somebody has to bump or an `invalidate!` somebody has to
  #   remember.**
  #
  # Named for its first caller -- burl's context pane -- the way
  # `FileBrowser` next door is named for "Open database". Nothing in
  # here knows what a context pane is; the key is entirely the caller's,
  # which is exactly the difference from `BodyMemo`.
  #
  # This codebase has now watched the other shape fail by name four
  # times -- "the one call site nobody remembered" in HANDOFF, the
  # per-device counters ADR-0016 reversed in favour of a content hash,
  # and the Merkle hash that went stale because ticket #43 added a
  # write path that did not exist when ticket #45's invariant was
  # written. The last of those is the sharpest: *a rule spread across
  # "every mutation" only covers the mutations that existed when it was
  # written.* A key that is read from live state at the moment of the
  # question has nothing to forget.
  #
  # `BodyMemo` is not reused here because its key is half-built in:
  # it snapshots a `TextEditor`'s line objects, which is exactly right
  # for anything derived from the body buffer and has nothing to say
  # about anything derived from SQLite. This is the same discipline
  # with the whole key left to the caller -- which puts the burden
  # where `BodyMemo`'s header already puts it: *"anything a memoised
  # value reads and this key does not name is a bug of exactly the
  # kind this class exists to make hard, so keep the key beside the
  # computation."*
  class ContextMemo(T, K)
    @key : K?
    @value : T?

    # Cheap counters so a spec can assert *that the memo hit* rather
    # than only that it returned the right answer -- a memo that
    # recomputes every time is still correct, and is the failure mode
    # worth catching. Same pair, and same motivation, as `BodyMemo`'s.
    getter hits : Int32 = 0
    getter misses : Int32 = 0

    def initialize
      @key = nil
      @value = nil
      @primed = false
    end

    # True once something has been computed and stored. Separate from
    # `@value` so that a legitimately nilable `T` -- "there is no
    # answer for this input" is a real cached answer -- is not
    # mistaken for an empty cache.
    getter? primed : Bool

    # The memoised value for `key`, computing it through the block only
    # when the key moved.
    def get(key : K, & : -> T) : T
      if @primed && @key == key
        @hits += 1
        return @value.as(T)
      end
      @misses += 1
      value = yield
      @key = key
      @value = value
      @primed = true
      value
    end

    # Drops the cached value. Nothing in the app needs to call this --
    # that is the whole point of keying on state -- and it exists for
    # specs. If you find yourself calling it from a mutation site, the
    # key is missing a field instead.
    def forget! : Nil
      @key = nil
      @value = nil
      @primed = false
    end

    def reset_stats! : Nil
      @hits = 0
      @misses = 0
    end
  end
end
