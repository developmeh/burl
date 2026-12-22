require "./spec_helper"
require "../src/burl_ui/spell"
require "../src/burl_ui/body_tokens"

# What is asserted here is almost entirely `Spell.words` — which spans of
# a line are prose worth checking — and almost nothing about hunspell.
#
# That split is the point of ADR-0022. Whether `teh` is a word is
# hunspell's problem and it has a test suite; whether a squiggle appears
# under `body_tokens.cr` or `https://example.com` is ours, and it is the
# thing that decides whether people leave spellcheck switched on. The
# handful of `Checker` examples below are a binding smoke test, skipped
# when no dictionary is compiled in so that a bare `crystal build`
# outside nix still runs the suite.

private alias Spell = Burl::UI::Spell

# Tokens as the editing view really produces them, rather than
# hand-built ones: a fixture that agrees with the tokenizer by
# construction cannot drift from it, and the token *kinds* are the whole
# input to the skipping rule.
private def tokens_for(line : String) : Array(Spell::Token)
  Burl::UI::BodyTokens.for_lines([line]).first
end

private def words_of(line : String) : Array(String)
  Spell.words(line, tokens_for(line)).map(&.text)
end

describe Burl::UI::Spell do
  describe ".words" do
    it "returns the prose words of a plain line, with their columns" do
      words = Spell.words("the quick brown fox")
      words.map(&.text).should eq ["the", "quick", "brown", "fox"]
      words.map(&.start_col).should eq [0, 4, 10, 16]
      words.map(&.end_col).should eq [3, 9, 15, 19]
    end

    it "keeps prose inside a heading, markers and all" do
      # The heading token covers the whole line including `##`, and
      # skipping it would mean a title is the one place a typo is
      # invisible. `#` is not a letter, so the marker drops out of the
      # word split on its own.
      words_of("## Teh heading").should eq ["Teh", "heading"]
    end

    it "keeps prose inside emphasis" do
      words_of("a *bold* claim").should eq ["bold", "claim"]
    end

    it "skips an inline code span" do
      words_of("call `nonword` twice").should eq ["call", "twice"]
    end

    it "skips a fenced code block's contents" do
      lines = ["```", "def nonword", "```"]
      per_line = Burl::UI::BodyTokens.for_lines(lines)
      lines.zip(per_line).flat_map { |line, tokens| Spell.words(line, tokens).map(&.text) }
        .should eq [] of String
    end

    it "skips a recipe fence's steps, as it does a recipe note" do
      lines = ["```recipe", "Tasks of [[Inbox]] with status \"open\" as late", "```"]
      per_line = Burl::UI::BodyTokens.for_lines(lines)
      lines.zip(per_line).flat_map { |line, tokens| Spell.words(line, tokens).map(&.text) }
        .should eq [] of String
    end

    it "skips a wikilink, whose target is a note title and not a sentence" do
      words_of("see [[Teh Note]] for more").should eq ["see", "for", "more"]
    end

    it "skips anything with a digit, an underscore, a slash, an at or a plus" do
      words_of("v1.3.0 body_tokens a/b me@example.com +project").should eq [] of String
    end

    it "skips a URL whole rather than splitting it into real words" do
      # The two-stage split is what makes this work: going straight to
      # letters yields `https`, `example` and `com`, none of which is
      # misspelled and none of which should be a word at all.
      words_of("read https://example.com/x today").should eq ["read", "today"]
    end

    it "keeps an internal apostrophe and drops a trailing one" do
      words_of("don't touch the dogs' bowls").should eq ["don't", "touch", "the", "dogs", "bowls"]
    end

    it "splits on a hyphen" do
      words_of("a well-known case").should eq ["well", "known", "case"]
    end

    it "skips acronyms and camel case" do
      words_of("the ADR says BodyMemo and SQLite").should eq ["the", "says", "and"]
    end

    it "skips single letters" do
      words_of("a b sentence").should eq ["sentence"]
    end

    it "handles an empty line and a line of punctuation" do
      Spell.words("").should be_empty
      words_of("--- ... ***").should eq [] of String
    end

    it "counts columns in characters, not bytes" do
      # A multi-byte character before the word: byte offsets would put
      # the squiggle a column late and stay wrong until somebody wrote
      # an accent, which is exactly when nobody is looking.
      word = Spell.words("café teh").last
      word.text.should eq "teh"
      word.start_col.should eq 5
      word.end_col.should eq 8
    end
  end

  describe Burl::UI::Spell::Checker do
    it "agrees with hunspell about affixes, and suggests" do
      checker = Spell::Checker.open
      # No dictionary baked in (a bare `crystal build` outside nix) is a
      # legitimate configuration, and `.open` answers nil for it rather
      # than raising. Nothing else here can run without one.
      next unless checker

      begin
        checker.ok?("recompiling").should be_true
        checker.ok?("note's").should be_true
        checker.ok?("teh").should be_false
        checker.suggest("teh").should contain "the"

        # Pinned deliberately: the affixes are **per entry**, not per
        # rule. `burl` is in the dictionary and `burl's` is not, because
        # its entry (`burl/DS`) carries no possessive flag; `note's`
        # passes only because the word list spells it as an entry of its
        # own. Anyone who reads "hunspell handles possessives" into the
        # line above should see this one immediately underneath it.
        checker.ok?("burl").should be_true
        checker.ok?("burl's").should be_false

        checker.ok?("zzzqqq").should be_false
        checker.learn("zzzqqq")
        checker.ok?("zzzqqq").should be_true
        checker.ok?("Zzzqqq").should be_true
      ensure
        checker.close
      end
    end

    # A learned word takes a regular noun's endings, -s and -'s, copied
    # from `Spell::MODEL_WORD`'s entry (#251). The -ed, -ing and -ly lines
    # are the other half: a model whose flags also made verbs of every
    # learned word would pass the first lines and fail those.
    it "gives a learned word a plural and a possessive, and nothing else" do
      checker = Spell::Checker.open
      next unless checker

      begin
        checker.ok?("zzzqqqs").should be_false
        checker.ok?("zzzqqq's").should be_false
        checker.learn("zzzqqq")
        checker.ok?("zzzqqqs").should be_true
        checker.ok?("zzzqqq's").should be_true
        checker.ok?("Zzzqqq's").should be_true
        checker.ok?("zzzqqqed").should be_false
        checker.ok?("zzzqqqing").should be_false
        checker.ok?("zzzqqqly").should be_false

        # The case reported. The shipped `burl/DS` already gives `burls`,
        # and `Burl/M` gives only the capitalised possessive, so `burl's`
        # is the ending that learning the word adds.
        checker.ok?("burls").should be_true
        checker.ok?("burl's").should be_false
        checker.learn("burl")
        checker.ok?("burl's").should be_true

        # A capitalised word's lowercase twin gets the endings too.
        checker.learn("Yyywww")
        checker.ok?("yyywww's").should be_true
        checker.ok?("Yyywwws").should be_true
      ensure
        checker.close
      end
    end

    # The shipped affix file with a one-word list that lacks the model:
    # what a `BURL_UI_DICT_PATH` pointing at another language looks like
    # to `#learn`. `Hunspell_add_with_affix` adds nothing there, so the
    # word must still be learned, without endings.
    it "still learns a word when the dictionary has no model word" do
      next unless base = Spell.default_path
      with_test_dir do |dir|
        File.copy("#{base}.aff", File.join(dir, "xx.aff"))
        File.write(File.join(dir, "xx.dic"), "1\ncat/SM\n")
        checker = Spell::Checker.open(File.join(dir, "xx")).not_nil!
        begin
          checker.ok?(Spell::MODEL_WORD).should be_false
          checker.learn("zzzqqq")
          checker.ok?("zzzqqq").should be_true
          checker.ok?("zzzqqqs").should be_false
        ensure
          checker.close
        end
      end
    end

    it "learns a capitalised word in both cases, which hunspell alone does not" do
      checker = Spell::Checker.open
      next unless checker

      begin
        # The measurement #116's case decision rests on, kept as an
        # example so it stays a measurement. hunspell's capitalisation
        # rule runs one way only: a lowercase entry covers the
        # capitalised form, and a capitalised entry does **not** cover
        # the lowercase one. A person who adds a proper noun at the
        # start of a sentence would meet it again mid-sentence, still
        # underlined, and add it a second time.
        #
        # So `#learn` adds the lowercasing beside the word, and this is
        # the assertion that says so. Take that line out and the last
        # expectation here is the one that fails.
        checker.ok?("Yyywww").should be_false
        checker.learn("Yyywww")
        checker.ok?("Yyywww").should be_true
        checker.ok?("YYYWWW").should be_true
        checker.ok?("yyywww").should be_true

        # And `#learn_all`, which is the same verb over the whole table
        # at open. Two words, one call, both known afterwards -- the
        # loop `App#reopen_speller!` does not have to write itself.
        checker.learn_all(["Qqqxxx", "wwwvvv"])
        checker.ok?("qqqxxx").should be_true
        checker.ok?("Wwwvvv").should be_true
      ensure
        checker.close
      end
    end

    it "answers nil rather than raising when the dictionary is missing" do
      Spell::Checker.open("/nonexistent/dictionary/en_US").should be_nil
    end
  end
end
