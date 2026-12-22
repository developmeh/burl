module BurlRecipe
  # A name a step sets and nothing reads (Paul, 2026-12-21: "linter should
  # probably point out unused bindings and fix to this"; the rules are at
  # the foot of note 2883). It is a gray note, since the recipe runs as
  # well with it. Its fix changes words, so only the fix button on its own
  # row makes it, and never "fix N" (`Recipe.fixed`).
  module Unused
    # The names of `step` that `places` never reads and that an example
    # does not say either, in order.
    def self.names(step : Step, places : Array(Names::Place), block : Block, said : Set(String)) : Array(Token)
      step.names.select do |name|
        next false if said.includes?(name.text)
        own = places.select { |place| {place.name, place.block, place.bound} == {name.text, block.line, step.line} }
        own.any?(&.binds) && own.all?(&.binds)
      end
    end

    # `raw`, a step's line, without its unused names. One of several
    # becomes `_`, which keeps the others' places in the list, but a task's
    # parts go by name, so there it is left out. When no name is left the
    # `as` goes too.
    def self.without(raw : String, step : Step, unused : Array(Token), parts : Bool) : String
      before = raw[0...step.names[0].start]
      after = raw[step.names[-1].stop..]
      kept = step.names.compact_map do |name|
        next name.text unless unused.includes?(name)
        parts ? nil : NOTHING
      end
      return before.rstrip.rchop("as").rstrip + after if kept.all?(NOTHING)
      before + kept.join(" and ") + after
    end

    # Every word the examples of a note say: one that names a value counts
    # as a use of it.
    def self.said(blocks : Array(Block), & : Int32 -> String) : Set(String)
      words = Set(String).new
      blocks.each_with_index do |block, k|
        next unless block.kind.example? || block.kind.background?
        last = blocks[k + 1]?.try { |after| after.line - 1 } || block.lines.last?.try(&.line) || block.line
        (block.line + 1..last).each { |line| (yield line).scan(/[A-Za-z_][A-Za-z0-9_]*/) { |word| words << word[0] } }
      end
      words
    end

    # The line of the last step above the caret's line `caret`, when no step
    # stands below the caret in its block: what is being written there may
    # still use that step's names, so its note waits. Nil otherwise.
    def self.waiting(parsed : NoteModule, caret : Int32) : Int32?
      block = parsed.blocks.reverse_each.find(&.line.<= caret) || return nil
      steps = block.lines.compact_map(&.as?(Step)).map(&.line)
      return nil if steps.any?(&.> caret)
      steps.select(&.< caret).max?
    end
  end

  class Linter
    # One note for each unused name. A line with a problem gets none: its
    # own mark comes first. A click on any note of a line fixes the line.
    private def unused_names : Nil
      stuck = @problems.reject(&.info).map(&.line).to_set
      said = Unused.said(@parsed.blocks) { |line| raw(line) }
      places = name_places
      @parsed.blocks.each do |block|
        next if block.kind.example? || block.kind.background?
        # Its lines as a local: ameba reads `.lines.each` as String#lines.
        written = block.lines
        written.each do |line|
          step = line.as?(Step) || next
          next if step.names.empty? || stuck.includes?(step.line)
          unused = Unused.names(step, places, block, said)
          next if unused.empty?
          parts = @reads.find(&.line.== step.line).try(&.signature.name) == TaskSets::DESTRUCTURE_TASK
          fix = Edit.new(step.line, [Unused.without(raw(step.line), step, unused, parts)])
          unused.each do |name|
            @problems << Problem.new(step.line, name.start, name.stop, "#{name.text} is never used", info: true, fix: fix)
          end
        end
      end
    end
  end
end
