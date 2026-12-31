module Burl
  # The `burl-backend` that builds a served fork in a child process (plan
  # 1507, BUG syncfreeze), for the app and the router alike: a fork build is
  # seconds with no yield in it, and built in the app it held one frame for
  # 17.3 s. No requires.
  module ForkExe
    # `BURL_BACKEND` when it is set, and then only that: one that is not
    # executable (say `none`) is nil, so a run can ask for the build in this
    # process. Otherwise one beside this executable, then `PATH`. nil when
    # none is found, and the host builds in this process.
    def self.find : String?
      if named = ENV["BURL_BACKEND"]?.presence
        return File.executable?(named) ? named : nil
      end
      beside = Process.executable_path.try { |exe| File.join(File.dirname(exe), "burl-backend") }
      return beside if beside && File.executable?(beside)
      Process.find_executable("burl-backend")
    end
  end
end
