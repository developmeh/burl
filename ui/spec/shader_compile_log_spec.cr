require "./spec_helper"
require "../src/burl_ui/shader_compile_log"

# Plan 186 slice 10, ADR-0024 §4: the shader editor shows the compiler's
# first error (REVIEW 1506, SE3). These are the two halves that need no
# GL context: reading raylib's printed line, and pointing fd 1 at a file
# and back. The compile itself runs in the render scenarios, which have
# a GL context (llvmpipe, Mesa 26.1.6).

private alias Log = Burl::UI::ShaderCompileLog
private alias Failure = Burl::UI::ShaderFailure

# What raylib 6.0 prints for a fragment shader that does not compile on
# Mesa, as `TRACELOG` lays it out: a WARNING line naming the failure,
# then one carrying the driver's log, whose later lines are unprefixed.
private MESA_CAPTURE = <<-OUT
  INFO: SHADER: [ID 4] Loaded default vertex shader
  WARNING: SHADER: [ID 5] Failed to compile fragment shader code
  WARNING: SHADER: [ID 5] Compile error: 0:15(23): error: `fragColr' undeclared
  0:15(23): error: type mismatch
  OUT

# The errors as (message, line) pairs, so one `eq` reads the whole list.
private def pairs(outcome : Burl::UI::ShaderCompileLog::Outcome) : Array({String, Int32?})
  outcome.errors.map { |e| {e.message, e.line} }
end

private def fd1_target : String
  File.readlink("/proc/self/fd/1")
end

# Runs the block with this spec's own copy of fd 1 set aside, and puts it
# back afterwards whatever the capture did. It wraps every `.capture_fd1`
# example (`around_each` below). Without it, a capture that fails to
# restore fd 1 leaves the spec reporter writing into that capture's
# deleted scratch file for the rest of the run, so the run fails with
# no example named (box-mutant, mutant M7, run twice before this held
# every example and not only the two that check fd 1).
private def holding_fd1(&) : Nil
  STDOUT.flush
  guard = Burl::UI::LibShaderCapture.dup(1)
  raise IO::Error.from_errno("dup(1)") if guard < 0
  begin
    yield
  ensure
    STDOUT.flush
    Burl::UI::LibShaderCapture.dup2(guard, 1)
    LibC.close(guard)
  end
end

describe Burl::UI::ShaderCompileLog do
  describe ".parse" do
    # Paul, REVIEW 1506: "every error, each line marked in the source".
    it "reads every one of Mesa's errors, in order, with the lines they name" do
      outcome = Log.parse(MESA_CAPTURE, Failure::Compile)
      outcome.ok?.should be_false
      outcome.failure.should eq(Failure::Compile)
      pairs(outcome).should eq([{"0:15(23): error: `fragColr' undeclared", 15},
                                {"0:15(23): error: type mismatch", 15}])
      outcome.marked_lines.should eq([15])
    end

    it "marks each line named once, in source order, across errors on several lines" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0:21(4): error: syntax error\n" \
                 "0:9(2): error: `x' undeclared\n" \
                 "0:21(9): error: type mismatch\n"
      outcome = Log.parse(captured, Failure::Compile)
      outcome.errors.map(&.line).should eq([21, 9, 21])
      outcome.marked_lines.should eq([9, 21])
    end

    # burl-support's break pass, CL2: Mesa lists warnings and errors in
    # source order, so a warning can sit among the errors.
    it "leaves out a warning printed among the errors" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0:3(10): warning: `unused' declared but not used\n" \
                 "0:15(23): error: `fragColr' undeclared\n"
      pairs(Log.parse(captured, Failure::Compile)).should eq([{"0:15(23): error: `fragColr' undeclared", 15}])
    end

    it "reads the driver's log only up to raylib's next line" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0:4(1): error: one\n" \
                 "INFO: SHADER: [ID 6] 0:9(2): error: some other shader's error\n"
      pairs(Log.parse(captured, Failure::Compile)).should eq([{"0:4(1): error: one", 4}])
    end

    # Measured on llvmpipe (Mesa 26.1.6) in the render scenario
    # se-compile-error: a kind can stand before the word.
    it "reads a Mesa error with a kind before the word, and marks its line" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0:1(5): preprocessor error: syntax error, unexpected HASH_TOKEN\n"
      pairs(Log.parse(captured, Failure::Compile)).should eq([{"0:1(5): preprocessor error: syntax error, unexpected HASH_TOKEN", 1}])
    end

    it "reads NVIDIA's wording and the line it names" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0(7) : error C1008: undefined variable \"fragColr\"\n"
      pairs(Log.parse(captured, Failure::Compile)).should eq([{"0(7) : error C1008: undefined variable \"fragColr\"", 7}])
    end

    it "still shows a log whose wording it cannot read, as one error marking no line" do
      captured = "WARNING: SHADER: [ID 5] Compile error: syntax error, unexpected end of file\n"
      outcome = Log.parse(captured, Failure::Compile)
      pairs(outcome).should eq([{"syntax error, unexpected end of file", nil}])
      outcome.marked_lines.should be_empty
    end

    it "keeps the failure when the driver printed nothing" do
      outcome = Log.parse("", Failure::Compile)
      outcome.failure.should eq(Failure::Compile)
      outcome.errors.should be_empty
    end

    # burl-support2's break pass: Mesa words a link error with no place.
    it "lists every link error, and an unplaced error among placed ones" do
      link = "WARNING: SHADER: [ID 7] Link error: error: input `a' mismatch\nerror: input `b' mismatch\n"
      pairs(Log.parse(link, Failure::Link)).should eq([{"error: input `a' mismatch", nil}, {"error: input `b' mismatch", nil}])
      mixed = "WARNING: SHADER: [ID 5] Compile error: 0:4(1): error: one\nerror: too many errors\n"
      pairs(Log.parse(mixed, Failure::Compile)).should eq([{"0:4(1): error: one", 4}, {"error: too many errors", nil}])
    end

    it "reads a link error, and only for a link failure" do
      captured = "WARNING: SHADER: [ID 7] Failed to link shader program\n" \
                 "WARNING: SHADER: [ID 7] Link error: error: fragment shader input `fragTexCoord' has type vec3, but vertex output has type vec2\n"
      pairs(Log.parse(captured, Failure::Link)).should eq(
        [{"error: fragment shader input `fragTexCoord' has type vec3, but vertex output has type vec2", nil}])
      Log.parse(captured, Failure::Compile).errors.should be_empty
    end
  end

  describe ".capture_fd1" do
    around_each { |example| holding_fd1 { example.run } }

    it "returns what was written to fd 1, from Crystal and from C alike" do
      captured = Log.capture_fd1 do
        STDOUT.print "from crystal\n"
        STDOUT.flush
        LibC.write(1, "from c\n".to_unsafe, 7)
      end
      captured.should eq("from crystal\nfrom c\n")
    end

    # raylib's TraceLog prints through C's stdio, whose buffer can still
    # hold the text when the block returns. No newline, so the buffer
    # holds it whether stdout is a terminal (line-buffered) or a pipe.
    it "returns what C's stdio still held in its buffer when the block returned" do
      captured = Log.capture_fd1 { LibC.printf("held by stdio") }
      captured.should eq("held by stdio")
    end

    it "puts fd 1 back where it was" do
      before = fd1_target
      Log.capture_fd1 { LibC.write(1, "x".to_unsafe, 1) }
      fd1_target.should eq(before)
    end

    # burl-support's break pass, CL1.
    it "leaves no descriptor open when its scratch file cannot be made" do
      saved_tmpdir = ENV["TMPDIR"]?
      before = Dir.children("/proc/self/fd").size
      begin
        ENV["TMPDIR"] = "/nonexistent/burl-shader-compile-spec"
        expect_raises(File::Error) { Log.capture_fd1 { } }
      ensure
        saved_tmpdir ? (ENV["TMPDIR"] = saved_tmpdir) : ENV.delete("TMPDIR")
      end
      Dir.children("/proc/self/fd").size.should eq(before)
    end

    it "puts fd 1 back even when the block raises" do
      before = fd1_target
      expect_raises(Exception, "inside the compile") do
        Log.capture_fd1 { raise "inside the compile" }
      end
      fd1_target.should eq(before)
    end
  end
end
