require "./spec_helper"

# The window and the router load the pattern rule with `burl`.

describe "the window's programs" do
  it "load the pattern rule" do
    {"ui.cr", "router.cr"}.each { |entry| File.read("#{__DIR__}/../src/#{entry}").should contain(%(require "burl-backend/burl")) }
  end
end
