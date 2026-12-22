module Burl
  module UI
    # What Pull and Send say about the computer at the typed address beside
    # its answer: the warning at an `https://` address, and the way on at a
    # changed key (plan 2622, CH7 and CH8).
    class App
      # The warning drawn last, for the address, the code field's state and
      # the notebook it was worked out for. It reads files and the database,
      # so once per change rather than once per frame.
      @web_server_warned : { {String, Bool, String}, String? }? = nil

      # The warning under the two fields, or nil when the address is not an
      # `https://` one. With the code field empty at a computer this
      # notebook is not paired with, a code is what a person types next, so
      # it is the warning for a code.
      def web_server_warning : String?
        url = @pull_url_field.text.strip
        return nil unless Burl::Serve::Client.https?(url)
        asked = {url, @pull_code_field.text.strip.empty?, @db.path}
        if (held = @web_server_warned) && held[0] == asked
          return held[1]
        end
        warning = Burl::Serve::Client.web_server_warning(url, code: !(asked[1] && pair_signs_at?(url)))
        @web_server_warned = {asked, warning}
        warning
      end

      private def draw_web_server_warning(left : Int32, row : Int32, text_w : Int32) : Int32
        warning = web_server_warning || return row
        Footer.wrap(warning, text_w, PULL_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          record_region("panel.serve.web-server", left, row, text_w, PULL_LINE_H)
          draw_text(line, left, row, MENU_FONT_SIZE, SERVE_WARNING)
          row += PULL_LINE_H
        end
        row
      end

      # Whether this notebook's signature would go to the computer at `url`
      # with the code field empty: a new key is kept for it, under the root
      # of a machine this notebook is linked with. Writes nothing.
      def pair_signs_at?(url : String) : Bool
        !paired_root_at(url).nil?
      end

      private def paired_root_at(url : String) : Burl::Identity::Root?
        me = link_home || return nil
        host = Burl::Serve::KnownHosts.host_of(url) || return nil
        kept = Burl::Serve::KnownHostKeys.entry_for(host).try(&.root) || return nil
        return nil unless Burl::Identity::Link.linked?(@db.db, me.fingerprint, kept)
        return nil if Burl::Identity::Link.revoked?(@db.db, kept)
        Burl::Identity.root_held(@db.db, kept)
      end

      # Said when a typed code met another key than the one kept for a
      # computer this notebook is paired with: the code was not sent, and
      # the pairing can tell whether the key is that computer's.
      PAIRED_KEY_DIFFERS = "%s has a different key than before. Nothing was sent or fetched. " \
                           "Clear the code and try again, and burl checks whether %s's owner signed the new key."

      # That sentence for `ex`, or nil when it is another failure, no code
      # was typed, or the computer is not paired, where the sentence that
      # names the file and the line stands.
      def paired_key_differs(url : String, code : Burl::Serve::Client::Credential, ex : Exception) : String?
        return nil unless ex.is_a?(Burl::Serve::KnownHosts::Mismatch) && code.is_a?(String)
        root = paired_root_at(url) || return nil
        name = Burl::Identity::Link.display_name(root.name)
        PAIRED_KEY_DIFFERS % {name, name}
      end
    end
  end
end
