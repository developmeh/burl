require "json"

module Burl
  # Keeps `notes.rich_spans` in step when the backend inserts characters
  # into a `body`.
  #
  # ## Why this exists in `backend/` at all
  #
  # `rich_spans` is a JSON array of `{from, to, ...}` runs whose offsets
  # are *character offsets into `body`* -- and `Burl::UI::RichText` owns
  # that format, deliberately: `Notes#set_rich_spans` says in as many
  # words that "`burl-backend` doesn't know what a span is", because a
  # second parser is a second place to keep a format definition.
  #
  # Ticket #43 broke that arrangement, and the break is structural rather
  # than a matter of taste. Binding a `[[Text]]` into a `[[Text::id]]`
  # *inserts characters into a body*, from `Notes#resync_referrers!` --
  # which runs under the UI, under `burl-mcp` and inside a migration.
  # `RichText.shift` already does exactly the right arithmetic and cannot
  # be called from any of those: it lives in `ui/`, and `backend/` cannot
  # depend on the renderer without inverting the dependency the whole
  # project is arranged around. The alternatives were worse -- skipping
  # injection for any note that has spans leaves richtext notes' links
  # permanently unbound, and doing the injection up in the UI leaves
  # `burl-mcp` and the migration writing bodies with no binding at all.
  #
  # So the coupling is taken, and made as small as it can be:
  #
  #   * **Insertion only.** No deletion, no replacement. That is the one
  #     branch of `RichText.shift` this needs, and the simplest one.
  #   * **Two field names, no model.** `from` and `to` are read and
  #     rewritten; every other key -- `bold`, `italic`, `color`, anything
  #     a later version adds -- is copied through untouched as parsed
  #     JSON. This does not know what a span *means*, only that two of
  #     its numbers are body offsets.
  #   * **Tolerant like the parser it shadows.** `RichText.parse` returns
  #     no spans rather than raising on a column it cannot read, on the
  #     grounds that stored data should not take the app down. The same
  #     rule with the opposite action applies here: anything unparseable
  #     or unexpectedly shaped is passed through *unchanged*, because the
  #     backend's job is to avoid corrupting what it does not understand,
  #     and destroying a column it failed to read would be worse than
  #     leaving offsets stale.
  #
  # ## The boundary rule, which must match `RichText.shift`
  #
  # For an insertion of `len` characters at offset `at` (i.e. `shift`
  # with `removed_len == 0`, so `edit_end == edit_start` and the middle
  # branches are unreachable):
  #
  #     from' = from >= at ? from + len : from
  #     to'   = to  >  at  ? to  + len  : to
  #
  # So an insertion exactly on a boundary lands *outside* the runs either
  # side: a run ending at `at` does not grow, and a run starting at `at`
  # moves along. That asymmetry is not incidental -- it is what stops an
  # injected id from inheriting the styling of the word in front of it.
  # `rich_spans_spec.cr` pins both halves; if `RichText.shift` ever
  # changes its boundary handling, that spec is the thing that has to be
  # changed with it.
  module RichSpans
    # `json` with every span offset moved past `insertions`, or `json`
    # unchanged when there is nothing to do or nothing this understands.
    #
    # `insertions` are `{at, size}` pairs in the *pre-insertion* offset
    # space -- exactly what `WikiLinks.bind` returns -- so they are
    # applied by summing rather than sequentially, and their order does
    # not matter.
    def self.shift(json : String?, insertions : Array({Int32, Int32})) : String?
      return json if json.nil? || json.blank? || insertions.empty?

      parsed = begin
        JSON.parse(json)
      rescue JSON::ParseException
        return json
      end
      spans = parsed.as_a?
      return json unless spans

      moved = spans.map do |element|
        object = element.as_h?
        next element unless object
        from = object["from"]?.try(&.as_i?)
        to = object["to"]?.try(&.as_i?)
        next element unless from && to
        # `#dup` rather than mutating what `JSON.parse` handed back, and
        # a Hash because Crystal's preserves insertion order -- the
        # rewritten column comes out with its keys in the order they went
        # in, which keeps a diff of a `.burl`'s SQL export readable.
        shifted = object.dup
        shifted["from"] = JSON::Any.new((from + delta(from, insertions, at_boundary: true)).to_i64)
        shifted["to"] = JSON::Any.new((to + delta(to, insertions, at_boundary: false)).to_i64)
        JSON::Any.new(shifted)
      end
      moved.to_json
    end

    # How far `offset` moves. `at_boundary` is whether an insertion
    # sitting exactly on `offset` pushes it along -- true for a run's
    # `from`, false for its `to`. See the boundary rule above.
    private def self.delta(offset : Int32, insertions : Array({Int32, Int32}),
                           at_boundary : Bool) : Int32
      insertions.sum do |(at, size)|
        moves = at_boundary ? at <= offset : at < offset
        moves ? size : 0
      end
    end
  end
end
