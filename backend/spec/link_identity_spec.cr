require "./spec_helper"

# #395, #393: "the same link target" outside resolution is
# `LinkIdentity.same_target?`, the ASCII-only fold resolution applies
# (ADR-0030) -- not a Unicode one.
describe Burl::LinkIdentity do
  describe ".same_target?" do
    it "folds ASCII case, as SQLite NOCASE does" do
      Burl::LinkIdentity.same_target?("Ghost", "ghost").should be_true
      Burl::LinkIdentity.same_target?("GHOST", "gHoSt").should be_true
    end

    it "does not fold a non-ASCII capital, which a Unicode fold would" do
      Burl::LinkIdentity.same_target?("École", "école").should be_false
      # The fold this replaces, for the record: it calls them equal.
      "École".compare("école", case_insensitive: true).should eq(0)
    end

    it "keeps an accented letter's ASCII neighbours folding" do
      Burl::LinkIdentity.same_target?("École", "ÉCOLE").should be_true
    end

    it "answers exactly as resolution resolves" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "École")
        notes.create(nil, "Ghost")
        [{"École", "école"}, {"École", "ÉCOLE"}, {"Ghost", "ghost"}].each do |(title, target)|
          resolves = !notes.resolve_title(target).nil?
          Burl::LinkIdentity.same_target?(title, target).should eq(resolves)
        end
        # The presence half of that loop: one pair that resolves and one
        # that does not, so the comparison above is not all-false.
        notes.resolve_title("ghost").should_not be_nil
        notes.resolve_title("école").should be_nil
      end
    end
  end
end
