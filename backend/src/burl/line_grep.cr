require "./blocks"

module Burl
  # Grep over a note's lines (plan 409 slice 3): which lines match, and
  # which of them -- with their context -- one page of an answer carries.
  # `burl_note_grep` (`mcp/tools/reads.cr`) is the caller; this holds no
  # protocol, so the paging rule can be read and changed in one place.
  module LineGrep
    # How long one grep may spend matching, across all its lines (burl-ff
    # measured, burl-fb ruled). PCRE2's own match limit bounds ONE line --
    # `(a+)+$` on 22 a's took 74 ms and passed under it -- so 500 such
    # lines held the server for 36 s with no error.
    #
    # **What an agent waits is this plus one line, not this.** The
    # deadline is checked between lines, so a line begun just inside it
    # runs to its end. That line is bounded by PCRE2's match limit, a
    # count of steps rather than a time: the slowest line measured that
    # completes under it (22 a's and a `!` against `(a+)+$`) took
    # 104-110 ms at load 6, and the refusal came at 2,035 ms. So about
    # 2.1 s here, more on a busier machine, as the step count costs more.
    BUDGET = 2.seconds

    # A grep stopped for its cost: the budget ran out, or one line hit the
    # regex engine's match limit. The message says which.
    class TooExpensive < Exception
    end

    # The test a line is put to.
    #
    # **Plain text unless `regex` is true.** The commonest search on a
    # todo.txt note is a project, `+burl`, and as a regex that is a
    # quantifier with nothing to repeat. A regex that does not compile
    # raises `ArgumentError` with the compiler's reason, for the caller to
    # refuse by -- never matched as text instead.
    #
    # Case is ignored the regex engine's way in both: plain text that
    # ignores case is the escaped text as a regex, so the two cannot fold
    # differently. `String#downcase` and PCRE2 disagreed on final sigma
    # (burl-ff: "ς" found "ΣΙΣΥΦΟΣ" only as a regex).
    def self.matcher(pattern : String, regex : Bool, exact_case : Bool) : String -> Bool
      return ->(text : String) { text.includes?(pattern) } if exact_case && !regex
      source = regex ? pattern : Regex.escape(pattern)
      compiled = Regex.new(source, exact_case ? Regex::Options::None : Regex::Options::IGNORE_CASE)
      ->(text : String) { compiled.matches?(text) }
    end

    # The lines from `start` on that pass `matcher`, or `TooExpensive`
    # when finding them costs more than `budget`.
    def self.matching(blocks : Array(Blocks::Block), start : Int32, matcher : String -> Bool,
                      budget : Time::Span = BUDGET) : Array(Int32)
      deadline = Time.instant + budget
      (start...blocks.size).select do |i|
        if Time.instant > deadline
          raise TooExpensive.new("matching ran past #{budget.total_seconds.to_i}s with #{blocks.size - i} of #{blocks.size - start} lines still to search")
        end
        begin
          matcher.call(blocks[i].text)
        rescue ex : Regex::Error
          raise TooExpensive.new("line #{i} hit the regex engine's limit (#{ex.message})")
        end
      end
    end

    # The hunks of one page, as inclusive line ranges, and the id of the
    # line the page ends on when there is more (nil when there is not).
    # `budget` is the page's size in characters, `MCP::Tools`'
    # `MAX_PAGE_CHARS`.
    #
    # **A page may end inside a hunk, and only just before a match.**
    # Whole hunks alone was the first version, and every line matching
    # with context 1 made one hunk of the whole note -- a page of 150K,
    # #511's refused answer, behind a cursor that promised paging (the
    # paging example's own premise caught it). So a hunk is cut into
    # segments at each of its matches after the first, and a page takes
    # whole segments. Resuming after a segment starts at the next match,
    # whose leading context the page before already sent, so the lines
    # come out once each and in order. At least one segment always, for
    # `burl_note_read`'s reason: an empty page with a cursor loops for ever.
    def self.page(blocks : Array(Blocks::Block), start : Int32, matches : Array(Int32),
                  context : Int32, budget : Int32) : {Array({Int32, Int32}), String?}
      segments = segments(hunks(blocks.size, start, matches, context), matches)
      taken = [] of {Int32, Int32}
      chars = 0
      segments.each do |(from, to)|
        cost = (from..to).sum { |i| blocks[i].text.size + blocks[i].stable_id.size + 40 }
        break if !taken.empty? && chars + cost > budget
        taken << {from, to}
        chars += cost
      end
      next_id = taken.size < segments.size ? blocks[taken.last[1]].stable_id : nil
      # Back into hunks: segments of one hunk are adjacent, and two hunks
      # never are.
      {join(taken), next_id}
    end

    # Matches with their context, joined where they touch or overlap, as
    # grep's are. Context never reaches above `start`: those lines were
    # the page before's.
    private def self.hunks(size : Int32, start : Int32, matches : Array(Int32), context : Int32) : Array({Int32, Int32})
      join(matches.map { |line| { {line - context, start}.max, {line + context, size - 1}.min } })
    end

    # Ranges in order, each joined to the one before when it overlaps or
    # touches it. One rule for both callers: a match's context joins the
    # hunk it reaches, and segments of one hunk are adjacent while two
    # hunks never are, so joining segments rebuilds exactly their hunks.
    private def self.join(ranges : Array({Int32, Int32})) : Array({Int32, Int32})
      joined = [] of {Int32, Int32}
      ranges.each do |(from, to)|
        if (last = joined.last?) && from <= last[1] + 1
          joined[-1] = {last[0], to}
        else
          joined << {from, to}
        end
      end
      joined
    end

    # Each hunk cut just before every match in it after its first.
    private def self.segments(hunks : Array({Int32, Int32}), matches : Array(Int32)) : Array({Int32, Int32})
      hunks.flat_map do |(from, to)|
        cuts = matches.select { |line| from <= line <= to }[1..]
        ([from] + cuts).zip(cuts.map { |line| line - 1 } + [to])
      end
    end
  end
end
