module BurlRecipe
  # A step that reads as exactly one verb or clause: its note line, that
  # signature, the columns of the step's own words (VERBLINKS), the line
  # of the block it sits in, each slot with the value filling it, the
  # names it binds, and whether it ends in `or skip`. The runner plans
  # from these, so it runs the clause the linter chose.
  record StepRead, line : Int32, signature : Signature, words : Array({Int32, Int32}),
    block : Int32 = 0, slots : Array({Slot, Token}) = [] of {Slot, Token}, names : Array(Token) = [] of Token,
    skip : Bool = false,
    tokens : Array(Token) = [] of Token

  # What a recipe or verb calls, each once, in the order its steps first
  # do: verb notes by id, then the note's own verbs, then built-ins
  # (CALLS, review item A; REVIEW 2114 item 1).
  record CallList, verbs : Array(Int64), built_ins : Array(Signature), locals : Array(Signature) = [] of Signature

  module Calls
    # The steps of a recipe note's body, or of one fence's lines (whose
    # first line is note line `first`), that read as one verb or clause,
    # as the linter reads them.
    def self.step_reads(text : String, vocabulary : Vocabulary, note_id : Int64? = nil,
                        fence = false, first = 1) : Array(StepRead)
      linter = Linter.new(text, vocabulary, Graph.new(vocabulary), note_id, fence, first)
      linter.run
      linter.reads
    end

    # A line's verb words joined into runs, so `Archive both` is one
    # underline and not two: neighboring words with only spaces between
    # them join.
    def self.word_runs(line : String, words : Array({Int32, Int32})) : Array({Int32, Int32})
      runs = [] of {Int32, Int32}
      words.each do |(start, stop)|
        last = runs.last?
        if last && line[last[1]...start].blank?
          runs[-1] = {last[0], stop}
        else
          runs << {start, stop}
        end
      end
      runs
    end

    # The verb notes, the note's own verbs and the built-ins `reads` call,
    # each once, in first-call order. A call to the note's own verb stays in
    # the note (ADR-0064, section 1), and CALLS lists it as "(this note)"
    # (Paul, REVIEW 2114 item 1).
    def self.call_list(reads : Array(StepRead)) : CallList
      verbs = [] of Int64
      built_ins = [] of Signature
      locals = [] of Signature
      reads.each do |read|
        sig = read.signature
        if sig.origin.local?
          locals << sig if locals.none? { |l| l.line == sig.line }
          next
        end
        # burl's own verbs are no note to open: CALLS lists them as built-ins
        # (frame rl8-17, "= Move (built-in)").
        if (id = sig.note_id) && !sig.burl_own?
          verbs << id unless verbs.includes?(id)
        elsif built_ins.none? { |b| b.name == sig.name }
          built_ins << sig
        end
      end
      CallList.new(verbs, built_ins, locals)
    end
  end
end
