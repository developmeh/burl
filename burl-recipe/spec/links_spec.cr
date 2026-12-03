require "./spec_helper"

# A recipe reads `[[links]]` with the lexer every note uses, which lives
# in burl-md; this is the shard's one dependency, and the spec that
# fails first if it stops being reachable from here.
describe "burl-recipe's links" do
  it "reads a link with burl-md's lexer" do
    refs = BurlMd::WikiLinks.extract("Open tasks of [[Inbox]] as inbox")
    refs.map(&.target).should eq ["Inbox"]
  end
end
