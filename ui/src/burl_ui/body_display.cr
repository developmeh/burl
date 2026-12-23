require "burl-backend/burl"

module Burl
  module UI
    # The id half of a `[[Text::id]]` link is in the file and never on
    # screen (ticket #42, ADR-0016 part 8). This is the arithmetic that
    # makes that true: which columns of a body line are hidden, what a
    # slice of that line looks like with them gone, and how a column on
    # screen maps back to a column in the buffer.
    #
    # Raylib-free and `App`-free on the pattern `body_tokens.cr` set next
    # door, for the same concrete reason: `checks.burl-ui-spec` runs
    # `crystal spec` with no raylib-cr, no GPU and no display, and the
    # off-by-one risk here is the whole risk of the feature. It is
    # asserted directly in `ui/spec/body_display_spec.cr` rather than
    # only through a photograph of a window.
    #
    # ## The mapping rule, stated once
    #
    # **The buffer stays the coordinate system.** Every caret, every
    # `TextEditor::Pos`, every `body_offset_of`, every `rich_spans`
    # offset and every `WikiLinks` offset still counts characters of the
    # real body text, ids included. Nothing in the app gained a second
    # kind of position. What changed is only that *drawing* and
    # *pixel hit-testing* pass through here first:
    #
    #   - drawing measures and draws `#visible` instead of the raw slice;
    #   - a click measures against that same visible text and then calls
    #     `#buffer_col` to get the buffer column back.
    #
    # That containment is deliberate, and it is the alternative to
    # wrapping the *display* text: `TextEditor#move_up`/`#move_down`/
    # `#move_home`/`#move_end` wrap the buffer, and putting the drawing
    # on a different grid from the one those four use would make vertical
    # motion land the caret somewhere other than where it is drawn. The
    # cost, stated rather than hidden: a logical line carrying a bound
    # link wraps as though the 34 hidden characters were there, so it
    # breaks up to 34 columns early and the right margin goes ragged
    # around it. That is cosmetic; a caret that lands where it is not
    # drawn is not.
    #
    # ## Why the caret never sits inside a hidden run
    #
    # `#visible_col` has to answer for a column *inside* a hidden run,
    # and every answer it could give is a lie: those characters occupy
    # no pixels, so there is no column on screen to name. It clamps to
    # the run's start, which is the least-wrong of them -- but the real
    # guarantee is upstream. `App#atomic_link_at` (app_body.cr) makes a
    # **bound** link an atomic token: the caret rests only at its first
    # or last character, arrows step over it, Backspace takes it whole.
    # So the clamp above is unreachable for a caret and is only ever
    # exercised by a click, which has already been resolved to a
    # character before it gets here.
    module BodyDisplay
      # `{at, size}` -- a run of hidden characters in *line* columns.
      # `at` is where the `::` sits and `size` is `WikiLinks::Ref#id_size`
      # (34, always, for a bound link).
      alias Run = {Int32, Int32}

      # Shared by every line with nothing hidden in it, which is almost
      # every line in almost every note: `#runs` is asked once per
      # logical line per re-tokenise, and handing back one frozen empty
      # array rather than a fresh one keeps the common case free.
      NONE = [] of Run

      # The hidden runs of one body line, ascending and non-overlapping.
      #
      # Per line, and safe per line for the reason `BodyTokens` gives
      # about the same scanner: `WikiLinks` refuses to let a link span a
      # newline, so a hidden run is always wholly inside the line it was
      # found in.
      #
      # Only *bound* links contribute: `Ref#id_size` is 0 for an unbound
      # one, so this is the whole of "is there anything to hide".
      def self.runs(line : String) : Array(Run)
        found = nil.as(Array(Run)?)
        if line.includes?(Burl::WikiLinks::OPEN)
          Burl::WikiLinks.extract(line).each do |ref|
            next unless ref.bound?
            (found ||= [] of Run) << {ref.id_at, ref.id_size}
          end
        end
        # The quote of a recipe step's place, `table named "Filed::<id>"` or
        # `"h2[Costs] > table::<id>::<id>" in [[Plan]]`, hides the ids it
        # remembers as a bound link does (RL9a; Paul, REVIEW 2792 Q3; slice 3).
        if line.includes?(Burl::TableNames::SEPARATOR)
          place_ids(line).each { |run| (found ||= [] of Run) << run }
          found.try(&.sort_by!(&.[0]))
        end
        found || NONE
      end

      # The hidden ids of the places on `line`, each run from its first `::` to
      # the closing quote (`BurlRecipe::Remembered`).
      def self.place_ids(line : String) : Array(Run)
        return NONE unless line.includes?(Burl::TableNames::SEPARATOR)
        found = [] of Run
        line.scan(PLACE_IDS) { |m| found << {m.begin(1), m[1].size} }
        found
      end

      # A place's quote has `in` and its note after it, which tells it from any
      # other quote that ends in an id.
      PLACE_IDS = /"[^"]*?((?:::[0-9a-f]{32})+)"(?=\s+in\s)/i

      # A recipe's own lines, or a fence that holds steps.
      STEPS = /^\s*(?:(?:Recipe|Verb|Example|Background):|[`~]{3,}\s*recipe)/m

      # Whether `text` may have a step whose place remembers what it finds: a
      # look at the words alone, for a save that has nothing to read.
      def self.places?(text : String) : Bool
        text.matches?(STEPS) && text.matches?(/"\s+in\s/i)
      end

      # `line[from...to]` with every hidden column dropped.
      #
      # Half-open, in line columns, and clipping rather than requiring
      # containment: a soft wrap cuts a logical line into segments
      # wherever it likes, including inside a hidden run, so a segment
      # can hold any part of one.
      def self.visible(line : String, runs : Array(Run), from : Int32, to : Int32) : String
        return line[from...to] if runs.empty?
        String.build do |io|
          at = from
          runs.each do |(rat, rsize)|
            rend = rat + rsize
            next if rend <= from || rat >= to
            lo = {rat, from}.max
            io << line[at...lo] if lo > at
            past = {rend, to}.min
            at = {past, at}.max
          end
          io << line[at...to] if at < to
        end
      end

      # The whole of `line`, hidden runs dropped.
      def self.visible(line : String, runs : Array(Run)) : String
        visible(line, runs, 0, line.size)
      end

      # `text` -- any number of lines -- with every id dropped.
      #
      # For the read-only views that draw a literal rather than a parsed
      # link: a fenced code block, an inline code span, a todo.txt line.
      # Those render source text verbatim, which is exactly where an id
      # would otherwise be the one place in the app it is still on
      # screen.
      def self.strip(text : String) : String
        return text unless text.includes?(Burl::WikiLinks::OPEN)
        text.split('\n').join('\n') { |line| visible(line, runs(line)) }
      end

      # Buffer column -> the column it is drawn at.
      #
      # A column *inside* a hidden run clamps to that run's start; see
      # the class comment for why that answer is unreachable for a caret
      # and harmless for anything else.
      def self.visible_col(runs : Array(Run), col : Int32) : Int32
        return col if runs.empty?
        out = col
        runs.each do |(at, size)|
          break if col <= at
          out -= {col - at, size}.min
        end
        out
      end

      # The drawn column of the `!` in front of every embed on `line`
      # (`![[Title::<line id>]]`, plan note 188), given `line`'s hidden
      # runs.
      #
      # Needed because the source view tokenises the *drawn* text, where
      # the id is gone and `![[Title|label]]` reads as an unbound link --
      # which `WikiLinks` deliberately does not widen over its `!`. Only
      # the buffer line still says it is an embed, so the question is
      # asked of it and answered in drawn columns (frame T3 colours the
      # `!` as part of the link).
      def self.embed_bangs(line : String, runs : Array(Run)) : Array(Int32)
        return [] of Int32 unless line.includes?("![[")
        Burl::WikiLinks.extract(line).compact_map do |ref|
          visible_col(runs, ref.start) if ref.transclude
        end
      end

      # Drawn column -> the buffer column it names.
      #
      # The inverse of `#visible_col` everywhere that has an inverse. At
      # the one column that does not -- the boundary where a hidden run
      # was collapsed away, which is both `at` and `at + size` in buffer
      # terms -- this answers `at + size`: the column names *the
      # character drawn there*, and that character is the one after the
      # run, never the `:` that starts it.
      def self.buffer_col(runs : Array(Run), col : Int32) : Int32
        return col if runs.empty?
        out = col
        runs.each do |(at, size)|
          break if out < at
          out += size
        end
        out
      end
    end
  end
end
