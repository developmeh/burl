module Burl
  module UI
    # "293 B", "5 KB", "5.2 MB": what a held fork takes, in the app's panel
    # and in the router window.
    def self.held_fork_size(bytes : Int64) : String
      if bytes < 1024
        "#{bytes} B"
      elsif bytes < 1024 * 1024
        "#{(bytes / 1024.0).round.to_i} KB"
      else
        "#{(bytes / (1024.0 * 1024)).round(1)} MB"
      end
    end
  end
end
