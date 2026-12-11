require "./spec_helper"
require "../src/burl/mcp/line_reader"

# The client's input, read so that a swap can carry every byte not yet
# handled (MCPSELFUPGRADE).
describe Burl::MCP::LineReader do
  it "keeps a request sent right behind another, unread, in #rest" do
    io = IO::Memory.new(%({"id":1}\n{"id":2}\n))
    reader = Burl::MCP::LineReader.new(io)
    reader.gets.should eq(%({"id":1}))
    String.new(reader.rest).should eq(%({"id":2}\n))
    reader.gets.should eq(%({"id":2}))
    reader.rest.should be_empty
    reader.gets.should be_nil
  end

  it "reads what an older build handed over before its own input" do
    io = IO::Memory.new(%({"id":3}\n))
    reader = Burl::MCP::LineReader.new(io, %({"id":1}\n{"id":2}\n).to_slice)
    reader.gets.should eq(%({"id":1}))
    reader.gets.should eq(%({"id":2}))
    reader.gets.should eq(%({"id":3}))
    reader.gets.should be_nil
  end

  it "joins a line split across reads, and returns a last line with no newline" do
    reader = Burl::MCP::LineReader.new(IO::Memory.new("a" * 100_000 + "\nlast"))
    reader.gets.not_nil!.size.should eq(100_000)
    reader.gets.should eq("last")
    reader.gets.should be_nil
  end

  it "drops a carriage return before the newline, as each_line did" do
    reader = Burl::MCP::LineReader.new(IO::Memory.new("one\r\ntwo\n"))
    reader.gets.should eq("one")
    reader.gets.should eq("two")
  end

  it "turns off the input's own buffering, which an exec would discard" do
    reader, writer = IO.pipe
    begin
      Burl::MCP::LineReader.new(reader)
      reader.read_buffering?.should be_false
    ensure
      reader.close
      writer.close
    end
  end
end
