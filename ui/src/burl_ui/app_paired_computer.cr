require "burl-backend/burl/serve/sync_record"
require "./app"
require "./error_words"
require "./refusal_words"

module Burl
  module UI
    # What the computer at an address is to the open notebook (REVIEW 2414):
    # paired with it or not, and whether a signed sync with it has finished.
    # The Serve panel's rows, the line under its code field, Pull, Send and
    # Pair all ask here, so they agree.
    @[Part("window")]
    class App
      # A computer the open notebook is paired with, at the address the sync
      # record has for it. `key` is the new key kept for that address, under
      # the root the notebook is linked with.
      record PairedComputer, entry : Burl::Serve::SyncRecord::Entry, key : String do
        def name : String
          entry.name
        end

        # Whether a signed pull, send or sync with that key at that address
        # has finished, in this window or an earlier one.
        def synced? : Bool
          entry.signed.try { |done| done.key == key && App.same_place?(done.url, entry.url) } || false
        end
      end

      # Whether two addresses are one place: the path counts, since a router
      # serves each notebook at its own.
      def self.same_place?(a : String, b : String) : Bool
        place_of(a) == place_of(b)
      end

      private def self.place_of(url : String) : String
        url.strip.lchop("http://").chomp('/')
      end

      # What a Pull, Send or Sync began with: the notebook that was open and
      # the linked computer at `url`. Another notebook can be open when it
      # ends, and what is written down then is this one's.
      record TransferFrom, notebook : String, root : String, name : String, url : String

      # Taken as a transfer starts, from the frame's own fiber. Nil where no
      # linked computer's key is kept for `url`.
      def transfer_from(url : String) : TransferFrom?
        root, name, _key = synced_machine(url) || return nil
        TransferFrom.new(@db.path, root, name, url)
      end

      # The computers read for this notebook, and when.
      @paired_held : {String, Float64, Array(PairedComputer)}? = nil

      # The paired computer that said it does not know this pairing: the
      # notebook, the address and the key it said so under. A code and Pair
      # work there as at any computer that is not paired.
      @pair_unknown : {String, String, String}? = nil

      # The paired computer at `url`, or nil. `fresh` reads it now, which
      # everything that sends something does; a frame takes what was read
      # within `SYNC_TARGET_SECONDS`.
      def paired_computer(url : String, fresh : Bool = false) : PairedComputer?
        return nil if url.strip.empty?
        forget_paired_computers! if fresh
        paired_computers.find { |computer| App.same_place?(computer.entry.url, url) && !pair_unknown?(computer) }
      end

      # For a found row: the paired computer it is, or nil. The row has to
      # state the key kept for its address, and one that has moved from
      # another address is not that computer until a sync there has finished.
      def paired_row(r : Burl::Discovery::Listing::Row) : PairedComputer?
        return nil if r.moved_from
        computer = paired_computer(r.url || r.base_url) || return nil
        computer if r.new_fingerprint == computer.key
      end

      def forget_paired_computers! : Nil
        @paired_held = nil
      end

      private def paired_computers : Array(PairedComputer)
        held = @paired_held
        return held[2] if held && held[0] == @db.path && @elapsed - held[1] < SYNC_TARGET_SECONDS
        found = linked_sync_computers.compact_map do |entry|
          kept_key_of(entry).try { |key| PairedComputer.new(entry, key) }
        end
        @paired_held = {@db.path, @elapsed, found}
        found
      end

      # The new key kept for the address in `entry`, when it is kept under
      # that computer's root. A scenario's computers have no key file.
      private def kept_key_of(entry : Burl::Serve::SyncRecord::Entry) : String?
        return entry.signed.try(&.key) || entry.computer if linked_pinned?
        kept_key_at(entry.url, entry.computer)
      end

      private def kept_key_at(url : String, root : String) : String?
        host = Burl::Serve::KnownHosts.host_of(url) || return nil
        kept = Burl::Serve::KnownHostKeys.entry_for(host) || return nil
        kept.fingerprint if kept.root == root && kept.ended.nil?
      end

      private def pair_unknown?(computer : PairedComputer) : Bool
        said = @pair_unknown || return false
        said[0] == @db.path && App.same_place?(said[1], computer.entry.url) && said[2] == computer.key
      end

      # Reads what a signed request was refused with. Under the key
      # kept for that computer, "unlinked" means it does not know this
      # pairing any more, and a code and Pair work there again. Under another
      # key it is not that computer, or it was set up anew: the line for a
      # changed key is the answer then. Nil when the refusal's own line
      # stands. Nothing is sent here. It is remembered only while the
      # notebook that began the transfer is the open one. `doing` is "Pull",
      # "Send" or "Sync".
      def paired_refusal(from : TransferFrom?, code : Burl::Serve::Client::Credential, ex : Exception, doing : String) : String?
        return nil unless code.is_a?(Burl::Serve::Client::Signed) && ex.is_a?(Burl::Serve::Client::Refused)
        return nil unless ex.refusal == Burl::Serve::Host::REFUSED_UNLINKED # rule:pairunknown
        return nil unless from
        kept = kept_key_at(from.url, from.root) || return nil
        answered = ex.answered_key
        # No key shows behind a web server, and what answers there is taken
        # as that computer, as everywhere at an `https://` address.
        if answered == kept || (answered.nil? && Burl::Serve::Client.https?(from.url)) # rule:pairunknownkey
          @pair_unknown = {from.notebook, from.url, kept} if from.notebook == @db.path # rule:unknownhere
          return nil
        end
        return nil unless answered
        host = Burl::Serve::KnownHosts.host_of(from.url) || return nil
        changed = Burl::Serve::KnownHostKeys.changed(host, kept, answered, Burl::Serve::KnownHostKeys.path)
        error_line(from.url, changed, doing, from.notebook)
      end

      # A pairing or a signed sync of `notebook` with the computer at `url`
      # was done: what it said there of an earlier pairing no longer holds.
      def forget_pair_unknown!(notebook : String, url : String) : Nil
        said = @pair_unknown || return
        @pair_unknown = nil if said[0] == notebook && App.same_place?(said[1], url)
      end

      # What Pull and Send present: this machine's signature at a paired
      # computer, or with the code field empty, and else the code typed.
      # Nil when there is neither.
      def serve_credential(url : String, code : String) : Burl::Serve::Client::Credential?
        return pair_signed_credential(url) if code.empty? || paired_computer(url, fresh: true) # rule:pairedsigns
        code
      end

      # The notebook open when Pair's request went. The answer is to it.
      @pair_asked_in : String? = nil

      def pair_asked_here! : Nil
        @pair_asked_in = @db.path
      end

      def pair_asked_here? : Bool
        @pair_asked_in == @db.path
      end

      # Pair at a computer this notebook is paired with already.
      def already_paired_line(computer : PairedComputer) : String
        "Already paired with #{computer.name}. Nothing was sent. Pull and Send sign for this file, so the code is not used."
      end

      # The first sync after a pairing (REVIEW 2414, Q1 a): the computer's
      # name and the notebook, while the window runs it by itself.
      @pair_first : {String, String}? = nil

      private def pair_first_away? : Bool
        first = @pair_first || return false
        first[1] != @db.path
      end

      # What the panel says of a pairing. A first sync that still runs for
      # another notebook is not this one's to speak of.
      def pair_message_here : String?
        @pair_message unless pair_first_away?
      end

      # Whether the pull that ended was a first sync begun in another
      # notebook. Nothing is said or opened in this one for it.
      def pair_first_ended_away? : Bool
        return false unless pair_first_away? # rule:firstaway
        @pair_first = nil
        pair_say!(nil)
        true
      end

      # Runs that sync, as Pull does: the check, the fetch, then the merge
      # preview. Only with the computer just paired, by signature, and only
      # while the address in the panel is still its own. What the panel then
      # says is the answer.
      def pair_first_pull!(name : String, url : String) : String
        approved = "Pairing approved. Pull and Send now sign instead of asking for a code."
        return approved if transfer_running? || !App.same_place?(pull_address, url)
        return approved unless paired_computer(url, fresh: true)
        @pull_code_field.set("")
        pull_check!
        pull_fetch! if @pull_error.nil?
        if failure = @pull_error
          retire_pull_check!
          return pair_first_stopped(name, failure)
        end
        @pair_first = {name, @db.path}
        pair_first_pulling(name)
      end

      private def pair_first_pulling(name : String) : String
        "Paired with #{name}. Pulling from it by signature to finish pairing; nothing to press."
      end

      # `pair-said:<state>`, for the render scenarios: what the panel says
      # while the first sync runs, once it has finished, when it did not,
      # and for Pair at a computer already paired.
      private def run_pair_said(state : String) : Nil
        @pair_first = {"nixos", @db.path}
        said = case state
               when "pulling" then pair_first_pulling("nixos")
               when "synced"  then pair_first_ended(nil)
               when "stopped" then pair_first_ended(ErrorWords.said(IO::TimeoutError.new, "http://192.168.1.50:8765", "Pull", @db.path))
               when "already"
                 already_paired_line(PairedComputer.new(DiscFixtures.linked.first, DiscFixtures::STUDIO_KEY))
               else raise "no pair-said #{state.inspect}"
               end
        @pair_first = nil
        pair_say!(said || raise "pair-said:#{state} says nothing")
      end

      # The first sync's end, once: what the panel says of it, or nil when
      # the pull was not that one. `failure` is Pull's own line.
      def pair_first_ended(failure : String?) : String?
        name, _notebook = @pair_first || return nil
        @pair_first = nil
        return pair_first_stopped(name, failure) if failure
        "Paired with #{name}, and synced at #{(CLOCK_OVERRIDE || Time.local.to_s("%H:%M"))}. " \
        "Pull and Send sign from now on; no code needed."
      end

      private def pair_first_stopped(name : String, failure : String) : String
        # A Pull's own line for two unrelated notebooks names Get notebook;
        # this sentence quotes the cause.
        failure = @pull_unrelated_cause || failure if failure == GET_PULL_UNRELATED
        "Paired with #{name}, but the first sync did not finish: #{failure.rchop('.')}. Pull to finish."
      end
    end
  end
end
