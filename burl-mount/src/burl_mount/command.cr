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
        usage: burl-mount [--write] NOTEBOOK FOLDER

        Shows the notes of NOTEBOOK as files in FOLDER, an empty folder of
        yours. Without --write the files are read-only and the notebook is
        not changed. With it, a file that is saved changes its note: every
        note can be replaced by any program you run. Stop with Ctrl-C, or
        unmount with: fusermount3 -u FOLDER

        Each file opened is logged in burl's state folder, in mount-reads.log and,
        for a search, mount-search-reads.log.
        TEXT

      def self.run(args : Array(String), out_io : IO = STDOUT, err : IO = STDERR) : Int32
        case args
        when ["--help"], ["-h"]
          out_io.puts USAGE
          0
        when ["--version"]
          out_io.puts "burl-mount #{VERSION}"
          0
        else
          write = args.first? == "--write"
          paths = write ? args[1..] : args
          return usage(err) unless paths.size == 2 && paths.none?(&.starts_with?('-'))
          Tracing.with(err) { serve(paths[0], paths[1], write, err) }
        end
      rescue ex : FuseDevice::Failed | Notebook::Unreadable | Writing::Refused
        err.puts "burl-mount: #{ex.message}"
        1
      rescue ex : Database::NotFoundError
        err.puts "burl-mount: no notebook at #{args.find { |a| !a.starts_with?('-') }}"
        1
      rescue ex : DB::Error | SQLite3::Exception
        err.puts "burl-mount: #{args.find { |a| !a.starts_with?('-') }} is not a notebook that can be read"
        1
      end

      private def self.usage(err : IO) : Int32
        err.puts USAGE
        2
      end

      private def self.serve(path : String, point : String, write : Bool, err : IO) : Int32
        report = ->(text : String) { err.puts "burl-mount: #{text}"; nil }
        # Each refusal comes before anything is mounted or written.
        folder = File.expand_path(point)
        FuseDevice.check_point!(folder)
        writing = Writing.open(path, Paths.state_dir, report) if write
        begin
          notebook = writing ? writing.notebook : Notebook.new(path, report)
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
        report.call("every note in this notebook can be replaced by any program you run")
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
