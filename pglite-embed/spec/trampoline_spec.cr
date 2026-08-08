require "./spec_helper"
require "../src/trampoline"
require "../src/command_line"

describe PGlite::Trampoline do
  it "emits a module a WASM runtime accepts" do
    bytes = PGlite::Trampoline.build([1, 2, 1])
    bytes[0, 4].should eq(Bytes[0x00, 0x61, 0x73, 0x6d])
    bytes[4, 4].should eq(Bytes[0x01, 0x00, 0x00, 0x00])
    # Deduplicated types: arities 1 and 2 give two function types, not three.
    bytes.size.should be < 200
  end

  it "names each forwarder and its import consistently" do
    PGlite::Trampoline.export_name(0).should eq("t0")
    PGlite::Trampoline.import_name(2).should eq("h2")
  end

  it "refuses to build nothing" do
    expect_raises(Exception, /no trampolines/) { PGlite::Trampoline.build([] of Int32) }
  end
end

describe PGlite::CommandLine do
  it "splits a quoted program from its arguments" do
    PGlite::CommandLine.parse(%("/pglite/bin/postgres" -V))
      .should eq(["/pglite/bin/postgres", "-V"])
  end

  it "keeps arguments that contain '='" do
    PGlite::CommandLine.parse(%("/pglite/bin/postgres" --boot -c search_path=pg_catalog))
      .should eq(["/pglite/bin/postgres", "--boot", "-c", "search_path=pg_catalog"])
  end

  it "stops at a redirection, which has no meaning without a shell" do
    PGlite::CommandLine.parse(%(locale -a > /dev/null)).should eq(["locale", "-a"])
  end

  it "keeps an empty quoted argument distinct from no argument" do
    PGlite::CommandLine.parse(%(cmd "" x)).should eq(["cmd", "", "x"])
  end
end
