module Burl
  # Yields to the scheduler once a time budget has passed, not on every
  # call (plan 411, SENDSPEED). A transfer's progress hook is the yield
  # point that lets burl-ui's frame loop draw while the transfer runs. It
  # used to yield on every 32 KiB chunk, and the frame loop then held the
  # thread for a whole frame each time, so a transfer moved one chunk per
  # frame: 32 KiB x 60 = 1.9 MB/s. Measured 2026-12-08 on a 331 MB send
  # over localhost: 170.9 s of upload, against 1.6 s when the yield came
  # once per 4 MB.
  #
  # With a budget, the transfer runs flat out between yields and the frame
  # loop still gets a turn every `budget`, so the window keeps drawing and
  # the transfer runs at the speed of the disk and the socket.
  class YieldBudget
    BUDGET = 8.milliseconds

    def initialize(@budget : Time::Span = BUDGET)
      @last = Time.instant
    end

    # Yields when `budget` has passed since the last yield.
    def tick : Nil
      return if Time.instant - @last < @budget
      Fiber.yield
      @last = Time.instant
    end
  end
end
