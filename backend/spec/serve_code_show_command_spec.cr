require "./spec_helper"
require "../src/burl/router"
require "../src/burl/cli"

# REVIEW 2939: `burl-backend serve` prints no code when it starts. At a
# terminal, Enter shows one for 5 minutes, and `burl-backend code
# notes.burl` does too, over serve's own socket (`show`). `code` only reads.

private class ShowTerminalOut < IO::Memory
  def tty? : Bool
    true
  end
end

# A terminal that gives what a spec writes into its pipe.
private class TypedTerminal < IO
  getter writer : IO::FileDescriptor

  def initialize
    @reader, @writer = IO.pipe
  end

  def tty? : Bool
    true
  end

  def read(slice : Bytes) : Int32
    @reader.read(slice)
  end

  def write(slice : Bytes) : Nil
    raise "nothing is written to the terminal's input"
  end

  def type(text : String) : Nil
    @writer << text
    @writer.flush
  end
end

# Stdin that is not a terminal, with a line waiting in it.
private class PipedInput < IO::Memory
  def tty? : Bool
    false
  end
end

private def with_show_dir(&)
  dir = File.tempname("burl-show")
  Dir.mkdir_p(dir, 0o700)
  saved = {ENV["XDG_RUNTIME_DIR"]?, ENV["BURL_ROUTER_SOCKET"]?, ENV["XDG_CONFIG_HOME"]?}
  ENV["XDG_RUNTIME_DIR"] = dir
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "burl-router.sock")
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  begin
    yield dir
  ensure
    {"XDG_RUNTIME_DIR", "BURL_ROUTER_SOCKET", "XDG_CONFIG_HOME"}.each_with_index do |name, i|
      saved[i] ? (ENV[name] = saved[i].not_nil!) : ENV.delete(name)
    end
    FileUtils.rm_rf(dir)
  end
end

private def notebook(dir : String, name : String = "notes.burl") : String
  path = File.join(dir, name)
  Burl::Database.create(path).close
  File.realpath(path)
end

private def on_demand_gate : Burl::Serve::Gate
  Burl::Serve::Gate.new(on_demand: true)
end

private def with_socket(dir : String, port : Int32, path : String, gate : Burl::Serve::Gate = on_demand_gate,
                        log : IO? = nil, &)
  socket = Burl::Serve::CodeSocket.new(gate, path, port, dir, log: log).start
  begin
    yield socket, gate
  ensure
    socket.close
  end
end

private def code_command(args : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  status = Burl::CLI.run(["code"] + args, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def raw_command(path : String, line : String) : JSON::Any
  client = UNIXSocket.new(path)
  client << line << '\n'
  client.flush
  reply = JSON.parse(client.gets.not_nil!)
  client.close
  reply
end

private def wait_until(what : String, &) : Nil
  deadline = Time.instant + 10.seconds
  until yield
    raise "never: #{what}" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

DIGITS = /\b\d{6}\b/

describe "a serve's code socket, `code` and `show`" do
  it "answers code with no digits while none shows, and starts nothing" do
    with_show_dir do |dir|
      with_socket(dir, 7373, "/home/me/notes.burl") do |socket, gate|
        result = raw_command(socket.path, %({"cmd":"code"}))["result"]
        result["showing"].as_bool.should be_false
        result["notebook"].as_s.should eq("/home/me/notes.burl")
        result["code"]?.should be_nil
        gate.showing?.should be_false
      end
    end
  end

  it "shows one at show, and starts its 5 minutes over at the next" do
    with_show_dir do |dir|
      now = Time.utc(2026, 12, 13, 9, 0, 0)
      clocked = Burl::Serve::Gate.new(clock: -> { now }, on_demand: true)
      with_socket(dir, 7373, "/n.burl", clocked) do |socket, gate|
        result = raw_command(socket.path, %({"cmd":"show"}))["result"]
        result["showing"].as_bool.should be_true
        result["code"].as_s.should match(/\A\d{6}\z/)
        result["showing_left"].as_i.should eq(300)
        first = gate.showing_now
        now += 100.seconds
        gate.showing_seconds_left.should eq(200)
        again = raw_command(socket.path, %({"cmd":"show"}))["result"]
        again["showing_left"].as_i.should eq(300)
        # The same showing (CODEAGAIN, rule 11): a pairing under way goes on.
        gate.showing_now.should eq(first)
      end
    end
  end

  it "refuses any other command, and starts nothing" do
    with_show_dir do |dir|
      with_socket(dir, 7373, "/n.burl") do |socket, gate|
        [%({"cmd":"hide"}), %({"cmd":"show-code"}), %(show), "{}"].each do |line|
          reply = raw_command(socket.path, line)
          reply["ok"].as_bool.should be_false
          reply["error"].as_s.should eq("serve answers only code and show here")
        end
        gate.showing?.should be_false
      end
    end
  end

  it "refuses show from another user, as it refuses code" do
    with_show_dir do |dir|
      with_socket(dir, 7373, "/n.burl") do |socket, gate|
        socket.expected_uid = Burl::PeerUid.own + 1
        reply = raw_command(socket.path, %({"cmd":"show"}))
        reply["ok"].as_bool.should be_false
        reply["error"].as_s.should eq("this serve runs as another user")
        gate.showing?.should be_false
      end
    end
  end

  it "is sent nothing by the asking side when the other end is another user" do
    with_show_dir do |dir|
      with_socket(dir, 7373, "/n.burl") do |socket, gate|
        expect_raises(Burl::Serve::CodeSocket::Refused, "this serve runs as another user") do
          Burl::Serve::CodeSocket.ask(socket.path, "show", expected_uid: Burl::PeerUid.own + 1)
        end
        sleep 100.milliseconds
        gate.showing?.should be_false
      end
    end
  end

  it "logs a showing as asked on the socket, with no digits, and nothing for code" do
    with_show_dir do |dir|
      log = IO::Memory.new
      with_socket(dir, 7373, "/n.burl", log: log) do |socket, _|
        raw_command(socket.path, %({"cmd":"code"}))
        log.to_s.should eq("")
        raw_command(socket.path, %({"cmd":"show"}))
        log.to_s.should eq("burl-serve: a code shows for 5 minutes, asked on the socket\n")
        log.to_s.should_not match(DIGITS)
      end
    end
  end
end

describe "burl-backend code for a serve's notebook" do
  it "lists a serve that shows no code, says how to show one, and starts none" do
    with_show_dir do |dir|
      path = notebook(dir)
      with_socket(dir, 7373, path) do |_, gate|
        status, printed, said = code_command([] of String)
        status.should eq(0)
        said.should eq("")
        printed.should eq("#{path}    no code showing\n" \
                          "burl-backend code <notebook> shows one for 5 minutes\n")
        gate.showing?.should be_false
      end
    end
  end

  it "shows one for the notebook's file" do
    with_show_dir do |dir|
      path = notebook(dir)
      with_socket(dir, 7373, path) do |_, gate|
        status, printed, said = code_command([path])
        status.should eq(0)
        said.should eq("")
        printed.should match(/\Acode \d{6}  \(\d+s\)  #{Regex.escape(path)}  shows 5 min more\n\z/)
        gate.showing?.should be_true
      end
    end
  end

  it "shows one at every serve of that file, and at no other" do
    with_show_dir do |dir|
      path = notebook(dir)
      other = notebook(dir, "other.burl")
      with_socket(dir, 7373, path) do |_, first|
        with_socket(dir, 7374, path) do |_, second|
          with_socket(dir, 7375, other) do |_, third|
            status, printed, _ = code_command([path])
            status.should eq(0)
            printed.lines.size.should eq(2)
            first.showing?.should be_true
            second.showing?.should be_true
            third.showing?.should be_false
          end
        end
      end
    end
  end

  it "says so when no serve of the file runs, and shows nothing" do
    with_show_dir do |dir|
      path = notebook(dir)
      other = notebook(dir, "other.burl")
      with_socket(dir, 7373, other) do |_, gate|
        status, printed, said = code_command([path])
        status.should eq(1)
        printed.should eq("")
        said.should eq("no serve of #{path} is running as you\n")
        gate.showing?.should be_false
      end
    end
  end

  it "has no --hide for a file: the code ends by itself" do
    with_show_dir do |dir|
      path = notebook(dir)
      with_socket(dir, 7373, path) do |_, gate|
        gate.show!
        status, _, said = code_command([path, "--hide"])
        status.should_not eq(0)
        said.should contain("a serve's code ends by itself after 5 minutes")
        gate.showing?.should be_true
      end
    end
  end
end

describe "what serve prints, and Enter" do
  it "prints no code at its start at a terminal, and says how to show one" do
    printed = ShowTerminalOut.new
    typed = TypedTerminal.new
    gate = on_demand_gate
    spawn { Burl::Serve::CodeLines.forever(gate, printed, false, input: typed) }
    wait_until("the hint") { printed.to_s.includes?("no code showing; press Enter to show one for 5 minutes") }
    sleep 500.milliseconds
    printed.to_s.should_not match(DIGITS)
    gate.showing?.should be_false
  end

  it "shows one at Enter, and says when it stops" do
    printed = ShowTerminalOut.new
    typed = TypedTerminal.new
    log = IO::Memory.new
    gate = on_demand_gate
    spawn { Burl::Serve::CodeLines.forever(gate, printed, false, input: typed, log: log) }
    typed.type("\n")
    wait_until("a code line") { printed.to_s.includes?("code ") && gate.showing? }
    wait_until("the line") { printed.to_s =~ /^code \d{6}  \(\d+s\)$/m }
    log.to_s.should eq("burl-serve: a code shows for 5 minutes, asked at the terminal\n")
    gate.hide!
    wait_until("the end") { printed.to_s.lines.count("no code showing") == 1 }
  end

  it "counts a long pasted line once, and repeats none of it" do
    printed = ShowTerminalOut.new
    typed = TypedTerminal.new
    log = IO::Memory.new
    gate = on_demand_gate
    spawn { Burl::Serve::CodeLines.forever(gate, printed, false, input: typed, log: log) }
    typed.type("hunter2" * 2000 + "\n")
    wait_until("a showing") { gate.showing? }
    sleep 500.milliseconds
    log.to_s.lines.size.should eq(1)
    printed.to_s.should_not contain("hunter2")
    log.to_s.should_not contain("hunter2")
  end

  it "shows none at a line on stdin that is not a terminal" do
    printed = ShowTerminalOut.new
    gate = on_demand_gate
    spawn { Burl::Serve::CodeLines.forever(gate, printed, false, input: PipedInput.new("\n")) }
    wait_until("the hint") { printed.to_s.includes?("run burl-backend code <notebook> to show one") }
    sleep 500.milliseconds
    gate.showing?.should be_false
  end

  it "shows none at Enter where codes are not printed" do
    printed = IO::Memory.new
    typed = TypedTerminal.new
    gate = on_demand_gate
    spawn { Burl::Serve::CodeLines.forever(gate, printed, false, input: typed) }
    typed.type("\n")
    sleep 500.milliseconds
    gate.showing?.should be_false
    printed.to_s.should eq("codes are not printed here; run burl-backend code <notebook> to show one\n")
  end
end
