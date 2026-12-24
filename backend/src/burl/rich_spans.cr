require "json"
require "./json_whole"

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
  #   * **Two edits, not every edit.** `#shift` is an insertion, which is
  #     all `#resync_referrers!` ever performs; `#remap` is the single
  #     replaced region a whole-body rewrite amounts to (#299). Between
  #     them that is every branch of `RichText.shift`, and `#remap`
  #     hands the insertion case straight to `#shift` rather than
  #     spelling it a second time.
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
  #
  # ## The replacement rule, which must match it too (#299)
  #
  # `#remap` takes the other branches, and they are transcribed from
  # `RichText.shift` rather than re-derived. For a region
  # `[at, at + removed)` becoming `inserted` characters, with
  # `slide = inserted - removed`:
  #
  #     from' = from < at            ? from
  #           : from >= at + removed ? from + slide
  #           :                        at + inserted
  #     to'   = to  <= at            ? to
  #           : to  >= at + removed  ? to + slide
  #           :                        at
  #
  # ...and a run whose two endpoints meet is **dropped**, because a
  # deletion that subsumed it left nothing to style. That is the one
  # thing `#shift` never does and the reason the two cannot share a
  # signature: an insertion cannot empty a run, so `#shift` returns
  # exactly the spans it was given, one for one.
  module RichSpans
    # The offsets this moves. A span with one outside is left as it is, as is
    # one that an edit would move outside.
    OFFSETS = JsonWhole::COUNT

    # The styling keys burl-ui's spans carry (`RichText::Span`). A false
    # or absent one styles nothing.
    STYLE_KEYS = %w[bold italic color]

    # `json` in one canonical spelling, so two columns that style the same
    # characters the same way compare equal (plan 280 backlog, rich_spans
    # normalisation). burl-ui writes spans back normalised, adding
    # `"italic":false`, and another writer may order keys differently; a
    # drain comparing the bytes reported a change that meant nothing, and
    # queued a conflict when both sides had only re-spelled (measured on
    # master 9cd0dfa7, 2026-11-20).
    #
    # The canonical form: a styling key that is false or null is dropped;
    # a span left with no styling and no other key is dropped, as is an
    # empty one; spans are sorted by offset, and touching spans with the
    # same styling are fused, as `RichText#normalize` does; each span's
    # keys are sorted. **A key this does not know is kept** (#91), so a
    # span carrying data the UI cannot read is never dropped or fused into
    # its neighbour. Nil for no styling at all. A column that does not
    # parse as spans is returned as it was, so it still compares by its
    # bytes.
    def self.canonical(json : String?) : String?
      return nil if json.nil? || json.blank?
      parsed = begin
        JSON.parse(json)
      rescue JSON::ParseException
        return json
      end
      elements = parsed.as_a? || return json
      spans = [] of Hash(String, JSON::Any)
      elements.each do |element|
        object = element.as_h? || return json
        from = object["from"]?.try(&.as_i64?)
        to = object["to"]?.try(&.as_i64?)
        return json unless from && to
        next if to <= from
        kept = {} of String => JSON::Any
        object.each do |key, value|
          next if key == "from" || key == "to"
          next if STYLE_KEYS.includes?(key) && (value.raw.nil? || value.raw == false)
          kept[key] = value
        end
        next if kept.empty? # rule:plainspan
        kept["from"] = JSON::Any.new(from)
        kept["to"] = JSON::Any.new(to)
        spans << kept
      end
      spans.sort_by! { |span| {span["from"].as_i64, span["to"].as_i64} }
      fused = [] of Hash(String, JSON::Any)
      spans.each do |span|
        last = fused.last?
        # A placed object (a `kind`, an image) never fuses with its
        # neighbour, as RichText#normalize does not: two adjacent pictures
        # are two, and one picture is not the same content as two.
        placed = last.try(&.has_key?("kind")) || span.has_key?("kind")
        if last && !placed && last["to"].as_i64 == span["from"].as_i64 && style_of(last) == style_of(span) # rule:canonplaced
          last["to"] = span["to"]
        else
          fused << span.dup
        end
      end
      return nil if fused.empty?
      fused.map { |span| span.to_a.sort_by(&.[0]).to_h }.to_json
    end

    private def self.style_of(span : Hash(String, JSON::Any)) : Hash(String, JSON::Any)
      span.reject { |key, _| key == "from" || key == "to" }
    end

    # Whether two columns style the same characters the same way.
    def self.same?(a : String?, b : String?) : Bool
      canonical(a) == canonical(b)
    end

    # `json` with every span offset moved past `insertions`, or `json`
    # unchanged when there is nothing to do or nothing this understands.
    #
    # `insertions` are `{at, size}` pairs in the *pre-insertion* offset
    # space -- exactly what `WikiLinks.bind` returns -- so they are
    # applied by summing rather than sequentially, and their order does
    # not matter.
    def self.shift(json : String?, insertions : Array({Int32, Int32})) : String?
      return json if json.nil? || json.blank? || insertions.empty?
      map_spans(json) do |from, to|
        {from + delta(from, insertions, at_boundary: true),
         to + delta(to, insertions, at_boundary: false)}
      end
    end

    # `json` re-mapped for a body that has just been rewritten from
    # `before` to `after` -- ticket #299.
    #
    # ## Why a whole-body writer owes this at all
    #
    # `notes.rich_spans` is character offsets into `body`, and
    # `Notes#set_body` replaces `body` outright. Before #299 it left the
    # column exactly as it found it, so a richtext note rewritten
    # through `burl_note_set_body` (or `burl_note_append`, or any of the
    # task tools) kept every offset it had, now indexing text that is
    # not there: the styling lands on whatever characters happen to
    # occupy those positions, or past the end of the body. Three other
    # paths were already careful about the column -- `#resync_referrers!`
    # shifts it, `burl_note_delete`/`restore` carry it, `#set_format`
    # keeps it -- and the one that rewrites the text it indexes did not.
    #
    # ## The edit is *recovered*, not described
    #
    # A whole-body writer hands over a document and no edit descriptor,
    # so the change is recovered by comparing the two bodies, which is
    # exactly what `App#sync_rich_spans!` does on the UI side for the
    # same reason (`TextEditor` reports no descriptor either). `#diff`
    # trims the common prefix and suffix and reports the one region
    # between them: exact for the lengths always, and exact for the
    # *region* whenever the rewrite touched one contiguous place.
    #
    # A rewrite that touched two disjoint places reports the region
    # spanning both, and the runs caught between them collapse onto its
    # edges -- styling lost rather than offsets corrupted, the same
    # known-coarse corner `RichText.diff` records for multi-cursor
    # editing. That is the trade this takes deliberately: every offset
    # this returns describes text the note actually spells, which is the
    # property #299 is about, and no offset it returns can point past
    # the end of the body.
    def self.remap(json : String?, before : String, after : String) : String?
      return json if json.nil? || json.blank? || before == after
      at, removed, inserted = diff(before, after)
      # The pure-insertion branch is `#shift`'s, and it is delegated
      # rather than re-derived: with `removed == 0` the two rules above
      # are the same rule (`from` moves for `at <= from`, `to` for
      # `at < to`), and one of them is already pinned against
      # `RichText.shift` by a spec.
      return shift(json, [{at, inserted}]) if removed.zero?
      map_spans(json) do |from, to|
        replace(from, to, at.to_i64, removed, inserted)
      end
    end

    # The `{at, removed_len, inserted_len}` triple describing the change
    # from `before` to `after`. A transcription of `RichText.diff`, for
    # the reason this whole module is a transcription: `backend/` cannot
    # call into `ui/` without inverting the dependency the project is
    # arranged around, and the alternative was leaving `burl-mcp` and
    # the CLI writing bodies with stale offsets behind them.
    #
    # Character-wise, not byte-wise: span offsets are character offsets,
    # and a multi-byte edit would otherwise report a start that lands
    # mid-codepoint.
    def self.diff(before : String, after : String) : {Int32, Int32, Int32}
      return {0, 0, 0} if before == after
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

    # `json` re-mapped from `before` to `after` BY LINE IDENTITY: both are
    # a body's lines as `{stable_id, text}`, and `after` is what a merge
    # made of `before` (#276). A whole-body writer has one edit to map,
    # which `#remap` does; a merge has another writer's edits as well,
    # in as many places as they made them, and `#diff` is one contiguous
    # change -- an edit of theirs above a styled word and one of yours
    # below it would read as one change spanning both, and the styling
    # between would be dropped.
    #
    # So each span's ends are mapped through their own lines:
    #
    # - a line in both, with the same text: the same column of that line,
    #   wherever the line now starts;
    # - a line in both, whose text the merge changed (a line both writers
    #   edited, merged within the line): `#replace`'s rule against that
    #   line's one change -- so text the other writer inserted gets exactly
    #   the styling typing it at that point would get (burl-fb's ruling,
    #   AC 3): inside a run it joins the run; at a run's edge, or outside
    #   one, it gets none;
    # - a line the merge removed: the start of the next line that
    #   survived, or the end of the body -- so a span over removed text
    #   shrinks, and one wholly inside it is dropped.
    #
    # Elements this cannot read pass through byte for byte, as in
    # `#remap` (#545).
    def self.through_lines(json : String?, before : Array({String, String}),
                           after : Array({String, String})) : String?
      return json if json.nil? || json.blank? || before.empty? || before == after
      starts = [] of Int32
      at = 0
      before.each { |(_, text)| starts << at; at += text.size + 1 }
      placed = {} of String => {Int32, String}
      at = 0
      after.each { |(id, text)| placed[id] = {at, text}; at += text.size + 1 }
      ends = {at - 1, 0}.max
      map_spans(json) do |from, to|
        first = line_of(starts, from)
        last = line_of(starts, to)
        if first == last && (found = placed[before[first][0]]?)
          start, text = found
          offset = starts[first]
          moved = within(from - offset, to - offset, before[first][1], text)
          moved.try { |(f, t)| {f + start, t + start} }
        else
          f = point_through(from, true, starts, before, placed, ends)
          t = point_through(to, false, starts, before, placed, ends)
          t > f ? {f, t} : nil
        end
      end
    end

    # The index of the line `offset` falls on: the last line starting at
    # or before it.
    private def self.line_of(starts : Array(Int32), offset : Int64) : Int32
      ((starts.bsearch_index { |s| s > offset } || starts.size) - 1).clamp(0, starts.size - 1)
    end

    # A span's ends within one line, the line's text changed from `old`
    # to `now` by one edit (or not at all).
    private def self.within(from : Int64, to : Int64, old : String, now : String) : {Int64, Int64}?
      return {from, to} if old == now
      at, removed, inserted = diff(old, now)
      replace(from, to, at.to_i64, removed, inserted)
    end

    # One end of a span whose ends lie on different lines, mapped through
    # its own line. `is_from` decides which side of text inserted at that
    # point it lands on: after it for a start, before it for an end.
    private def self.point_through(offset : Int64, is_from : Bool, starts : Array(Int32),
                                   before : Array({String, String}), placed : Hash(String, {Int32, String}),
                                   ends : Int32) : Int64
      line = line_of(starts, offset)
      (line...before.size).each do |i|
        found = placed[before[i][0]]? || next
        start, text = found
        return start.to_i64 if i > line
        col = offset - starts[line]
        old = before[line][1]
        return col + start if old == text
        at, removed, inserted = diff(old, text)
        return col + start if col < at
        return col + start + inserted - removed if col >= at + removed
        # Inside what the other writer replaced: a start after their text,
        # an end before it, so their text is not styled (`#replace`'s rule).
        return start.to_i64 + (is_from ? at + inserted : at)
      end
      ends.to_i64
    end

    # One run's endpoints across a replaced region, or nil for a run the
    # replacement swallowed. See "The replacement rule" above; this is
    # `RichText.shift`'s table with the names it uses there.
    private def self.replace(from : Int64, to : Int64, at : Int64,
                             removed_len : Int32, inserted_len : Int32) : {Int64, Int64}?
      stop = at + removed_len
      slide = inserted_len - removed_len
      moved_from =
        if from < at
          from
        elsif from >= stop
          from + slide
        else
          at + inserted_len
        end
      moved_to =
        if to <= at
          to
        elsif to >= stop
          to + slide
        else
          at
        end
      moved_to > moved_from ? {moved_from, moved_to} : nil
    end

    # The walk both public methods share: parse, rewrite `from`/`to`
    # through the block, serialise.
    #
    # The tolerance rule lives here, in one place, so neither caller can
    # forget it -- text that is not JSON, JSON that is not an array, an
    # element that is not an object, an object without both offsets:
    # every one of those comes back **unchanged** rather than raising or
    # being overwritten. A block returning nil drops that one run, which
    # is `#remap`'s deletion case and something `#shift` never asks for.
    # The sums are in 64 bits, so no edit's size makes one raise.
    private def self.map_spans(json : String, & : Int64, Int64 -> {Int64, Int64}?) : String
      parsed = begin
        JSON.parse(json)
      rescue JSON::ParseException
        return json
      end
      spans = parsed.as_a?
      return json unless spans

      moved = [] of JSON::Any
      spans.each do |element|
        object = element.as_h?
        unless object
          moved << element
          next
        end
        from = JsonWhole.of(object["from"]?, OFFSETS)
        to = JsonWhole.of(object["to"]?, OFFSETS)
        unless from && to
          moved << element
          next
        end
        mapped = yield from.to_i64, to.to_i64
        next unless mapped
        unless mapped.all? { |offset| OFFSETS.includes?(offset) } # rule:spanreach
          moved << element
          next
        end
        # `#dup` rather than mutating what `JSON.parse` handed back, and
        # a Hash because Crystal's preserves insertion order -- the
        # rewritten column comes out with its keys in the order they went
        # in, which keeps a diff of a `.burl`'s SQL export readable.
        shifted = object.dup
        shifted["from"] = JSON::Any.new(mapped[0])
        shifted["to"] = JSON::Any.new(mapped[1])
        moved << JSON::Any.new(shifted)
      end
      moved.to_json
    end

    # How far `offset` moves. `at_boundary` is whether an insertion
    # sitting exactly on `offset` pushes it along -- true for a run's
    # `from`, false for its `to`. See the boundary rule above.
    private def self.delta(offset : Int64, insertions : Array({Int32, Int32}),
                           at_boundary : Bool) : Int64
      insertions.sum(0_i64) do |(at, size)|
        moves = at_boundary ? at <= offset : at < offset
        moves ? size : 0
      end
    end
  end
end
