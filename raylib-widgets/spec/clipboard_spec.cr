require "./spec_helper"

describe RaylibWidgets::Clipboard do
  before_each { RaylibWidgets::Clipboard.reset! }
  after_each { RaylibWidgets::Clipboard.reset! }

  it "round-trips through the in-process buffer with no provider" do
    RaylibWidgets::Clipboard.provided?.should be_false
    RaylibWidgets::Clipboard.write("hello")
    RaylibWidgets::Clipboard.read.should eq("hello")
  end

  it "reads and writes through a provider once one is installed" do
    written = [] of String
    system = "from the system"
    RaylibWidgets::Clipboard.provide(
      -> { system.as(String?) },
      ->(t : String) { written << t; nil }
    )

    RaylibWidgets::Clipboard.provided?.should be_true
    RaylibWidgets::Clipboard.read.should eq("from the system")
    RaylibWidgets::Clipboard.write("outbound")
    written.should eq(["outbound"])
  end

  it "falls back to the last thing written when the provider has no text" do
    # X11's clipboard has no text to hand over whenever the owning
    # window offers only non-text targets -- an image, a file list --
    # and raylib reports that as a null pointer. Degrading to this
    # process's own last copy keeps cut/paste *within* burl working
    # instead of pasting nothing.
    RaylibWidgets::Clipboard.provide(-> { nil.as(String?) }, ->(_t : String) { })
    RaylibWidgets::Clipboard.write("mine")
    RaylibWidgets::Clipboard.read.should eq("mine")
  end

  it "distinguishes an empty system clipboard from an absent one" do
    RaylibWidgets::Clipboard.provide(-> { "".as(String?) }, ->(_t : String) { })
    RaylibWidgets::Clipboard.write("mine")
    RaylibWidgets::Clipboard.read.should eq("")
  end

  it "normalizes CRLF and lone CR line endings on the way in" do
    RaylibWidgets::Clipboard.provide(-> { "a\r\nb\rc".as(String?) }, ->(_t : String) { })
    RaylibWidgets::Clipboard.read.should eq("a\nb\nc")
  end

  it "passes outbound text through untouched" do
    written = nil.as(String?)
    RaylibWidgets::Clipboard.provide(-> { nil.as(String?) }, ->(t : String) { written = t; nil })
    RaylibWidgets::Clipboard.write("a\nb")
    written.should eq("a\nb")
  end

  it "goes back to an empty in-process buffer on reset" do
    RaylibWidgets::Clipboard.provide(-> { "system".as(String?) }, ->(_t : String) { })
    RaylibWidgets::Clipboard.reset!
    RaylibWidgets::Clipboard.provided?.should be_false
    RaylibWidgets::Clipboard.read.should eq("")
  end
end
