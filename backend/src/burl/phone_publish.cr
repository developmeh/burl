# Publishing the copy to the pages the app shows, and the record of what
# those pages were published from.
module Burl
  class PhoneEngine
    # Publishes the whole copy into `directory`, writing only what differs
    # from what was there (`Database#update_html`), and returns the path of
    # its index page, headed with `#notebook_title`.
    def publish(directory : String) : String
      File.delete(directory) if File.file?(directory)
      forget_stamp(directory)
      @db.update_html(directory, notebook_title)
      @pages_dir = directory
      write_stamp(directory)
      File.join(directory, HtmlExport::INDEX_FILE)
    end

    # `#publish`, unless the pages in `directory` were published from the
    # copy as it stands: then nothing is written and the answer is nil.
    # Either way answers and remarks are taken from here on.
    def publish_if_changed(directory : String) : String?
      return publish(directory) unless published?(directory)
      @pages_dir = directory
      nil
    end

    # The pages and their list are there, and the record beside them names
    # this build and this copy. A record that cannot be read names neither.
    private def published?(directory : String) : Bool
      File.exists?(File.join(directory, HtmlExport::INDEX_FILE)) && File.exists?("#{directory}.kept") &&
        File.read("#{directory}.stamp") == drawn_from
    rescue IO::Error
      false
    end

    private def drawn_from : String
      "#{HtmlExport::RENDERER}\n#{notebook_title}\n#{@db.merkle.root_hash}"
    end

    private def forget_stamp(directory : String) : Nil
      File.delete?("#{directory}.stamp")
    rescue IO::Error
    end

    # A record that cannot be written costs the next switch a publish.
    private def write_stamp(directory : String) : Nil
      File.write("#{directory}.stamp", drawn_from)
    rescue IO::Error
    end
  end
end
