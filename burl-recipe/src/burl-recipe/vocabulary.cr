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

    # Verb note `id`'s text as the vocabulary read it, or nil for a note
    # that is not a verb note here. A run plans a call from it.
    def body(id : Int64) : String?
      @bodies[id]?
    end

    # `verb_bodies` is each verb note's id, title and body; `resolve` turns
    # a link into the note it names; `built_ins` is burl's own steps, as
    # the host lists them.
    def initialize(verb_bodies : Array({Int64, String, String}), @resolve, built_ins : Array(Signature),
                   @places = {} of Int64 => String, @archived = Set(Int64).new)
      # The steps that read tasks are the language's own, so every host has
      # them (plan 430, RL5).
      built_ins += TaskSets.signatures.reject { |s| built_ins.any?(&.name.== s.name) }
      @verb_notes = {} of Int64 => VerbNote
      @bodies = {} of Int64 => String
      verb_bodies.each do |id, title, body|
        @bodies[id] = body
        parsed = Parser.note(body)
        @verb_notes[id] = VerbNote.new(id, title, parsed, Vocabulary.public_clauses(parsed, title, id))
      end
      taken = built_ins.map(&.skeleton).to_set
      notebook = @verb_notes.values.flat_map(&.clauses).reject { |s| taken.includes?(s.skeleton) }
      @signatures = notebook + built_ins
      @calls = {} of Int64 => Array(Call)
      @verb_notes.each_value { |verb| @calls[verb.note_id] = calls_in(verb.parsed) }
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
      most = read.max_of(&.[0].literal_count)
      read.select { |entry| entry[0].literal_count == most }
    end

    # Every step of a verb note that reads as exactly one verb note. A
    # schedule line calls nothing; neither does an example's.
    def calls_in(parsed : NoteModule) : Array(Call)
      parsed.blocks.reject { |b| b.kind.example? || b.kind.background? }.flat_map do |block|
        block.lines.compact_map do |line|
          step = line.as?(Step) || next
          next if step.tokens.empty? || Vocabulary.schedule_step?(step.tokens)
          matches = best(step.values)
          next unless matches.size == 1 && (callee = matches[0][0].note_id)
          Call.new(step.line, callee)
        end
      end
    end

    # A step that is a schedule line where none belongs: `Schedule: ...`
    # or `Skip if missed` outside a recipe's meta lines.
    def self.schedule_step?(tokens : Array(Token)) : Bool
      tokens[0].text == "Schedule:" || tokens.map(&.text.downcase) == %w[skip if missed]
    end

    def self.verb_body?(body : String) : Bool
      body.lstrip(' ').starts_with?("Verb:")
    end
  end
end
