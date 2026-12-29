require "digest/sha256"
require "file_utils"
require "json"
require "./attachment"

module Burl
  module HtmlExport
    # One page written into `directory`, through `kept` when there is one.
    def self.put_page(kept : Kept?, directory : String, path : String, html : String) : Nil
      kept ? kept.page(path, html) : File.write(File.join(directory, path), html)
    end

    # The same for an attachment's file, whose bytes the block writes.
    def self.put_file(kept : Kept?, directory : String, path : String, attachment : Attachment, & : IO ->) : Nil
      return kept.file(path, attachment) { |io| yield io } if kept
      File.open(File.join(directory, path), "w") { |io| yield io }
    end

    # A tree written into the folder of the last one, for the phone, which
    # publishes the whole notebook after every sync: a file is written only
    # if it differs, and what is left is what `HtmlExport.write` writes into
    # an empty folder.
    #
    # A drawn page is compared with the file's own bytes. An attachment is
    # not read back: `.kept`, a list beside the folder, holds the digest of
    # the stored bytes each attachment file was written from. For a note's
    # page it holds what the page was drawn from and the file it wrote, so
    # that a page neither of which changed is not drawn. The list is
    # removed before anything is written and saved after the last file, so
    # it is there only when the whole tree is. With no list, or one that is
    # not as it was saved, every file is written again. The phone draws a
    # notebook from these pages, without publishing first, only while the
    # list is there.
    #
    # Each file is written under another name, `.part` beside the folder,
    # and renamed into place, so none is ever half there.
    class Kept
      SUFFIX = ".kept"
      # The first line: this, then the digest of the lines under it.
      HEADER = "burl-kept 2 "

      # A note's page as it was written: the file, the note's own digest, the
      # questions drawing it asked and the digest of their answers.
      alias Drawn = {String, Int64, String, String, Array(Array(String))}

      @was = {} of String => String
      @now = {} of String => String
      @pages_was = {} of String => Drawn
      @pages_now = {} of String => Drawn
      @renderer = ""
      @renderer_was = ""
      @wanted = Set(String).new
      # Whether there was a list to go by.
      @listed = false

      def initialize(@directory : String, @digest : Proc(Attachment, String))
        @list = @directory.rstrip('/') + SUFFIX
        @part = @directory.rstrip('/') + ".part"
        return unless File.file?(@list)
        header, newline, body = File.read(@list).partition('\n')
        if !newline.empty? && header == HEADER + Digest::SHA256.hexdigest(body)
          @listed = true
          read(body)
        end
        File.delete(@list)
      end

      # Says which renderer draws this time. What another one drew is drawn
      # again.
      def drawn_by(renderer : String) : Nil
        @renderer = renderer
        @pages_was.clear unless renderer == @renderer_was
      end

      # Whether the page at `path` can stay as it is: the note is as it was,
      # the questions, asked again by the block, answer as they did, and the
      # file is the one written then.
      def stands?(path : String, own : String, & : Array(Array(String)) -> String) : Bool
        return false unless was = @pages_was[path]?
        digest, size, then_own, answers, questions = was
        return false unless then_own == own && yield(questions) == answers
        full = File.join(@directory, path)
        info = File.info?(full)
        return false unless info && info.file? && info.size == size && written(full) == digest
        @wanted << path
        @pages_now[path] = was
        true
      end

      # A note's page just drawn.
      def page(path : String, html : String, own : String, questions : Array(Array(String)), answers : String) : Nil
        page(path, html)
        @pages_now[path] = {Digest::SHA256.hexdigest(html), html.bytesize.to_i64, own, answers, questions}
      end

      def page(path : String, html : String) : Nil
        @wanted << path
        full = File.join(@directory, path)
        info = File.info?(full)
        return if @listed && info && info.file? && info.size == html.bytesize && File.read(full) == html
        put(full) { |io| io << html }
      end

      # Yields the file to write, or does not when it already holds these
      # bytes.
      def file(path : String, attachment : Attachment, & : IO ->) : Nil
        @wanted << path
        digest = @digest.call(attachment)
        @now[path] = digest
        full = File.join(@directory, path)
        info = File.info?(full)
        return if @was[path]? == digest && info && info.file? && info.size == attachment.size
        put(full) { |io| yield io }
      end

      # Every file of the tree has been handed over: removes what else the
      # folder holds, and saves the list.
      def finish_tree : Nil
        sweep("")
        save(@now, @pages_now)
      end

      # One note's files were written again into the tree: the rest of the
      # list stands. With none there was, none is made: only a whole tree
      # has one.
      def finish_note : Nil
        save(@was.merge(@now), @pages_was.merge(@pages_now)) if @listed
      end

      # The digest of the file's bytes, or nil when they cannot be read.
      private def written(full : String) : String?
        Digest::SHA256.hexdigest(File.read(full))
      rescue IO::Error
        nil
      end

      private def read(body : String) : Nil
        lines = body.each_line
        first = lines.next
        @renderer_was = first if first.is_a?(String)
        lines.each do |line|
          kind, _, rest = line.partition('\t')
          first_field, tab, last_field = rest.partition('\t')
          next if tab.empty?
          case kind
          when "f" then @was[last_field] = first_field
          when "p" then drawn(last_field).try { |page| @pages_was[first_field] = page }
          end
        end
      end

      private def drawn(json : String) : Drawn?
        Drawn.from_json(json)
      rescue JSON::ParseException
        nil
      end

      private def put(full : String, & : IO ->) : Nil
        File.open(@part, "w") { |io| yield io }
        FileUtils.rm_rf(full) if Dir.exists?(full)
        File.rename(@part, full)
      end

      private def sweep(under : String) : Nil
        Dir.each_child(File.join(@directory, under)) do |name|
          path = under.empty? ? name : "#{under}/#{name}"
          full = File.join(@directory, path)
          if File.info(full, follow_symlinks: false).directory?
            sweep(path)
            Dir.delete(full) if path != NOTES_DIR && Dir.empty?(full)
          elsif !@wanted.includes?(path)
            File.delete(full)
          end
        end
      end

      private def save(files : Hash(String, String), pages : Hash(String, Drawn)) : Nil
        body = String.build do |io|
          io << @renderer << '\n'
          files.each { |path, digest| io << "f\t" << digest << '\t' << path << '\n' }
          pages.each { |path, page| io << "p\t" << path << '\t' << page.to_json << '\n' }
        end
        put(@list) { |io| io << HEADER << Digest::SHA256.hexdigest(body) << '\n' << body }
      end
    end
  end
end
