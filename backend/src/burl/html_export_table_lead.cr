require "cmark"
require "./cmark_doc"

module Burl
  module HtmlExport
    # cmark's `data-sourcepos` for text directly above a table, mended. It
    # names no line for the text (`0:0-0:0`) and the text's first line for
    # the table, its header row and that row's cells (upstream issue 400),
    # and a remark is filed by the line its block names. *markdown* is what
    # *html* was made of.
    private def self.lead_sourcepos(html : String, markdown : String) : String
      return html unless html.includes?(%(<table data-sourcepos="))
      leads = leads_of(markdown)
      return html if leads.empty?
      lines = markdown.split('\n')
      html = html.gsub(/<p data-sourcepos="0:0-0:0">((?:(?!<\/p>).)*<\/p>\n<table data-sourcepos="(\d+):)/m) do |whole, m|
        next whole unless lead = leads[m[2].to_i]?
        %(<p data-sourcepos="#{m[2]}:#{lead.column}-#{lead.last + 1}:#{lines[lead.last].bytesize}">#{m[1]})
      end
      html.gsub(/<(table|tr|th) data-sourcepos="(\d+):(\d+)-(\d+):/) do |whole, m|
        next whole unless lead = leads[m[2].to_i]?
        header = lead.last + 2
        # The header row and its cells end on the header's line too; the
        # table ends where cmark says.
        ending = m[4] == m[2] ? header : m[4]
        %(<#{m[1]} data-sourcepos="#{header}:#{m[3]}-#{ending}:)
      end
    end

    # Each text directly above a table in *markdown*, by the line cmark
    # gives its table, from 1.
    private def self.leads_of(markdown : String) : Hash(Int32, BurlMd::Doc::Lead)
      lines = markdown.split('\n')
      found = {} of Int32 => BurlMd::Doc::Lead
      root = CmarkDoc.parse(markdown)
      begin
        pending = [root]
        while node = pending.pop?
          if lead = BurlMd::Doc.lead(node) { |i| lines[i]? }
            found[lead.line + 1] = lead
          end
          BurlMd::Doc.children(node) { |child| pending << child }
        end
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end
  end
end
