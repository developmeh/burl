module BurlRecipe
  # A verb note: a recipe-format note whose first block is `Verb:`. Its
  # public clauses are that block and every later `Verb:` block with the
  # same words (ADR-0064, ruling 3); any other later block is private to it.
  record VerbNote, note_id : Int64, title : String, parsed : NoteModule, clauses : Array(Signature)

  # A step in a verb note that calls another verb note, at that step's line.
  record Call, line : Int32, callee : Int64

  # Every verb a step in this notebook can call that is not private to one
  # note: each verb note's clauses, then burl's own steps. A verb note whose
  # words read as a built-in's is left out here, and its own lint says why.
  class Vocabulary
    getter signatures : Array(Signature)
    getter verb_notes : Hash(Int64, VerbNote)
    getter calls : Hash(Int64, Array(Call))
    getter resolve : Proc(BurlMd::WikiLinks::Ref, Int64?)

    # Where each verb note sits, as its parent's title, for a mark that
    # names it. A verb note at the top level has none.
    getter places : Hash(Int64, String)

    # Every archived note's id. A condition that names one is marked, in
    # gray, while its recipe still runs (REVIEW 2192 item 2).
    getter archived : Set(Int64)

    # Each note's format, by id: what a query in a step can ask of it. A note
    # not here has one only the run knows.
    getter formats : Hash(Int64, String)

    # Verb note `id`'s text as the vocabulary read it, or nil for a note
    # that is not a verb note here. A run plans a call from it.
    def body(id : Int64) : String?
      @bodies[id]?
    end

    # `verb_bodies` is each verb note's id, title and body; `resolve` turns
    # a link into the note it names; `built_ins` is burl's own steps, as
    # the host lists them.
    def initialize(verb_bodies : Array({Int64, String, String}), @resolve, built_ins : Array(Signature),
                   @places = {} of Int64 => String, @archived = Set(Int64).new,
                   @formats = {} of Int64 => String)
      # The steps that read tasks are the language's own, so every host has
      # them (plan 430, RL5).
      named = built_ins.map(&.name).to_set
      built_ins += TaskSets.signatures.reject { |s| named.includes?(s.name) }
      @verb_notes = {} of Int64 => VerbNote
      @bodies = {} of Int64 => String
      # burl's own verbs come first, under their reserved ids (RL8 unit 4b1,
      # `Stdlib`): every notebook has them, read-only.
      (Stdlib::VERBS + verb_bodies).each do |id, title, body|
        @bodies[id] = body
        parsed = Parser.note(body)
        @verb_notes[id] = VerbNote.new(id, title, parsed, Vocabulary.public_clauses(parsed, title, id))
      end
      taken = built_ins.map(&.skeleton).to_set
      # burl's own verbs' words are taken as a built-in's are.
      taken.concat(@verb_notes.values.select { |verb| Stdlib.own?(verb.note_id) }.flat_map(&.clauses).map(&.skeleton))
      # burl's own clauses share a built-in's words on purpose: `Move {t:
      # tasks}` goes on with `Move {t: task}`, the host's step for one task.
      notebook = @verb_notes.values.flat_map(&.clauses).reject do |s|
        !s.burl_own? && (taken.includes?(s.skeleton) || built_ins.any?(&.words_taken_by?(s)))
      end
      @signatures = notebook + built_ins
      @calls = {} of Int64 => Array(Call)
      @verb_notes.each_value { |verb| @calls[verb.note_id] = calls_in(verb.parsed, verb.note_id) }
    end

    # A verb note's public clauses: its first block, and each later `Verb:`
    # block whose words read the same. A block whose pattern does not read
    # is no clause; its own lint says why.
    def self.public_clauses(parsed : NoteModule, title : String, id : Int64) : Array(Signature)
      export = parsed.export
      return [] of Signature unless export && export.kind.verb?
      first = signature(export, title, Origin::Notebook, id) || return [] of Signature
      later = parsed.blocks[1..].select(&.kind.verb?).compact_map { |b| signature(b, title, Origin::Notebook, id) }
      [first] + later.select { |s| s.skeleton == first.skeleton }
    end

    # The private verbs of a module: every `Verb:` block that is not one of
    # its public clauses (ADR-0064, section 1).
    def self.private_clauses(parsed : NoteModule, title : String, id : Int64?) : Array(Signature)
      export = parsed.export
      blocks = parsed.blocks.select(&.kind.verb?)
      sigs = blocks.compact_map { |b| signature(b, title, Origin::Local, id) }
      return sigs unless export && export.kind.verb?
      first = signature(export, title, Origin::Local, id) || return sigs[1..]? || [] of Signature
      sigs.reject { |s| s.skeleton == first.skeleton }
    end

    def self.signature(block : Block, title : String, origin : Origin, id : Int64?) : Signature?
      Signature.new(block.head, title, nil, origin, id, block.line)
    rescue BadPattern
      nil
    end

    # The readings of `tokens` with the most literal words, as each pattern
    # reads them. A note's own private verbs are tried first, and when one
    # reads the step only they are kept: a local name shadows a public one.
    def best(tokens : Array(Token), locals = [] of Signature) : Array({Signature, Array({Slot, Token})})
      local = top(locals, tokens)
      return local unless local.empty?
      top(@signatures, tokens)
    end

    private def top(signatures : Array(Signature), tokens : Array(Token)) : Array({Signature, Array({Slot, Token})})
      read = signatures.compact_map { |s| s.read(tokens).try { |slots| {s, slots} } }
      return read if read.empty?
      most = read.max_of { |entry| entry[0].matched_literals(tokens) }
      read.select { |entry| entry[0].matched_literals(tokens) == most }
    end

    # Every step of a verb note that reads as one verb note, whichever of
    # its clauses: a step reads as several clauses of one verb until its
    # values' kinds are known, and it calls that note either way, so a
    # call to a verb with several clauses is an edge too (RL8). A call to
    # the verb note itself (`own`) is left out: a verb's clauses calling
    # one another, and the call on the rest of a list, are checked clause
    # by clause in the note's own lint (`Linter#self_calls`), when the
    # verb goes through lists (one of its clauses takes a list); any other
    # verb calling itself is an edge, and a cycle. A schedule line calls
    # nothing; neither does an example's.
    def calls_in(parsed : NoteModule, own : Int64? = nil) : Array(Call)
      lists = Vocabulary.list_skeletons(parsed)
      parsed.blocks.reject { |b| b.kind.example? || b.kind.background? }.flat_map do |block|
        block.lines.compact_map do |line|
          step = line.as?(Step) || next
          next if step.tokens.empty? || Vocabulary.schedule_step?(step.tokens)
          matches = best(step.values)
          callees = matches.compact_map(&.[0].note_id).uniq!
          next unless callees.size == 1 && (callee = callees[0])
          next if callee == own && lists.includes?(matches[0][0].skeleton)
          Call.new(step.line, callee)
        end
      end
    end

    # A step that is a schedule line where none belongs: `Schedule: ...`,
    # `Trigger: ...`
    # or `Skip if missed` outside a recipe's meta lines.
    def self.schedule_step?(tokens : Array(Token)) : Bool
      tokens[0].text == "Schedule:" || tokens[0].text == Trigger::WORD ||
        tokens.map(&.text.downcase) == %w[skip if missed]
    end

    def self.verb_body?(body : String) : Bool
      body.lstrip(' ').starts_with?("Verb:")
    end
  end
end

module BurlRecipe
  class Vocabulary
    # The words of every verb in `parsed` that has a clause for a list.
    def self.list_skeletons(parsed : NoteModule) : Set(String)
      parsed.blocks.select(&.kind.verb?).compact_map do |block|
        sig = signature(block, "", Origin::Local, nil) || next
        sig.slots.any? { |s| s.kind.set? && !s.empty } ? sig.skeleton : nil
      end.to_set
    end
  end
end
