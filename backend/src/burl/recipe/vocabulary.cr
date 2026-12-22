module Burl
  module Recipe
    # Every verb a step can name -- burl's built-ins and this notebook's
    # verb notes -- read by burl-recipe (plan 430; the backend's own step
    # reader is gone since RL3d). This is the notebook's side of it: which
    # notes are verb notes, how a link resolves, and when the reading must
    # be made again.
    #
    # Built from plain data so a spec can make one without a database;
    # `.of` makes the real one from a `Notes`.
    class Vocabulary
      getter resolve : Proc(WikiLinks::Ref, Int64?)

      # The same verbs, as burl-recipe reads them: the linter, CALLS, the
      # completer, the runner and acceptance all read through it.
      getter library : BurlRecipe::Vocabulary

      # The notebook it was read from, when it was (`.of`): the lint reads
      # the tables a step names through it (RL9a, `TableRefs.marks`). A
      # vocabulary built from plain data has none, and reads no table.
      getter notes : Notes? = nil

      # `verb_bodies` is each verb note as (id, title, body).
      # `places` is each verb note's parent title, which a mark naming the
      # note says it is under. `archived` is every archived note's id, which
      # a condition naming one is marked with (REVIEW 2192 item 2).
      def initialize(verb_bodies : Array({Int64, String, String}), @resolve,
                     built_ins : Array(Verbs::Spec) = Verbs::REGISTRY.map(&.verb_spec),
                     places = {} of Int64 => String, archived = Set(Int64).new, formats = {} of Int64 => String)
        @library = BurlRecipe::Vocabulary.new(verb_bodies, @resolve, Vocabulary.signatures(built_ins), places, archived, formats)
      end

      # Each built-in a recipe can name, as a clause. A verb that goes through
      # a list is left out: a recipe reaches it through burl's own verb text
      # (`BurlRecipe::Stdlib`, plan 430 RL8 unit 4b1), which every vocabulary
      # carries.
      def self.signatures(built_ins : Array(Verbs::Spec)) : Array(BurlRecipe::Signature)
        built_ins.select(&.recipe).map do |spec|
          BurlRecipe::Signature.new(spec.pattern, spec.name, spec.result, BurlRecipe::Origin::BuiltIn, shapes: spec.shapes)
        end
      end

      # Each verb note, by id: its title, its parsed text and its clauses.
      def verb_notes : Hash(Int64, BurlRecipe::VerbNote)
        @library.verb_notes
      end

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
      # linted against itself as typed. `all` is every note, when the caller
      # has read them and means to use those texts, and `resolve` its own
      # reader of links (`DueRead`).
      def self.of(notes : Notes, editing : {Int64, String}? = nil, all : Array(Note) = notes.all,
                  resolve : Proc(WikiLinks::Ref, Int64?) = ->(ref : WikiLinks::Ref) { notes.resolve_ref(ref) }) : Vocabulary
        bodies = all.compact_map do |n|
          body = editing && editing[0] == n.id ? editing[1] : n.body
          {n.id, n.title, body} if n.format == FORMAT && !n.read_only? && Recipe.verb_body?(body)
        end
        titles = all.to_h { |n| {n.id, n.title} }
        places = {} of Int64 => String
        all.each { |n| n.parent_id.try { |p| titles[p]?.try { |t| places[n.id] = t } } }
        archived = all.select(&.archived?).map(&.id).to_set
        vocabulary = new(bodies, resolve, places: places, archived: archived,
          formats: all.to_h { |n| {n.id, n.format} })
        vocabulary.read_from(notes)
        vocabulary
      end

      protected def read_from(@notes : Notes) : Nil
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
      # other than `except`, whose body `.of` takes as typed. A step's table
      # name is looked up in a markdown note's headings (`TableRefs.marks`, `NoteMarks`),
      # so each markdown note's `updated_at` is taken too, not its body.
      # A path in quotes takes the first of two notes with one title
      # (`NoteMarks`), so each note's place among its siblings is taken.
      #
      # Read off the file, not counted at this process's write sites, so a
      # write by another process, seen after a reload, moves it as well.
      # It reads no other note's body, which is what `.of` pays for.
      def self.inputs_digest(notes : Notes, except : Int64? = nil) : String
        digest = Digest::SHA256.new
        notes.session.query(<<-SQL, FORMAT, except || -1_i64) do |rs|
          SELECT id, stable_id, title, format, archived, parent_id, sort_key,
                 CASE WHEN format = :recipe AND id != :except THEN body
                      WHEN format = 'markdown' AND id != :except THEN updated_at END
          FROM notes ORDER BY id
          SQL
          rs.each do
            id = rs.read(Int64)
            stable_id = rs.read(String)
            title = rs.read(String)
            format = rs.read(String)
            archived = rs.read(Int64)
            parent = rs.read(Int64?)
            place = rs.read(String)
            body = rs.read(String?)
            digest << "#{id}\0#{stable_id}\0#{title.bytesize}:#{title}\0#{format}\0#{archived}\0#{parent}\0#{place}\0"
            digest << (body ? "#{body.bytesize}:#{body}" : "-") << "\n"
          end
        end
        digest.hexfinal
      end
    end

    def self.verb_body?(body : String) : Bool
      body.lstrip(' ').starts_with?("Verb:")
    end
  end
end
