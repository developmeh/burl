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
    it "reads Mesa's first error and the line it names" do
      out = Log.parse(MESA_CAPTURE, Failure::Compile)
      out.ok?.should be_false
      out.failure.should eq(Failure::Compile)
      out.message.should eq("0:15(23): error: `fragColr' undeclared")
      out.line.should eq(15)
    end

    # burl-support's break pass, CL2: Mesa lists warnings and errors in
    # source order, so the log's first line can be a warning.
    it "reads the first error, not a warning printed above it" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0:3(10): warning: `unused' declared but not used\n" \
                 "0:15(23): error: `fragColr' undeclared\n"
      out = Log.parse(captured, Failure::Compile)
      out.message.should eq("0:15(23): error: `fragColr' undeclared")
      out.line.should eq(15)
    end

    it "reads the driver's log only up to raylib's next line" do
      captured = "WARNING: SHADER: [ID 5] Compile error: syntax error, unexpected end of file\n" \
                 "INFO: SHADER: [ID 6] 0:9(2): error: some other shader's error\n"
      out = Log.parse(captured, Failure::Compile)
      out.message.should eq("syntax error, unexpected end of file")
      out.line.should be_nil
    end

    it "reads NVIDIA's wording and the line it names" do
      captured = "WARNING: SHADER: [ID 5] Compile error: 0(7) : error C1008: undefined variable \"fragColr\"\n"
      out = Log.parse(captured, Failure::Compile)
      out.message.should eq("0(7) : error C1008: undefined variable \"fragColr\"")
      out.line.should eq(7)
    end

    it "still shows a message whose wording names no line, and marks none" do
      captured = "WARNING: SHADER: [ID 5] Compile error: syntax error, unexpected end of file\n"
      out = Log.parse(captured, Failure::Compile)
      out.message.should eq("syntax error, unexpected end of file")
      out.line.should be_nil
    end

    it "keeps the failure when the driver printed nothing" do
      out = Log.parse("", Failure::Compile)
      out.failure.should eq(Failure::Compile)
      out.message.should be_nil
      out.line.should be_nil
    end

    it "reads a link error, and only for a link failure" do
      captured = "WARNING: SHADER: [ID 7] Failed to link shader program\n" \
                 "WARNING: SHADER: [ID 7] Link error: error: fragment shader input `fragTexCoord' has type vec3, but vertex output has type vec2\n"
      Log.parse(captured, Failure::Link).message.should eq(
        "error: fragment shader input `fragTexCoord' has type vec3, but vertex output has type vec2")
      Log.parse(captured, Failure::Compile).message.should be_nil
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
