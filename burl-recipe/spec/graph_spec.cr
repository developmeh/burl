require "./spec_helper"

private SPIN = {30_i64, "Spin", "Verb: Spin {x: note}\n  Doc: d\n  x: it\n  Spin x"}

private def graph_vocab : BurlRecipe::Vocabulary
  resolve = ->(_ref : BurlMd::WikiLinks::Ref) { 5_i64.as(Int64?) }
  BurlRecipe::Vocabulary.new([SPIN], resolve, [] of BurlRecipe::Signature)
end

describe BurlRecipe::Graph do
  # The linter asks about the same verb once per call to it, so a graph
  # keeps what it has worked out (RESULTS 2083, graph.cr:55). Emptying
  # the calls after the first answer shows which one the second came from.
  it "answers whether a verb reaches a cycle from what it worked out before" do
    vocabulary = graph_vocab
    graph = BurlRecipe::Graph.new(vocabulary)
    vocabulary.calls[30_i64].map(&.callee).should eq [30_i64]
    graph.reaches_cycle?(30_i64).should be_true

    vocabulary.calls.clear
    graph.reaches_cycle?(30_i64).should be_true
    BurlRecipe::Graph.new(vocabulary).reaches_cycle?(30_i64).should be_false
  end
end
