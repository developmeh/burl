require "html"
require "../html_export"
require "../import"

module Burl
  module Serve
    # The HTML chrome `Host` adds for #437, corrected the same day by
    # Paul once he opened it (ADR-0034 §12's 2026-09-07 amendment): a
    # code-entry page nobody is authenticated to see past, and, once
    # admitted, a page for *moving* the notebook rather than reading it
    # a second way -- a download link and an upload form, and a result
    # page for what the upload's drain did. `HtmlExport.document` is the
    # one thing reused from that module (the shared chrome and
    # stylesheet); nothing here renders a note's own markup any more.
    #
    # No dependency on `Host` in either direction -- constants and
    # parameters rather than a shared reference, so this file can be
    # required (and specced) without pulling in the server that happens
    # to be its only caller today.
    module Web
      # `POST` target for the code-entry form. Named once so the form
      # markup here and `Host`'s route match against the same string
      # rather than two copies of `"/session"` drifting apart.
      SESSION_ROUTE = "/session"

      # Where the home page's import link points (#520). `Host` answers it
      # with a 302 into `burl://import/...`, minting the token at the
      # click; see `Host#serve_import_link`.
      IMPORT_LINK_ROUTE = "/import-link"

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
      def self.login_page(error : String? = nil, mount : String = "") : String
        body = String.build do |io|
          io << "<h1>Enter the code</h1>\n"
          io << "<p class=\"burl-meta\">On the computer that shares this notebook, press Show a code. Then type the six digits here.</p>\n"
          io << "<p class=\"burl-error\">" << HTML.escape(error) << "</p>\n" if error
          io << "<form method=\"post\" action=\"" << mount << SESSION_ROUTE << "\" class=\"burl-login\">\n"
          io << "<input type=\"text\" name=\"code\" inputmode=\"numeric\" pattern=\"[0-9]*\" "
          io << "autocomplete=\"off\" autofocus maxlength=\"6\" placeholder=\"123456\">\n"
          io << "<button type=\"submit\">Enter</button>\n"
          io << "</form>\n"
        end
        HtmlExport.document("Serve this database", body, scripts: false)
      end

      # A browser's sign-in on a router, waiting for Allow (plan 2583, PF4;
      # REVIEW 2558, f2-browser-sign-in): its two words, to be matched on the
      # router's card. It reloads itself every 3 seconds, so it goes on to
      # the notebook's page once allowed. Browsers honor a refresh `meta`
      # in the body as in the head.
      def self.sign_in_waiting_page(notebook : String, host : String, words : String, mount : String = "") : String
        body = String.build do |io|
          io << "<meta http-equiv=\"refresh\" content=\"3; url=" << HTML.escape(mount) << "/\">\n"
          io << "<h1>Waiting for Allow</h1>\n"
          io << "<p class=\"burl-meta\">" << HTML.escape(notebook) << " on " << HTML.escape(host) << "</p>\n"
          io << "<p>This browser's words:</p>\n"
          io << "<p><strong>" << HTML.escape(words) << "</strong></p>\n"
          io << "<p>Allow on the router only if it shows these words.</p>\n"
          io << "<p class=\"burl-meta\">This page goes on by itself after Allow.</p>\n"
        end
        HtmlExport.document("Waiting for Allow", body, scripts: false)
      end

      # The authenticated `/` (#448): what replaces the browsable index
      # #437 first built. A download link for the snapshot `GET /burl`
      # already streams -- its own `Content-Disposition` filename is
      # what makes a plain `<a>` land as something sensible rather than
      # a file named `burl` -- and a form that posts a `.burl` straight
      # to `POST /receive`.
      #
      # `enctype="multipart/form-data"` is what makes this an ordinary
      # HTML file-upload form rather than something a browser cannot
      # produce; `Host#serve_receive`'s own comment says how the same
      # route also answers a raw request body for `curl`/API callers,
      # and how the response shape follows which one arrived.
      def self.home_page(database_filename : String, mount : String = "") : String
        name = HTML.escape(database_filename)
        body = String.build do |io|
          io << "<h1>" << name << "</h1>\n"
          # #520, above the download and in addition to it -- a device
          # without burl installed still needs the file. The second line
          # is #149's promise stated where the click happens: the link
          # opens burl and burl asks; nothing is merged by following it.
          if mount.empty?
            io << "<p><a href=\"" << IMPORT_LINK_ROUTE << "\">Import into my burl</a><br>\n"
            io << "<span class=\"burl-meta\">Opens burl on this device and asks before anything is merged.</span></p>\n"
          end
          io << "<p><a href=\"" << mount << "/burl\">Download " << name << "</a></p>\n"
          io << "<h2>Send a .burl back</h2>\n"
          io << "<form method=\"post\" action=\"" << mount << "/receive\" enctype=\"multipart/form-data\" class=\"burl-receive\">\n"
          io << "<input type=\"file\" name=\"burl\" accept=\".burl\" required>\n"
          io << "<button type=\"submit\">Send</button>\n"
          io << "</form>\n"
          io << SEND_ENHANCEMENT
        end
        HtmlExport.document(database_filename, body, scripts: true)
      end

      # What the send form shows while it works and when the host says no
      # (SERVEPUSHSPINNER, REVIEW 1316 item 2). Without it the form is a
      # native post: nothing shows during the upload, and a refusal -- a
      # plain-text body -- replaces the page with bare text. With it the
      # post goes by `fetch`, the button reads "sending..." with a spinner
      # until the host answers, a refusal is written above the form in the
      # host's own words, and success replaces the page with the host's
      # "Received" page, exactly what the native post would have shown. A
      # browser with no script, or none of `fetch`/`FormData`, keeps the
      # native post. The form is the same either way.
      SEND_ENHANCEMENT = <<-HTML
        <style>
        .burl-sending button { opacity: 0.7; }
        .burl-sending button::before { content: ""; display: inline-block;
          width: 0.8em; height: 0.8em; margin-right: 0.5em; vertical-align: -0.1em;
          border: 2px solid currentColor; border-right-color: transparent;
          border-radius: 50%; animation: burl-spin 0.8s linear infinite; }
        @keyframes burl-spin { to { transform: rotate(360deg); } }
        </style>
        <script>
        (function () {
          var form = document.querySelector("form.burl-receive");
          if (!form || !window.fetch || !window.FormData) return;
          var button = form.querySelector("button");
          var label = button.textContent;
          var note = document.createElement("p");
          note.className = "burl-error";
          note.setAttribute("role", "alert");
          note.hidden = true;
          form.parentNode.insertBefore(note, form);
          function stop(message) {
            form.classList.remove("burl-sending");
            button.disabled = false;
            button.textContent = label;
            note.textContent = message;
            note.hidden = false;
          }
          form.addEventListener("submit", function (event) {
            event.preventDefault();
            note.hidden = true;
            form.classList.add("burl-sending");
            button.disabled = true;
            button.textContent = "sending...";
            fetch(form.action, { method: "POST", body: new FormData(form), credentials: "same-origin" })
              .then(function (response) {
                return response.text().then(function (text) {
                  if (response.ok) {
                    document.open(); document.write(text); document.close();
                  } else {
                    // A 409 can mean the merge landed and the save then failed
                    // (RECEIVED_THEN_REPLACED, RECEIVED_THEN_AWAY): not a refusal.
                    stop((response.status === 409 ? "This host answered: " : "Rejected by this host: ") + text.trim());
                  }
                });
              }, function () {
                // fetch cannot tell a send that never arrived from one that
                // merged before the host died, so it does not say which.
                stop("No answer from this host: it may not have received it. Check the host before sending again.");
              });
          });
        })();
        </script>

        HTML

      # What `POST /receive` answers a browser's own upload form with --
      # "a page that shows what the drain did" rather than the JSON a
      # script gets for the identical bytes. `Import::Result`'s fields,
      # the same ones the JSON response carries and no others: no base
      # here either, for the reason `Host#serve_receive`'s own comment
      # gives.
      def self.receive_result_page(result : Import::Result, mount : String = "") : String
        body = String.build do |io|
          if result.nothing_to_do
            io << "<h1>Nothing to do</h1>\n"
            io << "<p>" << HTML.escape(result.detail || "") << "</p>\n"
          else
            io << "<h1>Received</h1>\n"
            if result.import_id
              io << "<p>Import " << HTML.escape(result.import_id || "") << "</p>\n"
            else
              io << "<p>" << result.runs_carried << " run record(s)</p>\n"
            end
            io << "<p>" << result.conflict_count << " conflict(s) queued</p>\n"
            if result.reorders_declined > 0
              io << "<p>" << result.reorders_declined << " reordering(s) declined</p>\n"
            end
          end
          io << "<p><a href=\"" << mount << "/\">Back</a></p>\n"
        end
        HtmlExport.document("Received", body, scripts: false)
      end
    end
  end
end
