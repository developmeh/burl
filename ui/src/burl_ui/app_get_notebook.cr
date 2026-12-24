require "./app"

module Burl
  module UI
    class App
      # Getting the notebook a link names into a window with no file: the
      # whole file, to a path chosen beforehand, then the linked note. There
      # is nothing to merge into, so no preview.

      # The address asked, the path its notebook goes to, and the link to
      # follow there. Forgotten when the Serve panel is opened afresh or a
      # notebook is opened.
      @get_into : {String, String, String}? = nil
      # The link to follow once the fetch under way has landed.
      @get_opens : String? = nil

      # Sets the next Pull at `url` to fetch the whole notebook to
      # `destination`. Returns why not, in words for the person, and then
      # nothing is changed.
      def get_notebook_into!(url : String, destination : String) : String?
        if File.info?(destination, follow_symlinks: false)
          return "#{File.basename(destination)} is already there. Choose another name."
        end
        unless File::Info.writable?(File.dirname(destination))
          return "burl cannot write in this folder. Choose another one."
        end
        get_linked_notebook!(url)
        @get_into = @link_search.try { |search| {url, destination, search.url} }
        nil
      end

      private def get_destination_for(url : String) : String?
        return unless @db.in_memory?
        @get_into.try { |at, destination, _| destination if at == url }
      end

      private def get_link_for(url : String) : String?
        @get_into.try { |at, _, link| link if get_destination_for(url) && at == url }
      end

      private def forget_get! : Nil
        @get_into = nil
      end

      # A fetch that lands after another notebook was opened keeps its file
      # and leaves that window as it is.
      private def got_notebook_elsewhere!(path : String) : Nil
        @pull_stage = "ask"
        say_status!("Got #{File.basename(path)}.")
      end

      private def open_got_notebook!(path : String, link : String) : Nil
        @get_into = nil
        @pull_stage = "ask"
        open_database!(path)
        follow_burl_link!(link)
      rescue ex
        @open_log.puts "burl: #{path}: #{ex.class}: #{ex.message}"
        pull_failed_back!(could_not_use_text(path, ex))
      end
    end
  end
end
