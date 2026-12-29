require "digest/sha256"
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
      HEADER = "burl-kept 1 "

      @was = {} of String => String
      @now = {} of String => String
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
          body.each_line do |line|
            digest, tab, path = line.partition('\t')
            @was[path] = digest unless tab.empty?
          end
        end
        File.delete(@list)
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
        save(@now)
      end

      # One note's files were written again into the tree: the rest of the
      # list stands. With none there was, none is made: only a whole tree
      # has one.
      def finish_note : Nil
        save(@was.merge(@now)) if @listed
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

      private def save(entries : Hash(String, String)) : Nil
        body = String.build do |io|
          entries.each { |path, digest| io << digest << '\t' << path << '\n' }
        end
        put(@list) { |io| io << HEADER << Digest::SHA256.hexdigest(body) << '\n' << body }
      end
    end
  end
end
