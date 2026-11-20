require "./version"
require "./svg_child"

module Burl
  module UI
    # The flags `ui.cr` answers before anything else happens -- before the
    # window, before the database, before raylib is touched at all -- that
    # need nothing of `ui.cr` itself. (`--help` stays there: its text names
    # the app's shortcuts.)
    module EarlyFlags
      def self.handle!(argv : Array(String)) : Nil
        # Plan 418 slice 2: `burl-ui --svg-worker` is the SVG child this
        # binary starts for itself (`SvgChild`). It draws pictures over its
        # stdin and stdout and never opens a window.
        SvgChild.serve_if_asked!(argv)
        # `burl-ui --version` on a machine with no display has to answer:
        # "which version is installed" is the first question a packaged
        # build gets asked and the last one that should need a GPU.
        return unless argv.includes?("--version") || argv.includes?("-v")
        puts "burl-ui #{VERSION}"
        exit 0
      end
    end
  end
end
