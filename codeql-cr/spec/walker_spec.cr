require "./spec_helper"

describe CodeqlCr::CallWalker do
  it "writes a call with its receiver, argument count and enclosing def" do
    trap = CodeqlCrSpecHelper.walk(<<-CR)
      module M
        def self.go(h)
          Process.run("echo", ["pong", h])
        end
      end
      CR
    call = CodeqlCrSpecHelper.rows(trap, "calls").find!(&.includes?(%("run")))
    call.should match(/^calls\(#[0-9a-f]+,"run","Process",2,"M\.go",#[0-9a-f]+\)$/)
  end

  it "names an instance def with # and the top level with an empty scope" do
    trap = CodeqlCrSpecHelper.walk(<<-CR)
      class C
        def m
          a.b
        end
      end
      puts 1
      CR
    calls = CodeqlCrSpecHelper.rows(trap, "calls")
    calls.find!(&.includes?(%("b"))).should contain %("C#m")
    calls.find!(&.includes?(%("puts"))).should contain %("puts","",1,"")
  end

  it "tells a literal, an interpolation and anything else apart" do
    trap = CodeqlCrSpecHelper.walk(%(f("lit", "x\#{y}", z)))
    kinds = CodeqlCrSpecHelper.rows(trap, "call_args").map { |r| r.split(',')[3] }
    kinds.first(3).should eq %w(0 1 2)
  end

  it "writes an interpolation's parts, and links the argument to it" do
    trap = CodeqlCrSpecHelper.walk(%(system("echo \#{Process.quote(h)} done")))
    parts = CodeqlCrSpecHelper.rows(trap, "interpolation_parts").map(&.sub(/^interpolation_parts\(#[0-9a-f]+,/, ""))
    parts.should eq [%[0,0,"echo ")], %[1,1,"Process.quote(h)")], %[2,0," done")]]
    CodeqlCrSpecHelper.rows(trap, "arg_interpolation").size.should eq 1
    CodeqlCrSpecHelper.rows(trap, "interpolations").size.should eq 1
  end

  it "writes a backtick command as a call named `" do
    trap = CodeqlCrSpecHelper.walk("x = `ls \#{d}`")
    CodeqlCrSpecHelper.rows(trap, "calls").first.should contain %("`","",1)
  end

  it "skips macro code, so {{...}} is not taken for a call" do
    trap = CodeqlCrSpecHelper.walk(<<-CR)
      macro m(name)
        def {{name.id}}; system("x"); end
      end
      {% for l in %w(a b) %}
        def log_{{l.id}}; end
      {% end %}
      CR
    CodeqlCrSpecHelper.rows(trap, "calls").should be_empty
  end
end
