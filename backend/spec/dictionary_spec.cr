require "./spec_helper"

# The personal dictionary's storage half (ADR-0022, ticket #116).
#
# What is asserted here is the part that is a *decision* rather than a
# table: that two spellings of one word are one row, that the spelling
# somebody chose first is the one kept, and that adding a word already
# there reports nothing happened -- which is what stops a right-click
# rebuilding ADR-0011's lean tail for no reason.
#
# The other half, what hunspell does with these words once they are fed
# to it, is `ui/spec/spell_spec.cr`'s: nothing in `backend/` knows a
# spellchecker exists.
describe Burl::Dictionary do
  it "keeps a word, and reports whether it kept it" do
    with_test_db do |db|
      dictionary = Burl::Dictionary.new(db.db)
      dictionary.size.should eq(0)

      dictionary.learn("ninjapanzer").should be_true
      dictionary.words.should eq(["ninjapanzer"])
      dictionary.knows?("ninjapanzer").should be_true

      # The second add changes nothing, and says so. `App` turns this
      # into "the file is dirty", so a `false` that read as `true` would
      # be a whole-file save per click on a word burl already knew.
      dictionary.learn("ninjapanzer").should be_false
      dictionary.size.should eq(1)
    end
  end

  it "treats two cases of one word as one word, keeping the first" do
    with_test_db do |db|
      dictionary = Burl::Dictionary.new(db.db)
      dictionary.learn("burl").should be_true
      # The `COLLATE NOCASE` key at work: this is the same word, and
      # `INSERT OR IGNORE` drops the incoming spelling rather than
      # replacing the stored one.
      dictionary.learn("Burl").should be_false
      dictionary.words.should eq(["burl"])
      dictionary.knows?("BURL").should be_true

      # And the other order, which is the one a person actually
      # produces: a proper noun learned at the start of a sentence, then
      # met mid-sentence. Still one row, and still the first spelling.
      dictionary.learn("Ninjapanzer").should be_true
      dictionary.learn("ninjapanzer").should be_false
      dictionary.words.should contain("Ninjapanzer")
      dictionary.size.should eq(2)
    end
  end

  it "forgets a word whatever case it is asked in" do
    with_test_db do |db|
      dictionary = Burl::Dictionary.new(db.db)
      dictionary.learn("Ninjapanzer")
      dictionary.forget("ninjapanzer").should be_true
      dictionary.knows?("Ninjapanzer").should be_false
      # Nothing to remove is not an error, for `#learn`'s reason in
      # reverse: the caller is deciding whether the file changed.
      dictionary.forget("ninjapanzer").should be_false
    end
  end

  it "refuses a word that is not one" do
    with_test_db do |db|
      dictionary = Burl::Dictionary.new(db.db)
      dictionary.learn("").should be_false
      dictionary.learn("   ").should be_false
      dictionary.size.should eq(0)

      # Surrounding space is trimmed rather than refused: it is not part
      # of the word, and a row holding `'burl '` would be fed to
      # `Hunspell_add` exactly as written, forever, matching nothing.
      dictionary.learn("  burl \n").should be_true
      dictionary.words.should eq(["burl"])
    end
  end

  it "sorts the words for a reader rather than by byte" do
    with_test_db do |db|
      dictionary = Burl::Dictionary.new(db.db)
      %w[zeta Burl apple].each { |word| dictionary.learn(word) }
      # Under BINARY every capitalised word sorts ahead of every
      # lowercase one, which is only ever surprising in a list of words.
      dictionary.words.should eq(["apple", "Burl", "zeta"])
    end
  end

  it "survives a save and a reopen, which is the whole point of the file" do
    # ADR-0010's claim, checked rather than assumed: the words are in the
    # `.burl`, so they are there the next time it is opened -- including
    # after `#save` rewrites the file and appends ADR-0011's lean tail.
    path = File.tempname("burl-dictionary", ".burl")
    begin
      db = Burl::Database.create(path)
      begin
        Burl::Dictionary.new(db.db).learn("ninjapanzer")
        db.save
      ensure
        db.close
      end

      reopened = Burl::Database.open(path)
      begin
        Burl::Dictionary.new(reopened.db).words.should eq(["ninjapanzer"])
      ensure
        reopened.close
      end
    ensure
      File.delete(path) if File.exists?(path)
    end
  end
end
