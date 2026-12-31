# frozen_string_literal: true

require "property/source_property_helper"

class NumberPropertyTest < Test::Unit::TestCase
  include SourceProperties

  DIGITS = {
    "" => "0123456789", "0" => "01234567", "0b" => "01", "0B" => "01", "0o" => "01234567", "0O" => "01234567",
    "0d" => "0123456789", "0D" => "0123456789", "0x" => "0123456789abcdefABCDEF", "0X" => "0123456789abcdefABCDEF"
  }.freeze

  # Groups of digits, each with the text before it. A few have digits that the
  # base does not allow, or too many or misplaced underscores.
  def self.digits(allowed, min: 1)
    digit = Pbt.frequency([60, Pbt.constant_from(*allowed.chars)], [1, Pbt.constant_from("2", "8", "9", "a")])
    separator = Pbt.frequency([30, Pbt.constant("_")], [1, Pbt.constant_from("__", "")])
    Pbt.tuple(Pbt.array(digit, min: min, max: 6), Pbt.array(Pbt.tuple(separator, Pbt.array(digit, min: 1, max: 4)), max: 3),
      Pbt.frequency([40, Pbt.constant("")], [1, Pbt.constant("_")]))
  end

  SIGNS = Pbt.frequency([4, Pbt.constant("")], [4, Pbt.constant_from("-", "+")], [1, Pbt.constant_from("- ", "--", "+-", "-+")])
  SUFFIXES = Pbt.frequency([8, Pbt.constant("")], [8, Pbt.constant_from("r", "i", "ri")], [1, Pbt.constant_from("ir", "rr", "u")])
  FRACTION = Pbt.tuple(Pbt.constant("."), digits(DIGITS.fetch("")))
  EXPONENT = Pbt.tuple(Pbt.constant_from("e", "E"), Pbt.constant_from("", "-", "+"), digits("0123"))

  INTEGERS = Pbt.one_of(*DIGITS.map do |prefix, allowed|
    # A lone zero is a number, but no other prefix is.
    Pbt.tuple(SIGNS, Pbt.constant(prefix), digits(allowed, min: prefix == "0" ? 0 : 1), SUFFIXES)
  end)
  DECIMALS = Pbt.tuple(SIGNS, Pbt.frequency([20, Pbt.constant("")], [1, Pbt.constant("0")]), digits(DIGITS.fetch("")),
    Pbt.nilable(FRACTION), Pbt.nilable(EXPONENT), SUFFIXES)

  test "numbers have the same type and value as in Ruby" do
    assert_property("number literals", Pbt.one_of(INTEGERS, DECIMALS), render: ->(parts) { parts.join },
      shares: { accepted: 0.4, rejected: 0.1 }) { |source| compare_values(source) }
  end

  test "the comparison tells types and signs of zero apart" do
    values = %w[1 1.0 1r 1i 1.0i 1ri 0.0 -0.0].map { |source| RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source) }
    assert_equal(values.uniq, values)
  end
end
