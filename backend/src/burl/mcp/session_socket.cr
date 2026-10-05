module Burl
  module MCP
    # The cc-uds inbox socket of the Claude session that launched this
    # process, or none (plan 309, slice 1). Slice 2 sends an answered
    # question there, which is what wakes an idle session.
    #
    # Measured 2026-10-05 off `/proc`, over the seven burl-mcp processes
    # then live: each one's PPID was its Claude session
    # (`.claude-unwrapp`), which owns `/run/user/<uid>/cc-socks/<pid>.sock`,
    # with no wrapper hop between -- `.claude.json` launches the burl-mcp
    # ELF directly. So the walk looks at the parent first, and goes no
    # further than `depth` hops.
    #
    # A socket *file* named for a pid is not proof that the pid owns it:
    # the same measurement found `1609777.sock` with no process 1609777, a
    # session that died without removing it, and a pid can be reused. So
    # ownership is proved, not read off the name: the path must be bound
    # (it is listed in `net/unix`, which a stale file is not), and the
    # inode it is bound to must be held open in the candidate's own fds,
    # which a reused pid cannot do. No `kill -0` anywhere -- it cannot tell
    # "not yours" from "gone".
    #
    # `proc` and `dir` are injectable so a spec can build a whole process
    # table under a temp directory (`backend/spec/session_socket_spec.cr`).
    struct SessionSocket
      # How many ancestors are tried: the parent only (coordinator's
      # ruling, 2026-10-05). Every measured launch needs no more, and going
      # further would be wrong, not just unneeded: a scratch burl-mcp an
      # agent starts from its Bash tool is burl-mcp -> bash -> Claude, and
      # walking up would hand it that session's socket, so slice 2 would
      # wake the session for a process it never launched as its server.
      # The trade: a wrapper hop added to the launch later (a script, a
      # `nix run`) resolves to none and announces nothing, which the
      # initialize line on stderr shows.
      DEPTH = 1

      # The socket, when the parent was proved to own one.
      getter path : String?
      # Who owns it, when there is one: "9726 (.claude-unwrapp) owns
      # /run/user/1000/cc-socks/9726.sock".
      getter owner : String?
      # Why there is none, when there is none: a short lowercase phrase
      # with no trailing period, e.g. "3497 (bash): /run/.../3497.sock is
      # absent". Exactly one of `path` and `reason` is set -- the shape
      # `burl_question_ask` reports as `announce: {socket, reason}` (agreed
      # with plan 308's MCP lane, 2026-10-05).
      getter reason : String?

      def initialize(@path : String?, @owner : String?, @reason : String?)
      end

      # One line for stderr: the owner, or "none: " and why.
      def describe : String
        owner || "none: #{reason}"
      end

      def self.resolve(proc : String = "/proc", dir : String = default_dir,
                       pid : Int64 = Process.pid, depth : Int32 = DEPTH,
                       hint : String? = ENV["CLAUDE_CODE_MESSAGING_SOCKET"]?) : SessionSocket
        bound = bound_sockets(proc)
        why = [] of String
        current = pid
        depth.times do
          parent = parent_of(proc, current)
          if parent.nil? || parent <= 1
            why << "no parent past #{current}"
            break
          end
          label = "#{parent} (#{comm_of(proc, parent) || "?"})"
          candidates(dir, parent, hint).each do |name|
            if !(inodes = bound[name]?)
              why << "#{label}: #{name} is #{File.exists?(name) ? "not bound (stale)" : "absent"}"
            elsif inodes.none? { |inode| holds?(proc, parent, inode) }
              why << "#{label}: #{name} is bound, but not by #{parent}"
            else
              return new(name, "#{label} owns #{name}", nil)
            end
          end
          current = parent
        end
        new(nil, nil, why.join("; "))
      end

      # Where the parent's socket may be: `<dir>/<pid>.sock` first, then
      # the path Claude Code exported to its children, when that is
      # somewhere else. Claude Code binds `/tmp/cc-socks-<uid>/<pid>.sock`
      # when the runtime-dir path would pass 103 bytes, and
      # `--messaging-socket-path` names any path at all (cc-uds README;
      # burl-ff, 2026-10-05), so the name alone misses both.
      #
      # **The variable is a hint and never proof.** Every child inherits
      # it: an agent's Bash tool does, so a burl-mcp started from that
      # shell carries the session's path too. It is held to the same test
      # as the name -- bound, and its inode in the *parent's* fds -- which
      # that shell's burl-mcp fails, its parent being the shell.
      private def self.candidates(dir : String, parent : Int64, hint : String?) : Array(String)
        named = File.join(dir, "#{parent}.sock")
        hint.nil? || hint.empty? || hint == named ? [named] : [named, hint]
      end

      # `$XDG_RUNTIME_DIR/cc-socks`, where cc-uds puts one socket per
      # Claude session, named for its pid.
      def self.default_dir : String
        runtime = ENV["XDG_RUNTIME_DIR"]? || "/run/user/#{LibC.getuid}"
        File.join(runtime, "cc-socks")
      end

      # Every bound unix socket path, to the inodes listed under it:
      # `net/unix`'s 7th column, and the 8th when there is one.
      #
      # **A path can be listed more than once, and only one line is the
      # listener** (burl-ff, measured 2026-10-05). A connection the session
      # has not yet accepted shows as a second line under the same path,
      # state 02 and inode 0, beside the listener's state 01 and real
      # inode. Keeping one inode per path let whichever line came last
      # win, so one pending connection made the session's own socket
      # read "bound, but not by" it -- and the ask was not held, or the
      # answer not sent, in silence. So every inode is kept, an inode of
      # 0 is no socket anybody holds and is skipped, and the caller asks
      # whether ANY of them is in the parent's fds.
      private def self.bound_sockets(proc : String) : Hash(String, Array(String))
        found = {} of String => Array(String)
        File.each_line(File.join(proc, "net", "unix")) do |line|
          fields = line.split
          next unless fields.size >= 8 && fields[6].each_char.all?(&.ascii_number?)
          next if fields[6] == "0"
          (found[fields[7]] ||= [] of String) << fields[6]
        end
        found
      rescue File::Error
        found || {} of String => Array(String)
      end

      # The PPID, read after the last `)` of `stat`: the comm before it
      # may itself hold spaces and parentheses.
      private def self.parent_of(proc : String, pid : Int64) : Int64?
        stat = File.read(File.join(proc, pid.to_s, "stat"))
        close = stat.rindex(')') || return nil
        stat[(close + 1)..].split[1]?.try(&.to_i64?)
      rescue File::Error
        nil
      end

      private def self.comm_of(proc : String, pid : Int64) : String?
        File.read(File.join(proc, pid.to_s, "comm")).chomp
      rescue File::Error
        nil
      end

      private def self.holds?(proc : String, pid : Int64, inode : String) : Bool
        want = "socket:[#{inode}]"
        Dir.each_child(File.join(proc, pid.to_s, "fd")) do |fd|
          return true if (File.readlink(File.join(proc, pid.to_s, "fd", fd)) rescue nil) == want
        end
        false
      rescue File::Error
        false
      end
    end
  end
end
