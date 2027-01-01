# frozen_string_literal: true

require "property/source_property_helper"
require_relative "../location_compatibility_helper"

# Parses A, then B, then A again with one frontend. B declares what would change
# the meaning of A if it were kept: local variables, implicit parameters, names of
# captures and scopes that a syntax error leaves open.
class IndependencePropertyTest < Test::Unit::TestCase
  include SourceProperties

  # `it` and `_1` break many snippets, so they are rare.
  NAMES = Pbt.constant_from(*%w[a b x] * 4, "it", "_1")
  SNIPPETS = Pbt.constant_from(
    "%s", "%s = 1", "%s += 1", "f %s", "%s -1", "%s - 1", "f { %s }", "proc { it }", "proc { _1 + _2 }",
    "proc { |%s| %s }", "-> { %s }", "def m(%s); %s; end", "def m(*, **, &); g(*, **, &); end", "def m(...); g(...); end",
    "class A; %s; end", "/(?<a>x)/ =~ %s; a", "case 1; in %s; %s; end", "for %s in y; end", "<<~H\n  \#{%s}\nH",
    "\"a\#{%s}b\"", "[%s, 1 => %s]", "if (%s = 1); end"
  )
  # These leave scopes, brackets or literals open.
  BROKEN = Pbt.constant_from(")", "end", "def m(x); x = 1", "proc { |a| a = 1", "f(", "[1,", "\"a", "<<~H\n", "/(?<a>x",
    "x = 1; def m(x, x); end", "->(it) { it }; 1 = 2", "case 1; in [a, a]; end")
  STATEMENTS = Pbt.array(Pbt.tuple(SNIPPETS, NAMES), max: 5)
  SOURCE = Pbt.tuple(STATEMENTS, Pbt.frequency([3, Pbt.constant(nil)], [1, BROKEN]))
  PROGRAMS = Pbt.tuple(SOURCE, SOURCE)

  Pair = Data.define(:first, :second) do
    def inspect = "A: #{first.dump}, B: #{second.dump}"
  end

  # Variables have names of their own in each case. A parser that keeps names
  # between parses would otherwise know them before the first A, from an earlier
  # case, and parse both times alike.
  def self.source((statements, broken), suffix)
    text = [*statements.map { |snippet, name| snippet.gsub("%s", name) }, broken].compact.join("\n")
    text.gsub(/(?<![\w%\\@$:.])([abx])(?!\w)/) { "#{Regexp.last_match(1)}#{suffix}" }
  end

  def self.render(data)
    first, second = data
    suffix = Digest::SHA256.hexdigest(data.inspect)[0, 6]
    Pair.new(source(first, suffix), source(second, suffix))
  end

  test "a parse does not change the next one or an earlier tree" do
    assert_property("independence", PROGRAMS, render: self.class.method(:render),
      shares: { both_valid: 0.2, invalid_b: 0.02 }) { |pair| check(pair) }
  end

  test "snapshots tell trees, encodings and ranges apart" do
    ["x", "x = 1; x", "\"a\"", "# encoding: binary\n\"a\""].combination(2) do |first, second|
      assert_not_equal(parsed(first), parsed(second), "#{first.dump} and #{second.dump}")
    end
  end

  # A parser that keeps local variables makes the second A differ.
  test "state that is kept between parses is a failure" do
    error = assert_raise(PropertyTesting::Failure) do
      check(Pair.new("x", "x = 1"), frontend: forgetful)
    end
    assert_equal("second parse differs", error.kind)
  end

  # A parser that drops the ranges of a result at the next parse.
  test "ranges of an earlier result that a later parse changes are a failure" do
    error = assert_raise(PropertyTesting::Failure) do
      check(Pair.new("x", "x = 1"), frontend: expiring)
    end
    assert_equal("earlier result changed", error.kind)
  end

  def check(pair, frontend: GeneratedRubyFrontend)
    first_result, first = parsed_with_result(pair.first, frontend)
    other = parsed(pair.second, frontend)
    second = parsed(pair.first, frontend)
    # The ranges are read again from the result, which later parses must keep.
    same("earlier result changed", first, observe(first_result)) if first_result
    same("second parse differs", first, second)
    return :invalid_a unless first_result

    other.first == :error ? :invalid_b : :both_valid
  end

  private

  def forgetful
    seen = []
    Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      define_singleton_method(:parse_with_locations) do |source|
        seen << source
        GeneratedRubyFrontend.parse_with_locations(seen.length > 1 && source == "x" ? "x = 1; x" : source)
      end
    end
  end

  def expiring
    latest = nil
    result_class = Struct.new(:result, :expired) do
      def ast = result.ast
      def location(node) = expired ? nil : result.location(node)
    end
    Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      define_singleton_method(:parse_with_locations) do |source|
        latest&.expired = true
        latest = result_class.new(GeneratedRubyFrontend.parse_with_locations(source), false)
      end
    end
  end

  def parsed(source, frontend = GeneratedRubyFrontend) = parsed_with_result(source, frontend).last

  # The result and a copy of its tree and ranges, which later parses cannot change.
  def parsed_with_result(source, frontend)
    result = frontend.parse_with_locations(source)
    [result, observe(result)]
  rescue GeneratedRubyFrontend::ParseError, GeneratedRubyFrontend::LexerError => error
    [nil, [:error, error.class.name, error.message]]
  end

  def observe(result)
    ranges = LocationCompatibility.nodes(result.ast, targets: true).map { |node| result.location(node)&.to_h }
    [snapshot(result.ast), ranges]
  end

  def snapshot(value)
    case value
    when Array then value.map { |item| snapshot(item) }
    when String then [value.b.dup, value.encoding.name]
    when Data then [value.class.name, *value.to_h.map { |name, member| [name, snapshot(member)] }]
    else value
    end
  end

  def same(kind, expected, actual)
    return if expected == actual

    raise PropertyTesting::Failure.new(kind, expected: expected.inspect[0, 500], actual: actual.inspect[0, 500])
  end
end
