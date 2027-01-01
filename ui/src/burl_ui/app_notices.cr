require "./app"
require "./app_kit"
require "json"
require "./notice_log"
require "./notices_panel"

module Burl
  module UI
    # The History of notices (plan 285 SLICE 4, ruled 2026-11-24 on REVIEW
    # 1751): every message the footer's transient line showed this session,
    # newest first, the last 50, read again from the File menu's "Notices"
    # row. Nothing is written to the notebook.
    #
    # A notice is what `#say_status!` and `#serve_notice!` set. They are
    # watched once a frame, not wrapped, because five files write
    # `@link_status` directly (see `#say_status!`) and a wrapper would miss
    # them. A notice is recorded when its text or the frame it was said on
    # changes, so one said twice is two entries and one that stays up for
    # its whole time is one. A hover hint is not a notice: hints are not set
    # through either field.
    @[Part("window")]
    class App
      @notice_log = NoticeLog.new
      @notices_panel = NoticesPanel.new(([] of NoticeLog::Entry), MENU_FONT_SIZE)
      @notice_seen_link : {String, Int32}? = nil
      @notice_seen_serve : {String, Int32}? = nil

      # Once a frame, ahead of the mode's own update.
      private def observe_notices! : Nil
        if text = @link_status
          key = {text, @link_status_frame}
          unless key == @notice_seen_link
            @notice_seen_link = key
            @notice_log.record(text, notice_clock)
          end
        end
        if text = @serve_notice
          key = {text, @serve_notice_frame}
          unless key == @notice_seen_serve
            @notice_seen_serve = key
            @notice_log.record(text, notice_clock)
          end
        end
      end

      # The wall clock to the second, or the harness's pinned clock, so a
      # golden of the history is reproducible.
      private def notice_clock : String
        CLOCK_OVERRIDE ? "#{CLOCK_OVERRIDE}:00" : Time.local.to_s("%H:%M:%S")
      end

      private def open_notices! : Nil
        @notices_panel = NoticesPanel.new(@notice_log.entries.dup, MENU_FONT_SIZE)
      end

      # Decorate's frozen History: the notices said so far, as the opener
      # takes them.
      private def prepare_frozen_notices! : Nil
        open_notices!
      end

      # The log as the dialog would list it, newest first, each as
      # `time text`. A golden shows the dialog is drawn; this says what it
      # was drawn from.
      private def manifest_notices(j : JSON::Builder) : Nil
        j.field "notices" do
          j.array { @notice_log.entries.each { |e| j.string "#{e.at} #{e.text}" } }
        end
      end
    end
  end
end
