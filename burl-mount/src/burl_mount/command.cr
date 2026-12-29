require "burl-backend/burl"
require "./fuse_device"
require "./notebook"
require "./read_log"
require "./saving"
require "./server"
require "./tracing"

module Burl
  module Mount
    # `burl-mount NOTEBOOK FOLDER`: shows the notebook's notes as files in
    # the folder until it is unmounted or told to stop.
    module Command
      USAGE = <<-TEXT
        usage: burl-mount [--write] [--note ID] NOTEBOOK FOLDER

        Shows the notes of NOTEBOOK as files in FOLDER, an empty folder of
        yours. Without --write the files are read-only and the notebook is
        not changed. With it, a file that is saved changes its note: every
        note can be replaced by any program you run. With --note, only the note
        of that id and what is under it is shown or saved. Stop with Ctrl-C, or
        unmount with: fusermount3 -u FOLDER

        Each file opened is logged in burl's state folder, in mount-reads.log and,
        for a search, mount-search-reads.log.
        TEXT

      # What the command line asked for.
      private record Asked, path : String, point : String, write : Bool, part : String?

      def self.run(args : Array(String), out_io : IO = STDOUT, err : IO = STDERR) : Int32
        path = ""
        case args
        when ["--help"], ["-h"]
          out_io.puts USAGE
          0
        when ["--version"]
          out_io.puts "burl-mount #{VERSION}"
          0
        else
          asked = parse(args)
          return usage(err) unless asked
          path = asked.path
          Tracing.with(err) { serve(asked, err) }
        end
      rescue ex : FuseDevice::Failed | Notebook::Unreadable | Writing::Refused
        err.puts "burl-mount: #{ex.message}"
        1
      rescue ex : Database::NotFoundError
        err.puts "burl-mount: no notebook at #{path}"
        1
      rescue ex : DB::Error | SQLite3::Exception
        err.puts "burl-mount: #{path} is not a notebook that can be read"
        1
      end

      private def self.parse(args : Array(String)) : Asked?
        rest = args.dup
        write = false
        part = nil.as(String?)
        while rest.first?.try(&.starts_with?('-'))
          case rest.shift
          when "--write" then write = true
          when "--note"  then return nil unless part = rest.shift?
          else                return nil
          end
        end
        return nil unless rest.size == 2 && rest.none?(&.starts_with?('-'))
        Asked.new(rest[0], rest[1], write, part)
      end

      private def self.usage(err : IO) : Int32
        err.puts USAGE
        2
      end

      # A note's id, or its `burl://note/` link.
      private def self.note_id(given : String?) : String?
        return nil unless given
        id = given.lchop("burl://note/")
        return id if id.matches?(Notebook::STABLE_ID)
        raise Writing::Refused.new("--note takes a note's id: 32 hex digits, or its " \
                                   "burl://note/ link")
      end

      private def self.serve(asked : Asked, err : IO) : Int32
        path, write = asked.path, asked.write
        part = note_id(asked.part)
        report = ->(text : String) { err.puts "burl-mount: #{text}"; nil }
        # Each refusal comes before anything is mounted or written.
        folder = File.expand_path(asked.point)
        FuseDevice.check_point!(folder)
        writing = Writing.open(path, Paths.state_dir, report, part) if write
        begin
          notebook = writing ? writing.notebook : Notebook.new(path, report, part: part)
          if part && !notebook.tree.note(part)
            raise Writing::Refused.new("no note with that id in #{path}")
          end
          notebook.tree
          show(notebook, folder, saving(path, writing, report), report)
        ensure
          writing.try(&.close)
        end
        0
      end

      private def self.saving(path : String, writing : Writing?,
                              report : String ->) : Draft::Hooks?
        return nil unless writing
        state = Paths.state_dir
        given = Given.new(Given.path(Saving.given_dir(state), path), boot: Saving.boot,
          alive: ->(o : Given::Owner) { Saving.alive?(o) })
        keeper = NotSaved.new(state, File.realpath(path), report)
        keeper.sweep
        whose = "every note in this notebook"
        whose = "the note given to --note and every one under it" if writing.part
        report.call("#{whose} can be replaced by any program you run")
        Saving.hooks(writing, given, keeper, report, ->(tid : UInt32) { ReadLog::Caller.of(tid) })
      end

      private def self.show(notebook : Notebook, folder : String, saving : Draft::Hooks?,
                            report : String ->) : Nil
        log = ReadLogs.new(Paths.state_dir)
        opened = ->(o : Server::Opened) do
          log.add(o.stable_id, o.version, o.handle, ReadLog::Caller.of(o.pid))
          nil
        end
        server = Server.new(-> { notebook.tree }, LibC.getuid.to_u32, LibBurlMount.getgid,
          opened, report, saving)
        device = FuseDevice.mount(folder, write: !saving.nil?)
        {Signal::INT, Signal::TERM, Signal::HUP}.each do |signal|
          signal.trap do
            device.unmount
            server.abandon
            Tracing.flush
            exit 0
          end
        end
        begin
          device.serve { |request| server.handle(request) }
        ensure
          device.unmount
          server.abandon
        end
      end
    end
  end
end
