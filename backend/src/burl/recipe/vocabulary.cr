module Burl
  module Recipe
    # A verb note as the linter knows it: the note, its title, its body
    # read as a document, and its phrase (nil when its `Verb:` line does
    # not read as a pattern, so nothing can call it).
    record VerbNote, note_id : Int64, title : String, doc : Document, phrase : Phrase?

    # One call from a verb note: the note's line, and the verb note it
    # calls.
    record Call, line : Int32, callee : Int64

    # Every verb a step can name -- burl's built-ins and this notebook's
    # verb notes -- and the calls between verb notes.
    #
    # Built from plain data so a spec can make one without a database;
    # `.of` makes the real one from a `Notes`.
    class Vocabulary
      getter phrases : Array(Phrase)
      getter verb_notes : Hash(Int64, VerbNote)
      getter calls : Hash(Int64, Array(Call))
      getter resolve : Proc(WikiLinks::Ref, Int64?)

      # `verb_bodies` is each verb note as (id, title, body).
      # `places` is each verb note's parent title, which a mark naming the
      # note says it is under.
      def initialize(verb_bodies : Array({Int64, String, String}), @resolve,
                     built_ins : Array(Verbs::Spec) = Verbs::REGISTRY.map(&.verb_spec),
                     places = {} of Int64 => String)
        @verb_notes = {} of Int64 => VerbNote
        verb_bodies.each do |id, title, body|
          doc = Document.new(body.split('\n'))
          phrase = begin
            Phrase.new(doc.head_text, title, nil, Verbs::Source::Notebook, id)
          rescue Verbs::BadPattern
            nil
          end
          @verb_notes[id] = VerbNote.new(id, title, doc, phrase)
        end
        # A verb note that shadows a built-in is a lint error on its own
        # Verb: line and reads no step: every step that fits both is the
        # built-in, so one mistake is marked once, not at every call.
        builtin = built_ins.map { |spec| Phrase.built_in(spec) }
        taken = builtin.map(&.skeleton).to_set
        @phrases = @verb_notes.values.compact_map(&.phrase).reject { |p| taken.includes?(p.skeleton) } + builtin
        @calls = {} of Int64 => Array(Call)
        @verb_notes.each_value { |verb| @calls[verb.note_id] = calls_in(verb.doc) }
        @library = BurlRecipe::Vocabulary.new(verb_bodies, @resolve,
          built_ins.map { |spec| BurlRecipe::Signature.new(spec.pattern, spec.name, spec.result, BurlRecipe::Origin::BuiltIn) },
          places)
      end

      # The same verbs, as burl-recipe reads them. `Recipe.lint` reads
      # through this one (plan 430, slice RL2); the step reader above stays
      # for the completer, CALLS and the runner until they move too.
      getter library : BurlRecipe::Vocabulary

      # How many lint problems verb note `id` has as this vocabulary reads
      # it, its own calls' marks included; 0 for a note that is not a verb
      # note here. Kept, since every line that calls the note asks. A
      # re-entry while a count is open answers 1, a problem, rather than
      # recursing: it fails closed, refusing the call, as a reach that
      # cannot be read never accepts (burl-support2's second pass).
      def verb_problems(id : Int64) : Int32
        @library.verb_problems(id)
      end

      # The vocabulary of the notebook `notes` reads: every live note of
      # the recipe kind whose first line is `Verb:`. `editing` is a note
      # whose body is being edited and not yet saved, with that text: the
      # vocabulary reads it as it is now, so a verb note being typed is
      # linted against itself as typed.
      def self.of(notes : Notes, editing : {Int64, String}? = nil) : Vocabulary
        all = notes.all
        bodies = all.compact_map do |n|
          body = editing && editing[0] == n.id ? editing[1] : n.body
          {n.id, n.title, body} if n.format == FORMAT && !n.read_only? && Recipe.verb_body?(body)
        end
        titles = all.to_h { |n| {n.id, n.title} }
        places = {} of Int64 => String
        all.each { |n| n.parent_id.try { |p| titles[p]?.try { |t| places[n.id] = t } } }
        new(bodies, ->(ref : WikiLinks::Ref) { notes.resolve_ref(ref) }, places: places)
      end

      # A digest of everything a lint against `.of(notes, {except, ...})`
      # reads from the notebook, besides the edited note's own text: while
      # it is unchanged, so is that vocabulary and every lint made with it
      # (plan 430, recipe-lint perf).
      #
      # `.of` reads each recipe-kind note's id, title, format, archived
      # flag and body, and each note's parent, whose title a mark naming a
      # verb note quotes. Its resolver, which the linter follows a recipe's
      # links through, reads every row's title and stable id
      # (`Notes#resolve_ref`, views included). So the digest takes those
      # columns from every row and the body only from recipe-kind notes
      # other than `except`, whose body `.of` takes as typed.
      #
      # Read off the file, not counted at this process's write sites, so a
      # write by another process, seen after a reload, moves it as well.
      # It reads no other note's body, which is what `.of` pays for.
      def self.inputs_digest(notes : Notes, except : Int64? = nil) : String
        digest = Digest::SHA256.new
        notes.session.query(<<-SQL, FORMAT, except || -1_i64) do |rs|
          SELECT id, stable_id, title, format, archived, parent_id,
                 CASE WHEN format = :recipe AND id != :except THEN body END
          FROM notes ORDER BY id
          SQL
          rs.each do
            id = rs.read(Int64)
            stable_id = rs.read(String)
            title = rs.read(String)
            format = rs.read(String)
            archived = rs.read(Int64)
            parent = rs.read(Int64?)
            body = rs.read(String?)
            digest << "#{id}\0#{stable_id}\0#{title.bytesize}:#{title}\0#{format}\0#{archived}\0#{parent}\0"
            digest << (body ? "#{body.bytesize}:#{body}" : "-") << "\n"
          end
        end
        digest.hexfinal
      end

      # The phrases that read `tokens` best: none, one, or several equally
      # good (an ambiguous step).
      def best(tokens : Array(Token)) : Array({Phrase, Array({Verbs::Slot, Token})})
        read = @phrases.compact_map { |p| p.read(tokens).try { |slots| {p, slots} } }
        return read if read.empty?
        top = read.max_of(&.[0].literal_count)
        read.select { |entry| entry[0].literal_count == top }
      end

      # The Gherkin words a step may start with (plan 430, "Recipe header
      # and keywords"). Paul, 2026-11-28, "1 yes": they carry no meaning
      # yet, so a step reads as the words after one. Only the capitalized
      # word, as Gherkin writes it, and only with a step after it.
      KEYWORDS = %w[Given When Then And]

      # The length of `text`'s leading keyword and the space after it, when
      # a step follows; nil otherwise.
      def self.keyword_prefix(text : String) : Int32?
        m = text.match(/\A(?:#{KEYWORDS.join('|')})\s+(?=\S)/) || return nil
        m[0].size
      end

      # The tokens of the step on `text`, without a leading keyword or a
      # trailing `as name`, and that name's token when there is one. Each
      # token keeps its columns in `text`, so a mark still lands on it.
      def self.split_binding(text : String) : {Array(Token), Token?}
        tokens = Recipe.tokens(text)
        tokens = tokens[1..] if tokens.size >= 2 && tokens[0].kind.word? && KEYWORDS.includes?(tokens[0].text)
        if tokens.size >= 3 && tokens[-2].kind.word? && tokens[-2].text.downcase == "as" && tokens[-1].kind.word?
          {tokens[0...-2], tokens[-1]}
        else
          {tokens, nil}
        end
      end

      # The calls `doc` makes to verb notes, one per step that reads as
      # exactly one verb note: a recipe's, for its reach (slice 4a), as
      # well as a verb note's own.
      def calls_in(doc : Document) : Array(Call)
        doc.body_lines.compact_map do |i|
          tokens, _ = Vocabulary.split_binding(doc.text(i))
          next if tokens.empty? || Schedule.line?(tokens)
          matches = best(tokens)
          next unless matches.size == 1 && (callee = matches[0][0].note_id)
          Call.new(doc.number(i), callee)
        end
      end
    end

    def self.verb_body?(body : String) : Bool
      body.lstrip(' ').starts_with?("Verb:")
    end
  end
end
