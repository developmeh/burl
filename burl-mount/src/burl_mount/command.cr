require "burl-backend/burl"
require "./fuse_device"
require "./notebook"
require "./read_log"
require "./server"
require "./tracing"

module Burl
  module Mount
    # `burl-mount NOTEBOOK FOLDER`: shows the notebook's notes as files in
    # the folder until it is unmounted or told to stop.
    module Command
      USAGE = <<-TEXT
        usage: burl-mount NOTEBOOK FOLDER

        Shows the notes of NOTEBOOK as files in FOLDER, an empty folder of
        yours. The files are read-only and the notebook is not changed. Stop
        with Ctrl-C, or unmount with: fusermount3 -u FOLDER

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
          return usage(err) unless args.size == 2 && args.none?(&.starts_with?('-'))
          Tracing.with(err) { serve(args[0], args[1], err) }
        end
      rescue ex : FuseDevice::Failed | Notebook::Unreadable
        err.puts "burl-mount: #{ex.message}"
        1
      rescue ex : Database::NotFoundError
        err.puts "burl-mount: no notebook at #{args[0]}"
        1
      rescue ex : DB::Error | SQLite3::Exception
        err.puts "burl-mount: #{args[0]} is not a notebook that can be read"
        1
      end

      private def self.usage(err : IO) : Int32
        err.puts USAGE
        2
      end

      private def self.serve(path : String, point : String, err : IO) : Int32
        report = ->(text : String) { err.puts "burl-mount: #{text}"; nil }
        notebook = Notebook.new(path, report)
        # Each refusal comes before anything is mounted or written.
        folder = File.expand_path(point)
        notebook.tree
        FuseDevice.check_point!(folder)
        log = ReadLogs.new(Paths.state_dir)
        opened = ->(o : Server::Opened) do
          log.add(o.stable_id, o.version, o.handle, ReadLog::Caller.of(o.pid))
          nil
        end
        server = Server.new(-> { notebook.tree }, LibC.getuid.to_u32, LibBurlMount.getgid,
          opened, report)
        device = FuseDevice.mount(folder)
        {Signal::INT, Signal::TERM, Signal::HUP}.each do |signal|
          signal.trap do
            device.unmount
            Tracing.flush
            exit 0
          end
        end
        begin
          device.serve { |request| server.handle(request) }
        ensure
          device.unmount
        end
        0
      end
    end
  end
end
