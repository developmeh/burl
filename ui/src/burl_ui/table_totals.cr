require "burl-md"
require "./table_view"

module Burl
  module UI
    # Plan 1009, slice TABLE-TOTALS: what a column's total says, with no
    # raylib in it. `app_table_totals.cr` is the surface; burl-md's
    # `BurlMd.totals` is which columns show one.
    #
    # A total is only ever drawn (Paul, 2026-11-18, review 1459 item 3),
    # so everything here reads cells and answers text.
    module TableTotals
      # What one column's total draws: its text ("count 5", "sum 14"), and
      # the cells a sum left out, as indexes into the cells it was given.
      record Total, text : String, left_out : Array(Int32)

      # Column *cells*' total of *kind*. A count is the cells that are not
      # empty. A sum adds the cells that are numbers by the sort's rule
      # (`TableView::NUMBER`; Paul, review 1459 item 2: "The sort's rule:
      # 3, -4, 2.5; "$200" and "1,200" are left out and counted"), and
      # leaves out every other cell that is not empty.
      def self.total(cells : Array(String), kind : BurlMd::TotalKind) : Total
        stripped = cells.map(&.strip)
        if kind.count?
          return Total.new("count #{stripped.count { |c| !c.empty? }}", [] of Int32)
        end
        numbers = stripped.select { |c| number?(c) }
        skipped = stripped.each_index.select { |i| !stripped[i].empty? && !number?(stripped[i]) }.to_a
        Total.new("sum #{sum(numbers)}", skipped)
      end

      def self.number?(cell : String) : Bool
        TableView::NUMBER.matches?(cell)
      end

      # What a click on a column's total turns it to: off, count, sum, off
      # again, with the sum skipped for a column with no number in it
      # (frame totals-control).
      def self.cycle(current : BurlMd::TotalKind?, has_number : Bool) : BurlMd::TotalKind?
        case current
        when nil                      then BurlMd::TotalKind::Count
        when BurlMd::TotalKind::Count then has_number ? BurlMd::TotalKind::Sum : nil
        else                               nil
        end
      end

      # The line under a sum that left cells out (frame totals-mixed-text).
      def self.left_out_text(n : Int32) : String
        n == 1 ? "1 not a number" : "#{n} not numbers"
      end

      # The line under a filtered table's totals (frame totals-filtered).
      def self.shown_text(n : Int32) : String
        n == 1 ? "of the 1 row shown" : "of the #{n} rows shown"
      end

      # *numbers*, each matching `TableView::NUMBER`, added exactly and
      # written as decimals: no rounding, no thousands separator, and no
      # trailing zeros, so 2.5 and 1.5 make "4" (frame
      # totals-count-and-sum) and 0.1 and 0.2 make "0.3"
      # (burl-coordinator, 2026-11-20, ruling (b) on plan 1009).
      #
      # Exact by working on the digits: each number is scaled to the
      # widest fraction and added as a string of decimal digits, so no
      # binary fraction is ever formed and no length overflows. Crystal's
      # BigDecimal would do the same, at the cost of linking GMP into the
      # app for one sum.
      def self.sum(numbers : Array(String)) : String
        parsed = numbers.map { |n| parse(n) }
        scale = parsed.max_of?(&.[2].size) || 0
        positive = "0"
        negative = "0"
        parsed.each do |(minus, whole, fraction)|
          digits = whole + fraction.ljust(scale, '0')
          if minus
            negative = add(negative, digits)
          else
            positive = add(positive, digits)
          end
        end
        minus, magnitude = compare(positive, negative) >= 0 ? {false, subtract(positive, negative)} : {true, subtract(negative, positive)}
        format(minus, magnitude, scale)
      end

      # A NUMBER as its sign, its whole digits and its fraction's digits.
      private def self.parse(text : String) : {Bool, String, String}
        minus = text.starts_with?('-')
        body = text.lchop('-').lchop('+')
        whole, _, fraction = body.partition('.')
        {minus, whole, fraction}
      end

      private def self.format(minus : Bool, digits : String, scale : Int32) : String
        digits = digits.rjust(scale + 1, '0')
        whole = digits[0...digits.size - scale].lstrip('0')
        fraction = digits[digits.size - scale..].rstrip('0')
        whole = "0" if whole.empty?
        text = fraction.empty? ? whole : "#{whole}.#{fraction}"
        minus && text != "0" ? "-#{text}" : text
      end

      private def self.strip_zeros(digits : String) : String
        stripped = digits.lstrip('0')
        stripped.empty? ? "0" : stripped
      end

      private def self.compare(a : String, b : String) : Int32
        a = strip_zeros(a)
        b = strip_zeros(b)
        a.size == b.size ? (a <=> b) : (a.size <=> b.size)
      end

      private def self.add(a : String, b : String) : String
        width = {a.size, b.size}.max
        a = a.rjust(width, '0')
        b = b.rjust(width, '0')
        digits = Array(Char).new(width + 1)
        carry = 0
        (width - 1).downto(0) do |i|
          d = a[i].to_i + b[i].to_i + carry
          digits << ('0' + d % 10)
          carry = d // 10
        end
        digits << '1' if carry > 0
        strip_zeros(digits.reverse.join)
      end

      # *a* less *b*, for *a* at least *b*.
      private def self.subtract(a : String, b : String) : String
        width = {a.size, b.size}.max
        a = a.rjust(width, '0')
        b = b.rjust(width, '0')
        digits = Array(Char).new(width)
        borrow = 0
        (width - 1).downto(0) do |i|
          d = a[i].to_i - b[i].to_i - borrow
          borrow = d < 0 ? 1 : 0
          digits << ('0' + (d + 10 * borrow))
        end
        strip_zeros(digits.reverse.join)
      end
    end
  end
end
