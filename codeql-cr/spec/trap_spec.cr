require "./spec_helper"

describe CodeqlCr::Trap do
  it "doubles a double quote inside a string" do
    CodeqlCr::Trap.quote(%(say "hi")).should eq %("say ""hi""")
  end

  it "escapes the characters a key may not hold" do
    CodeqlCr::Trap.escape_key(%(a&b{c}"d@e#f)).should eq "a&amp;b&lbrace;c&rbrace;&quot;d&commat;e&num;f"
  end

  it "numbers fresh labels in hex, one per call" do
    trap = CodeqlCr::Trap.new
    labels = (1..11).map { trap.fresh }
    labels.first.should eq "#0"
    labels.last.should eq "#a"
    trap.io.to_s.lines.first.should eq "#0=*"
  end

  it "gives a global key one label, and says whether it was new" do
    trap = CodeqlCr::Trap.new
    first = trap.global("k")
    again = trap.global("k")
    first.should eq({"#0", true})
    again.should eq({"#0", false})
    trap.io.to_s.should eq %(#0=@"k"\n)
  end

  it "writes labels bare, numbers bare and everything else quoted" do
    trap = CodeqlCr::Trap.new
    trap.tuple("t", CodeqlCr::Label.new("#3"), 7, %(a "b"), :sym)
    trap.io.to_s.should eq %(t(#3,7,"a ""b""","sym")\n)
  end

  it "writes a row from an array as tuple writes its arguments" do
    trap = CodeqlCr::Trap.new
    trap.row("t", [CodeqlCr::Label.new("#3"), 7, %(a "b")] of CodeqlCr::Label | Int32 | String)
    trap.io.to_s.should eq %(t(#3,7,"a ""b""")\n)
  end

  it "replaces each byte that is not UTF-8 with U+FFFD, so the TRAP stays UTF-8" do
    bad = String.new(Bytes[0x61, 0xff, 0x62])
    bad.valid_encoding?.should be_false
    CodeqlCr::Trap.quote(bad).should eq %("a\uFFFDb")
  end

  it "writes a file and each of its folders once" do
    trap = CodeqlCr::Trap.new
    CodeqlCr.file_label(trap, "a/b.cr")
    CodeqlCr.file_label(trap, "a/c.cr")
    text = trap.io.to_s
    CodeqlCrSpecHelper.rows(text, "files").size.should eq 2
    CodeqlCrSpecHelper.rows(text, "folders").should eq [%(folders(#1,"a")), %(folders(#2,"."))]
  end
end
