require "./spec_helper"

describe TrapReader do
  it "reads a tuple's labels, numbers and strings, and skips label definitions" do
    trap = %(#0=@"a;sourcefile"\nfiles(#0,"a.cr")\n#1=*\nlocations_default(#1,#0,12,-3,0,7)\n)
    read = [] of {String, Array(TrapReader::Value)}
    TrapReader.each(trap) { |table, args| read << {table, args} }
    read.should eq [
      {"files", [TrapReader::Ref.new("#0"), "a.cr"] of TrapReader::Value},
      {"locations_default", [TrapReader::Ref.new("#1"), TrapReader::Ref.new("#0"), 12_i64, -3_i64, 0_i64, 7_i64] of TrapReader::Value},
    ]
  end

  it "reads back what Trap.quote wrote: quotes, commas, parentheses and newlines" do
    text = %(say "hi", (x)\nt(1)\n#2=*)
    trap = CodeqlCr::Trap.new
    trap.tuple("t", text, "")
    CodeqlCrSpecHelper.tuples(trap.io.to_s, "t").should eq [[text, ""] of TrapReader::Value]
  end

  it "is not fooled by a key that holds a newline" do
    trap = %(#0=@"a\nfiles(#9,""x"")"\nfiles(#0,"a.cr")\n)
    CodeqlCrSpecHelper.tuples(trap, "files").size.should eq 1
  end

  it "refuses a tuple that is never closed" do
    expect_raises(Exception, "no closing parenthesis") do
      TrapReader.each("files(#0,") { }
    end
  end

  it "refuses an argument that is no label, number or string" do
    expect_raises(Exception, "no label, number or string") do
      TrapReader.each("files(#0,abc)") { }
    end
  end
end
