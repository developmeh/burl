require "file_utils"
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
    # A page is compared with the file's own bytes. An attachment is not
    # read back: `.kept`, a list beside the folder, holds the digest of the
    # stored bytes each attachment file was written from. The list is
    # removed before anything is written and saved after the last file, so
    # a write that did not finish leaves no list, and the next one writes
    # every attachment.
    class Kept
      SUFFIX = ".kept"

      @was = {} of String => String
      @now = {} of String => String
      @wanted = Set(String).new

      def initialize(@directory : String, @digest : Proc(Attachment, String))
        @list = @directory.rstrip('/') + SUFFIX
        return unless File.file?(@list)
        File.read(@list).each_line do |line|
          digest, tab, path = line.partition('\t')
          @was[path] = digest unless tab.empty?
        end
        File.delete(@list)
      end

      def page(path : String, html : String) : Nil
        @wanted << path
        full = File.join(@directory, path)
        info = File.info?(full)
        return if info && info.file? && info.size == html.bytesize && File.read(full) == html
        File.write(full, html)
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
        File.open(full, "w") { |io| yield io }
      end

      # Every file of the tree has been handed over: removes what else the
      # folder holds, and saves the list.
      def finish_tree : Nil
        sweep("")
        save(@now)
      end

      # One note's files were written again into the tree: the rest of the
      # list stands.
      def finish_note : Nil
        save(@was.merge(@now))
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

      private def save(entries : Hash(String, String)) : Nil
        temp = "#{@list}.tmp"
        File.write(temp, entries.join { |path, digest| "#{digest}\t#{path}\n" })
        File.rename(temp, @list)
      end
    end
  end
end
