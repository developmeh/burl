require "./jobs"

module Burl
  module UI
    module RouterWindow
      # One fork a notebook holds for a phone, as a card of the Held forks page words it (the app's own panel, `app_held_forks.cr`):
      # the note's own title, when it was served and whether it drained, and what forgetting it frees.
      struct HeldCard
        getter copy_id : String
        getter title : String
        getter served_line : String
        # nil until the service has said, which takes long on a large notebook.
        property bytes : Int64?

        def initialize(@copy_id : String, @title : String, @served_line : String, @bytes : Int64?)
        end

        # The separator is " . ", as the rest of this window writes one: the window's font draws the app's middle dot as a hyphen.
        def self.of(fork : Burl::Router::HeldFork) : HeldCard
          drained = fork.consumed_at.try { |at| "drained #{stamp(at)}" } || "never drained"
          new(fork.copy_id, title_of(fork.note), "served #{stamp(fork.created_at)} . #{drained}", fork.bytes)
        end

        # The note's own title, without the quotes `Fork.note_of` puts round it and without its "(not in this
        # notebook now)" tail. A fork whose note cannot be read is "a fork".
        def self.title_of(note : String?) : String
          return "a fork" unless note
          return note unless note.starts_with?('"')
          close = note.rindex('"')
          close && close > 0 ? note[1...close] : note
        end

        # "2026-11-19 20:31" from the stored stamp.
        def self.stamp(at : String) : String
          at[0, 16].tr("T", " ")
        end

        def holds_line(newest : Bool) : String
          line = if size = @bytes
                   "holds #{HeldForksPage.size_text(size)}"
                 else
                   "holds: #{HeldForksPage::COUNTING}"
                 end
          newest ? "#{line} . #{HeldForksPage::NEWEST}" : line
        end
      end

      # The Held forks page of one notebook (plan 1702; frames router-9d to router-9f): the forks it holds for a
      # phone, newest first, each with Forget, and the question Forget asks first. It is `burl-backend forks` and
      # `forget` without the command line, as the app's panel is, over the control socket. Plain Crystal with no
      # raylib.
      class HeldForksPage
        TITLE = "Forks held for"
        INTRO = "Forks served to a phone, newest first. Each keeps its notes from being freed here until it is " \
                "forgotten. A phone's next Sync retires the fork it holds; one a phone lost stays until you forget it."
        EMPTY      = "No forks are held for a phone."
        EMPTY_HINT = "A phone's pull makes one; its next Sync retires it."
        NEWEST     = "the newest: a phone likely holds it"
        COUNTING   = "counting..."
        # How long the job waits for the sizes: the window does not wait at all.
        SIZES_TIMEOUT = 2.minutes

        getter notebook : String
        getter cards : Array(HeldCard)
        # The card a Forget is being asked about, by index.
        getter confirming : Int32?
        # What the service said when it did not allow a press; and a plain notice that one went but changed nothing.
        getter error : String?
        getter notice : String?

        def initialize(@notebook : String, @cards : Array(HeldCard) = [] of HeldCard, @confirming : Int32? = nil,
                       @error : String? = nil, *, @jobs : Jobs = Jobs.new)
          # The sizes known so far, by copy id and by whether it had drained.
          @sizes = {} of {String, String?} => Int64
          # Which count the page waits for: an earlier one lands nowhere.
          @look = 0
          @counting = false
          # A count the service did not answer is not asked again until a Forget.
          @failed = false
        end

        def self.read(notebook : String, client : Burl::Router::Control::Client, jobs : Jobs = Jobs.new) : HeldForksPage
          page = new(notebook, jobs: jobs)
          page.reload!(client)
          page
        end

        # The list again, from the service, without the sizes, which it answers
        # at once; raises what the service raises. A fork whose size is not known
        # yet has it counted by a job (`#count!`).
        def reload!(client : Burl::Router::Control::Client) : Nil
          rows = Array(Burl::Router::HeldFork).from_json(client.call("forks", {"name" => @notebook, "sizes" => "no"}).to_json)
          @cards = rows.map do |fork|
            card = HeldCard.of(fork)
            card.bytes ||= @sizes[{fork.copy_id, fork.consumed_at}]?
            card
          end
          count!(client, rows) if @cards.any?(&.bytes.nil?) && !@counting && !@failed
        end

        # Asks for the sizes off the frame: the job waits for them, and the
        # window draws meanwhile. They land on the cards by copy id.
        private def count!(client : Burl::Router::Control::Client, rows : Array(Burl::Router::HeldFork)) : Nil
          @counting = true
          look = @look
          name = @notebook
          asker = client.waiting(SIZES_TIMEOUT)
          @jobs.submit(Jobs::HELD_SIZES) do
            begin
              sized = Array(Burl::Router::HeldFork).from_json(asker.call("forks", {"name" => name}).to_json)
              -> { counted!(look, sized) }
            rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
              said = ex.message.to_s
              -> { count_failed!(look, said) }
            end
          end
        end

        private def counted!(look : Int32, sized : Array(Burl::Router::HeldFork)) : Nil
          return unless look == @look
          @counting = false
          sized.each do |fork|
            fork.bytes.try { |bytes| @sizes[{fork.copy_id, fork.consumed_at}] = bytes }
          end
          @cards.each_with_index do |card, i|
            next unless found = sized.find { |fork| fork.copy_id == card.copy_id }
            card.bytes = found.bytes
            @cards[i] = card
          end
        end

        private def count_failed!(look : Int32, said : String) : Nil
          return unless look == @look
          @counting = false
          @failed = true
          @error = said
        end

        def ask(index : Int32) : Nil
          @confirming = index if @cards[index]?
        end

        def cancel : Nil
          @confirming = nil
        end

        def question : String
          "Forget the fork of “#{confirmed.try(&.title)}”?"
        end

        def question_body : String
          size = confirmed.try(&.bytes)
          frees = size ? "It frees #{HeldForksPage.size_text(size)} here." : "It frees the space only this fork uses here."
          "#{frees} If a phone still holds this copy, its next Sync still sends its answers home " \
          "and pulls a new fork. Forgetting cannot be undone."
        end

        # Forgets the fork asked about, and reads the list again. A fork already gone says so; a sentence from the
        # service stays on the page and changes nothing.
        def forget!(client : Burl::Router::Control::Client) : Bool
          card = confirmed || return false
          @confirming = nil
          @error = nil
          @notice = nil
          answer = client.call("forget-fork", {"name" => @notebook, "copy" => card.copy_id})
          @notice = "That fork is already gone" unless answer["forgot"].as_bool
          # What the others hold may have changed with it.
          @sizes.clear
          @look += 1
          @counting = false
          @failed = false
          reload!(client)
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @error = ex.message.to_s
          false
        end

        # "293 B", "5 KB", "5.2 MB": what the app's panel says a fork holds.
        def self.size_text(bytes : Int64) : String
          if bytes < 1024
            "#{bytes} B"
          elsif bytes < 1024 * 1024
            "#{(bytes / 1024.0).round.to_i} KB"
          else
            "#{(bytes / (1024.0 * 1024)).round(1)} MB"
          end
        end

        private def confirmed : HeldCard?
          @confirming.try { |index| @cards[index]? }
        end
      end
    end
  end
end
