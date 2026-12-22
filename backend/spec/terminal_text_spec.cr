require "./spec_helper"
require "../src/burl/cli"

describe Burl::TerminalText do
  it "gives each control character as its escape, and other text as it is" do
    Burl::TerminalText.line("a\e[2Jb\r\n\t\u0085.png").should eq("a\\e[2Jb\\r\\n\\t\\u0085.png")
    Burl::TerminalText.line(%(Café "50%" \\ (1).png)).should eq(%(Café "50%" \\ (1).png))
  end

  it "keeps a message's line breaks and tabs" do
    Burl::TerminalText.message("one\n\ttwo\e[0m\r").should eq("one\n\ttwo\\e[0m\\r")
  end

  it "is how the command line prints a refusal" do
    stderr = IO::Memory.new
    Burl::CLI.run(["conflicts", "/nonexistent/a\e[2J.burl"], IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
    stderr.to_s.should contain("a\\e[2J.burl")
    stderr.to_s.should_not contain('\e')
  end
end
