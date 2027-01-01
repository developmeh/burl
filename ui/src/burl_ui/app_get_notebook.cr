require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # Getting a whole notebook from another computer: the file, to a path
      # chosen beforehand, then opened here, at the linked note when a link
      # asked for it. Nothing is merged, so no preview.

      # The address asked, the path its notebook goes to, and the link to
      # follow there. Forgotten when the Serve panel is opened afresh or a
      # notebook is opened.
      @get_into : {String, String, String?}? = nil
      # The link to follow once the fetch under way has landed.
      @get_opens : String? = nil
      # What "Get notebook..." was last pressed on: the address, the name the
      # picker offers and the computer named there.
      @get_asked : {String, String, String, String}? = nil
      # Whether the computer asked wants a code: not where it is paired with
      # this one.
      @get_needs_code : Bool = true

      # The picker's title and its button.
      GET_TITLE = "Get notebook"
      # How much of a stated name is offered for a file.
      GET_STEM_MAX = 64

      # A file name made of what another computer calls its notebook: no
      # folder, no leading dot, nothing a name cannot show.
      def self.bare_file_stem(stated : String) : String
        kept = stated.chomp(RaylibWidgets::FileBrowser::EXTENSION).each_char.map do |c|
          c.alphanumeric? || c.in?(' ', '.', '_', '-', '(', ')', '+') ? c : '-'
        end.join
        bare = kept.lstrip(" .-")[0, GET_STEM_MAX].rstrip(" .-")
        bare.empty? ? "notebook" : bare
      end

      # A press on "Get notebook...": burl's save picker, the notebook's name
      # filled in, in the folder of the notebook last open.
      private def ask_where_to_get!(url : String) : Nil
        return unless computer = @link_search.try(&.found).try(&.computers.find { |c| c.base_url == url })
        get_from!(url, computer.name, computer.address)
      end

      private def get_stem : String
        @get_asked.try(&.[1]) || "notebook"
      end

      # The line under the Name field: why nothing can be written there, or
      # what the button will do.
      private def get_where_hint(path : String?) : String
        return "type a name for what to write here" unless path
        get_refusal(path) || "gets the whole notebook from #{@get_asked.try(&.[2])}"
      end

      private def get_where_confirmed!(path : String) : Nil
        return unless url = @get_asked.try(&.[0])
        if refusal = get_refusal(path)
          return browse_failed!(refusal)
        end
        @actions["escape"].call # the picker shut, as Cancel shuts it
        get_notebook_into!(url, path)
      end

      # Sets the next Pull at `url` to fetch the whole notebook to
      # `destination`. Returns why not, in words for the person, and then
      # nothing is changed.
      def get_notebook_into!(url : String, destination : String) : String?
        if refusal = get_refusal(destination)
          return refusal
        end
        # A link's window asks for the notebook its link names; any other
        # window takes what is at the address.
        search = @link_search if @db.in_memory?
        hint_link_pull!(url, search.try(&.hint))
        @actions["serve"].call
        fill_pull_address!(url)
        pull_focus_code!
        @get_into = {url, destination, search.try(&.url)}
        @get_needs_code = pair_signed_credential(url).nil?
        nil
      end

      private def get_refusal(destination : String) : String?
        if File.info?(destination, follow_symlinks: false)
          return "#{File.basename(destination)} is already there. Choose another name."
        end
        return if File::Info.writable?(File.dirname(destination))
        "burl cannot write in this folder. Choose another one."
      end

      # The code step names a notebook and a computer in their own words,
      # and what to do comes after them: none of it may be cut.
      SERVE_CODE_MAX_LINES = 8

      # The first sentence in lines; at the code step a name with no spaces
      # is broken inside, as in the list row.
      def self.serve_intro_wrap(text : String, width : Int32, code_step : Bool,
                                &measure : String -> Int32) : Array(String)
        lines = code_step ? SERVE_CODE_MAX_LINES : SERVE_INTRO_MAX_LINES
        Footer.wrap(text, width, lines, break_words: code_step) { |s| measure.call(s) }
      end

      # What the Serve panel says in place of its usual first sentence while
      # a code is all that "Get notebook..." still needs.
      private def get_code_line : String?
        return unless @get_needs_code && get_destination_for(pull_address)
        return unless asked = @get_asked
        _, _, computer, notebook = asked
        "To get #{get_quoted(notebook)}, press Show a code on \"#{computer}\", type that code here and press Get."
      end

      # Whether Enter presses Pull: in the code field, while getting.
      private def get_enter? : Bool
        @pull_focus == "code" && !get_destination_for(pull_address).nil?
      end

      private def get_destination_for(url : String) : String?
        @get_into.try { |at, destination, _| destination if at == url }
      end

      private def get_link_for(url : String) : String?
        @get_into.try { |at, _, link| link if get_destination_for(url) && at == url }
      end

      private def forget_get! : Nil
        @get_into = nil
      end

      # The fetch starting now: the computer named and whether a code was
      # needed, when it is a get.
      private def get_landing!(url : String, code : Burl::Serve::Client::Credential, getting : Bool) : Nil
        computer = @get_asked.try(&.[2]) || @pull_origin || url
        @get_landing = getting ? {computer, url, !code.is_a?(Burl::Serve::Client::Signed)} : nil
      end

      private def take_get_landing! : {String, String, Bool}?
        landing = @get_landing
        @get_landing = nil
        landing
      end

      # For `pin_get!`: a get waiting for its code, or fetching.
      private def pin_get_into!(url : String, destination : String) : Nil
        @get_into = {url, destination, nil}
        @get_needs_code = true
      end

      private def pin_get_landing!(computer : String, url : String) : Nil
        @get_landing = {computer, url, true}
      end

      # A fetch that lands after another notebook was opened keeps its file
      # and leaves that window as it is.
      private def got_notebook_elsewhere!(path : String) : Nil
        pull_asks_again!
        say_status!("Got #{File.basename(path)}.")
      end

      private def open_got_notebook!(path : String, link : String?, landing : {String, String, Bool}) : Nil
        @get_into = nil
        pull_asks_again!
        open_database!(path)
        follow_burl_link!(link) if link
        computer, url, coded = landing
        offer_pairing!(computer, url) if coded && @db.path == path
      rescue ex
        @open_log.puts "burl: #{path}: #{ex.class}: #{ex.message}"
        pull_failed_back!(could_not_use_text(path, ex))
      end
    end
  end
end
