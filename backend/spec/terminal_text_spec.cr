require "./spec_helper"
require "../src/burl/cli"

# Every backend spec shares one binary, so helpers are prefixed `tts_`.

# Readable after a close.
private class TtsKept < IO::Memory
  def close : Nil
  end
end

# What an `Output` prints when it is given each of `writes` in turn.
private def tts_shown(*writes : String | Bytes) : String
  io = TtsKept.new
  output = Burl::TerminalText::Output.new(io)
  writes.each { |write| output.write(write.to_slice) }
  output.close
  io.to_s
end

private class TtsTerminal < IO::Memory
  def tty? : Bool
    true
  end
end

# What `argv` prints on `stdout`.
private def tts_run(argv : Array(String), stdout : IO::Memory = IO::Memory.new) : String
  Burl::CLI.run(argv, stdout, IO::Memory.new).should eq(Burl::CLI::OK)
  stdout.to_s
end

describe Burl::TerminalText do
  it "gives each control character as its escape, and other text as it is" do
    Burl::TerminalText.line("a\e[2Jb\r\n\t\u0085.png").should eq("a\\e[2Jb\\r\\n\\t\\u0085.png")
    Burl::TerminalText.line(%(Café "50%" \\ (1).png)).should eq(%(Café "50%" \\ (1).png))
  end

  it "is how the command line prints a refusal" do
    stderr = IO::Memory.new
    Burl::CLI.run(["conflicts", "/nonexistent/a\e[2J.burl"], IO::Memory.new, stderr).should eq(Burl::CLI::REFUSED)
    stderr.to_s.should contain("a\\e[2J.burl")
    stderr.to_s.should_not contain('\e')
  end

  it "is how an exception nobody rescued is printed" do
    stderr = IO::Memory.new
    Burl::TerminalText.crash(Exception.new("no a\e[2J.burl"), stderr)
    stderr.to_s.should start_with("Unhandled exception: no a\\e[2J.burl (Exception)")
    stderr.to_s.should_not contain('\e')
    ["backend.cr", "mcp.cr"].each do |entry|
      File.read(File.join(__DIR__, "..", "src", entry)).should contain("Burl::TerminalText.crash(exception)")
    end
  end

  it "is how the backend prints on standard error, wherever it does" do
    src = File.join(__DIR__, "..", "src")
    named = Dir.glob(File.join(src, "**", "*.cr")).select do |path|
      File.read_lines(path).any? { |line| !line.lstrip.starts_with?('#') && line.matches?(/\bSTDERR\b/) }
    end
    named.map(&.lchop("#{src}/")).should eq(["burl/terminal_text.cr"])
  end
end

describe Burl::TerminalText::Output do
  it "prints a control character as its escape, and keeps line breaks and tabs" do
    tts_shown("one\n\ttwo\e[0m\r\u007F\u0085\u009B").should eq("one\n\ttwo\\e[0m\\r\\u007F\\u0085\\u009B")
  end

  it "prints other text as it is, a byte at a time too" do
    text = "Café \u00A0 \u07FF \u0800 \uD7FF \uFFFD \u{10000} \u{10FFFF} \"50%\" \\ \u{1F48E}"
    tts_shown(text).should eq(text)
    io = TtsKept.new
    output = Burl::TerminalText::Output.new(io)
    text.each_byte { |byte| output.write(Bytes[byte]) }
    io.to_s.should eq(text)
  end

  it "knows a control character that arrives in two writes" do
    tts_shown("a\xC2", "\x9Bb").should eq("a\\u009Bb")
  end

  it "prints a byte that is not UTF-8 as its number" do
    tts_shown("a\x9Bb\xFFc").should eq("a\\x9Bb\\xFFc")
    # Cut short, by another character and by the end.
    tts_shown("\xC2d\xE2\x82").should eq("\\xC2d\\xE2\\x82")
    # Longer than it needs to be, half a pair, and past the last character.
    tts_shown("\xC0\x9B \xE0\x82\x9B \xED\xA0\x80 \xF4\x90\x80\x80")
      .should eq("\\xC0\\x9B \\xE0\\x82\\x9B \\xED\\xA0\\x80 \\xF4\\x90\\x80\\x80")
  end

  it "is a terminal when what it prints to is one, and is not put on twice" do
    output = Burl::TerminalText::Output.over(TtsTerminal.new)
    output.tty?.should be_true
    Burl::TerminalText::Output.new(IO::Memory.new).tty?.should be_false
    Burl::TerminalText::Output.over(output).should be(output)
  end
end

describe "burl-backend export" do
  it "prints a note's text unchanged to a pipe, and as escapes to a terminal" do
    with_scratch_path do |path|
      body = "a\u0085b"
      db = Burl::Database.create(path)
      id = Burl::Notes.new(db.db).create(nil, "Kept", body: body).id
      db.save
      db.close
      argv = ["export", path, id.to_s]
      piped = tts_run(argv)
      piped.should contain(body)
      shown = tts_run(argv, TtsTerminal.new)
      shown.should contain("a\\u0085b")
      JSON.parse(shown)["body"].should eq(JSON.parse(piped)["body"])
    end
  end
end
