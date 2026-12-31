# frozen_string_literal: true

require "property_helper"
require "lrama/ruby/table_codec"

class TableCodecPropertyTest < Test::Unit::TestCase
  include PropertyTesting::Assertions

  # A byte holds seven bits. The lowest bit of a number is its sign.
  BOUNDARIES = [1, 2, 3, 5, 10, 40].flat_map do |bytes|
    limit = 1 << (7 * bytes - 1)
    [limit - 1, limit, -limit, -limit - 1]
  end.freeze

  VALUES = Pbt.array(Pbt.frequency(
    [4, Pbt.integer(min: -200, max: 200)],
    [3, Pbt.constant_from(0, 1, -1, *BOUNDARIES)],
    [2, Pbt.integer(min: -(1 << 32), max: 1 << 32)],
    [1, Pbt.integer(min: -(1 << 300), max: 1 << 300)]
  ), max: 40)

  test "decoding compressed tables gives the values back" do
    assert_property("table codec round trip", VALUES) { |values| check(values) }
  end

  test "empty tables and boundaries survive the round trip" do
    [[], [0], BOUNDARIES, BOUNDARIES.reverse].each { |values| check(values) }
    assert_equal([1, 2], [63, 64].map { |value| Lrama::Ruby::TableCodec.encode([value]).bytesize })
  end

  def check(values)
    actual = Lrama::Ruby::TableCodec.decode(Lrama::Ruby::TableCodec.compress(values))
    return :same if actual == values

    raise PropertyTesting::Failure.new("changed values", expected: values.inspect, actual: actual.inspect)
  end
end
