require "../private_temp"

module Burl
  module Serve
    # The snapshot `GET /burl` serves, kept beside `host.cr` so that file
    # stays under the 500-line shape limit.
    class Host
      # A snapshot of the notebook, open for reading and with no name left
      # on disk. It is written into a directory under `@spool` that only
      # this user can enter, and the directory is removed once the file is
      # open, so the snapshot has a reader and no name: nothing has to
      # remember to clean it up, and a crash cannot leave it behind.
      private def open_snapshot : File
        Burl::PrivateTemp.within(@spool, "snapshot.burl", "burl-serve") do |path|
          @database.publish_snapshot_to(path)
          File.open(path, "rb")
        end
      end
    end
  end
end
