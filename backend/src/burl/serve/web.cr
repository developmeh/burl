require "html"
require "../attachment"
require "../html_export"
require "./blobs"

module Burl
  module Serve
    # The HTML chrome `Host` adds for #437: the code-entry page nobody is
    # authenticated to see past, and the one fragment `Burl::HtmlExport`
    # was never asked to render -- an attachments list wired to
    # `/file/<hash>` -- inserted into a note's own page rather than
    # reimplemented as a second document renderer. Everything that *is* a
    # document (the index, a note's markup, the shared page chrome) stays
    # `HtmlExport`'s; this module only adds what a static export on disk
    # never needed: a login form, and a list of files a static export
    # would have had to copy alongside itself instead of linking.
    #
    # No dependency on `Host` in either direction -- the file prefix a
    # link is built from is a parameter, not a shared constant, so this
    # file can be required (and specced) without pulling in the server
    # that happens to be its only caller today.
    module Web
      # `POST` target for the code-entry form. Named once so the form
      # markup here and `Host`'s route match against the same string
      # rather than two copies of `"/session"` drifting apart.
      SESSION_ROUTE = "/session"

      # The unauthenticated root: a title, the previous attempt's
      # refusal if there was one, and a form that posts the code as a
      # request *body* field rather than a query parameter --
      # `Host::CODE_HEADER`'s own comment is why a query string is the
      # one place this must not go: it lands in proxy logs, shell
      # history and the browser's own address bar, and a POST body
      # reaches none of them.
      #
      # `type="text"`, not `type="password"` -- the code is read *aloud*
      # off another screen (`app_serve.cr`'s own instruction line), not
      # recalled from memory, and masking it would only make a mistyped
      # digit harder to catch before submitting.
      def self.login_page(error : String? = nil) : String
        body = String.build do |io|
          io << "<h1>Enter the code</h1>\n"
          io << "<p class=\"burl-meta\">Read the six-digit code off the host's screen.</p>\n"
          io << "<p class=\"burl-error\">" << HTML.escape(error) << "</p>\n" if error
          io << "<form method=\"post\" action=\"" << SESSION_ROUTE << "\" class=\"burl-login\">\n"
          io << "<input type=\"text\" name=\"code\" inputmode=\"numeric\" pattern=\"[0-9]*\" "
          io << "autocomplete=\"off\" autofocus maxlength=\"6\" placeholder=\"123456\">\n"
          io << "<button type=\"submit\">Enter</button>\n"
          io << "</form>\n"
        end
        HtmlExport.document("Serve this database", body)
      end

      # The fragment `HtmlExport.render_page`'s `extra` inserts into a
      # note's own page: one `<li>` per attachment, a working
      # `/file/<hash>` link wherever the bytes can be named by hash, and
      # plain text where they cannot. Empty for a note with no
      # attachments, so `render_page`'s `extra` is a true no-op rather
      # than an empty `<nav>` every page would otherwise carry.
      #
      # `file_prefix` is `Host::FILE_PREFIX`, passed rather than named,
      # per this module's header.
      def self.attachments_fragment(list : Array(Attachment), blobs : Blobs, file_prefix : String) : String
        return "" if list.empty?
        String.build do |io|
          io << "<nav class=\"burl-attachments\"><h2>Attachments</h2>\n<ul>\n"
          list.each do |attachment|
            label = HTML.escape(attachment.filename)
            if hash = attachment_hash(attachment, blobs)
              io << "<li><a href=\"" << file_prefix << hash << "\">" << label << "</a></li>\n"
            else
              io << "<li>" << label << " (not available over this connection)</li>\n"
            end
          end
          io << "</ul>\n</nav>\n"
        end
      end

      # The one hash `#attachments_fragment` needs per row, routed to
      # whichever tier actually has one -- `Blobs`' own asymmetry
      # (#333, #337): tier 2 already carries `files.content_hash` and
      # answers for free; tier 1 has none stored and is hashed on the
      # spot by `Blobs#hash_for_sqlar_name?`; a shortcut's bytes were
      # never in this `.burl` at all, and `Blobs` refuses those on
      # purpose (its own header says why) rather than reading the
      # host's filesystem to answer for one.
      private def self.attachment_hash(attachment : Attachment, blobs : Blobs) : String?
        case attachment.kind
        in Attachment::Kind::Chunked  then blobs.attachments.content_hash(attachment)
        in Attachment::Kind::Sqlar    then blobs.hash_for_sqlar_name?(attachment.sqlar_name)
        in Attachment::Kind::Shortcut then nil
        end
      end
    end
  end
end
