require "html"

module Burl
  # The page chrome every exported page shares: the inlined stylesheet and
  # the HTML document around a body. Its own file since the batch 22
  # rehearsal put html_export.cr past the 500-line shape limit (plan 285,
  # lane-htmlsplit); moved as it was, byte for byte.
  module HtmlExport
    # The whole stylesheet, inlined into every page (see the header
    # comment on why it is not a shared file). System font stack rather
    # than a webfont for the same reason there are no external assets at
    # all -- and `color-scheme` plus a `prefers-color-scheme` block so
    # an export opened at night is not a white rectangle.
    STYLE = <<-CSS
      :root { color-scheme: light dark; --fg: #1a1a1a; --bg: #fdfdfc;
              --muted: #6a6a6a; --rule: #e0e0dc; --accent: #2b5f8f;
              --code-bg: #f2f2ef; }
      @media (prefers-color-scheme: dark) {
        :root { --fg: #e6e6e3; --bg: #1c1c1b; --muted: #9a9a95;
                --rule: #3a3a38; --accent: #79b0e0; --code-bg: #262625; }
      }
      * { box-sizing: border-box; }
      body { margin: 0 auto; padding: 2rem 1.25rem 4rem; max-width: 44rem;
             background: var(--bg); color: var(--fg); line-height: 1.6;
             font-family: -apple-system, BlinkMacSystemFont, "Segoe UI",
                          Roboto, "Helvetica Neue", Arial, sans-serif; }
      h1 { font-size: 1.6rem; line-height: 1.25; margin: 0 0 1rem; }
      h2 { font-size: 1.2rem; margin: 2rem 0 0.5rem; }
      h3, h4, h5, h6 { font-size: 1rem; margin: 1.5rem 0 0.5rem; }
      a { color: var(--accent); }
      .burl-nav, .burl-meta { color: var(--muted); font-size: 0.85rem;
                              margin: 0 0 1.5rem; }
      .burl-nav a { color: var(--muted); }
      .burl-body { border-top: 1px solid var(--rule); padding-top: 1.25rem; }
      .burl-children { border-top: 1px solid var(--rule); margin-top: 2.5rem; }
      .burl-children h2 { font-size: 0.85rem; text-transform: uppercase;
                          letter-spacing: 0.08em; color: var(--muted); }
      .burl-tree { padding-left: 1.1rem; }
      .burl-tree ul { padding-left: 1.1rem; }
      .burl-tree li { margin: 0.15rem 0; }
      .burl-empty { color: var(--muted); font-style: italic; }
      .burl-error { color: #b3261e; }
      .burl-login input { font: inherit; font-size: 1.4rem; letter-spacing: 0.2em;
                          padding: 0.4rem 0.6rem; width: 8rem; }
      .burl-login button { font: inherit; padding: 0.4rem 1rem; margin-left: 0.5rem; }
      .burl-attachments { border-top: 1px solid var(--rule); margin-top: 2.5rem; }
      .burl-attachments h2 { font-size: 0.85rem; text-transform: uppercase;
                             letter-spacing: 0.08em; color: var(--muted); }
      pre, code { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas,
                  "DejaVu Sans Mono", monospace; font-size: 0.9em; }
      pre { background: var(--code-bg); padding: 0.75rem 1rem; overflow-x: auto;
            border-radius: 3px; }
      code { background: var(--code-bg); padding: 0.1em 0.3em; border-radius: 3px; }
      pre code { background: none; padding: 0; }
      blockquote { margin: 1rem 0; padding-left: 1rem;
                   border-left: 3px solid var(--rule); color: var(--muted); }
      table { border-collapse: collapse; margin: 1rem 0; }
      th, td { border: 1px solid var(--rule); padding: 0.35rem 0.6rem;
               text-align: left; }
      img { max-width: 100%; }
      /* A question card (BUG EXPORTKINDS, html_export_questions.cr), drawn as
         burl-ui draws a question: .burl-question wraps it; its heading holds
         .burl-question-kind, the grey "pick one · answered" tag; the
         options are .burl-question-options, each led by .burl-question-mark,
         ( ) (o) [ ] [x]; .burl-question-chosen is a ticked option in full
         ink while the rest are muted; .burl-question-field is a short-answer
         field, underlined, holding its answer once filled. */
      .burl-question { margin: 1.75rem 0; }
      .burl-question > h1, .burl-question > h2, .burl-question > h3,
      .burl-question > h4, .burl-question > h5, .burl-question > h6
        { color: var(--accent); margin-bottom: 0.6rem; }
      .burl-question-kind { font-size: 0.75rem; font-weight: normal;
                            color: var(--muted); margin-left: 0.6rem;
                            white-space: nowrap; }
      .burl-question-options { list-style: none; padding: 0; margin: 0; }
      .burl-question-options li { margin: 0.25rem 0; padding-left: 2.1rem;
                                  text-indent: -2.1rem; color: var(--muted); }
      .burl-question-options li.burl-question-chosen { color: var(--fg); }
      .burl-question-mark { font-family: ui-monospace, monospace;
                            color: var(--accent); margin-right: 0.5rem; }
      .burl-question-field { display: inline-block; min-width: 12rem;
                             border-bottom: 1px solid var(--muted);
                             text-indent: 0; }
      /* A todo.txt note (BUG EXPORTKINDS, html_export_todo.cr), drawn as
         burl-ui's reading view draws it, in burl's own theme colours:
         .burl-todo is the list; .burl-todo-mark the [ ] or [x];
         .burl-todo-priority the (A); .burl-todo-project, .burl-todo-context
         and .burl-todo-pair the tokens burl colours; .burl-todo-done a done
         task, muted throughout; .burl-todo-gap a blank line. */
      .burl-todo { list-style: none; padding: 0; margin: 0; --todo-ink: #505050;
                   --todo-muted: #828282; --todo-marker: #0052ac;
                   --todo-strong: #be2137; --todo-link: #0079f1;
                   --todo-qualifier: #0052ac; --todo-code: #00752c; }
      @media (prefers-color-scheme: dark) {
        .burl-todo { --todo-ink: #e6e6e3; --todo-muted: #9a9a95;
                     --todo-marker: #79b0e0; --todo-strong: #ef7d8c;
                     --todo-link: #79b0e0; --todo-qualifier: #9ec5f0;
                     --todo-code: #7fcf95; }
      }
      .burl-todo li { margin: 0.2rem 0; padding-left: 2.1rem;
                      text-indent: -2.1rem; color: var(--todo-ink); }
      .burl-todo li.burl-todo-done, .burl-todo li.burl-todo-done * { color: var(--todo-muted); }
      .burl-todo-mark { font-family: ui-monospace, monospace; color: var(--todo-marker); }
      .burl-todo-priority { color: var(--todo-strong); }
      .burl-todo-project, .burl-todo a { color: var(--todo-link); }
      .burl-todo-context { color: var(--todo-qualifier); }
      .burl-todo-pair { color: var(--todo-code); }
      CSS

    # One complete page. `lang="en"` is a guess and the only one here --
    # burl has no per-note language and inventing a settings row for
    # this export would be the tail wagging the dog; a wrong `lang`
    # affects hyphenation and screen-reader pronunciation, an absent one
    # affects both plus every validator.
    #
    # Public, unlike every other helper in this file: `serve/web.cr`
    # (#437) reuses it verbatim for the code-entry page so that page
    # shares this module's chrome and stylesheet rather than growing a
    # second copy of both.
    def self.document(title : String, body : String) : String
      String.build do |io|
        io << "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n"
        io << "<meta charset=\"utf-8\">\n"
        io << "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
        io << "<title>" << HTML.escape(title) << "</title>\n"
        io << "<style>\n" << STYLE << "\n</style>\n"
        io << "</head>\n<body>\n"
        io << body
        io << "</body>\n</html>\n"
      end
    end
  end
end
