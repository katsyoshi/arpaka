# frozen_string_literal: true

require "property/source_property_helper"
require_relative "../location_compatibility_helper"

# Checks the source ranges of `parse_with_locations`. A program is a tree of
# forms. `Renderer` gives each written value a number of its own, so that the
# node for it can be found and its range compared with the text it was written as.
# Nodes need not have a range and ranges need not nest, so neither is checked.
class LocationPropertyTest < Test::Unit::TestCase
  include SourceProperties

  # The text and the nodes of the values that it writes, by a check of each.
  Program = Data.define(:source, :expected) do
    def inspect = source.dump
  end

  LEAVES = Pbt.constant_from(:integer, :call, :multibyte_call, :assignment, :string, :multibyte_string, :multiline_string,
    :interpolation, :symbol, :heredoc_squiggly, :heredoc_dash, :heredoc_plain, :percent, :words)

  def self.forms(depth)
    return Pbt.tuple(Pbt.constant(:leaf), LEAVES) if depth.zero?

    inner = forms(depth - 1)
    Pbt.frequency(
      [5, Pbt.tuple(Pbt.constant(:leaf), LEAVES)],
      [1, Pbt.tuple(Pbt.constant(:list), Pbt.constant_from(:array, :arguments, :hash), Pbt.array(inner, min: 1, max: 3))],
      [1, Pbt.tuple(Pbt.constant(:block), Pbt.constant_from(:if, :do, :def, :brace), Pbt.array(inner, min: 1, max: 2))],
      [1, Pbt.tuple(Pbt.constant(:binary), inner, inner)]
    )
  end

  SPACES = Pbt.constant_from("", " ", "\t", "  ", "\t \t")
  SEPARATORS = Pbt.constant_from("\n", "\r\n", "; ", "\n\n", "\n# é\n")
  STATEMENTS = Pbt.array(Pbt.tuple(SPACES, forms(2), SEPARATORS), min: 1, max: 4)
  # A few programs are broken at the end.
  BROKEN = Pbt.frequency([3, Pbt.constant(nil)], [1, Pbt.constant_from(")", "end", "\"", "x = ", "<<~NONE\n", "é é é =")])
  PROGRAMS = Pbt.tuple(Pbt.boolean, STATEMENTS, BROKEN)

  class Renderer
    def self.call((bom, statements, broken)) = new.render(bom, statements, broken)

    def initialize
      @expected = []
      @bodies = []
      # Whether the body of a heredoc still has to follow the current line.
      @pending = false
      @number = 100
    end

    def render(bom, statements, broken)
      source = +(bom ? "\uFEFF" : "")
      statements.each do |space, form, separator|
        source << space << text(form) << separator
        @pending = false if separator.include?("\n")
      end
      source = place_bodies(source)
      source << broken if broken
      Program.new(source, @expected)
    end

    private

    # The body of a heredoc follows the first newline after its header, wherever
    # it is. Headers are followed by the number of their body between NULs.
    def place_bodies(marked)
      waiting = []
      source = marked.each_line.map do |line|
        line = line.gsub(/\0(\d+)\0/) do
          waiting << @bodies[Regexp.last_match(1).to_i]
          ""
        end
        next line unless line.end_with?("\n")

        line + waiting.shift(waiting.length).join
      end.join
      waiting.empty? ? source : "#{source}\n#{waiting.join}"
    end

    def expect(text, &matches) = @expected << [matches, text]

    def number = @number += 1

    def text((kind, *parts))
      case kind
      when :leaf then leaf(parts.first)
      when :list then list(*parts)
      when :block then block(*parts)
      when :binary then "(#{text(parts[0])}) + (#{text(parts[1])})"
      end
    end

    def list(kind, items)
      texts = items.map { |item| text(item) }
      case kind
      when :array then "[#{texts.join(", ")}]"
      when :arguments then "g(#{texts.join(", ")})"
      when :hash then "{#{texts.map { |item| "k#{number}: #{item}" }.join(", ")}}"
      end
    end

    def block(kind, items)
      body = items.map do |item|
        line = "#{text(item)}\n"
        @pending = false
        line
      end.join
      case kind
      when :if then "if c\n#{body}end"
      when :do then "f do\n#{body}end"
      when :def then "def m\n#{body}end"
      when :brace then "f {\n#{body}}"
      end
    end

    def leaf(kind)
      id = number
      case kind
      when :integer
        expect(id.to_s) { |node| literal?(node, id) }
        id.to_s
      when :call, :multibyte_call
        name = kind == :call ? "c#{id}" : "é変#{id}"
        expect(name) { |node| node.class.name.end_with?("::BareCall") && node.name == name.to_sym }
        name
      when :assignment
        name = "v#{id}"
        value = number
        expect("#{name} = #{value}") { |node| node.class.name.end_with?("::LocalWrite") && node.name == name.to_sym }
        expect(value.to_s) { |node| literal?(node, value) }
        "#{name} = #{value}"
      when :string then string("s#{id}", "\"s#{id}\"")
      when :multibyte_string then string("é\tあ😀#{id}", "'é\tあ😀#{id}'")
      # The body of a pending heredoc would be inside the range of the string.
      when :multiline_string
        @pending ? string("m#{id} é", "\"m#{id} é\"") : string("m#{id}\né", "\"m#{id}\né\"")
      when :percent then string("p#{id} q", "%q(p#{id} q)")
      when :interpolation
        name = "c#{number}"
        expect(name) { |node| node.class.name.end_with?("::BareCall") && node.name == name.to_sym }
        "\"a#{id}é\#{#{name}}z\""
      when :words
        first = "w#{id}"
        expect("%w[#{first} é]") { |node| node.class.name.end_with?("::ArrayLiteral") && node.elements.first.to_h[:value] == first }
        "%w[#{first} é]"
      when :symbol
        expect(":y#{id}") { |node| literal?(node, :"y#{id}") }
        ":y#{id}"
      when :heredoc_squiggly then heredoc("<<~", "  ", id)
      when :heredoc_dash then heredoc("<<-", "\t", id)
      when :heredoc_plain then heredoc("<<", "", id)
      end
    end

    def string(value, written)
      expect(written) { |node| node.class.name.end_with?("::StringLiteral") && node.value == value }
      written
    end

    # A heredoc is located at its header.
    def heredoc(operator, indentation, id)
      header = "#{operator}H#{id}"
      written = "#{header}\0#{@bodies.length}\0"
      @bodies << "h#{id} é\n#{indentation}H#{id}\n"
      @pending = true
      body = "h#{id} é\n"
      expect(header) { |node| node.class.name.end_with?("::StringLiteral") && node.value == body }
      written
    end

    def literal?(node, value) = node.class.name.end_with?("::Literal") && node.value.eql?(value)
  end

  test "source ranges are in order, in the source and on the written text" do
    assert_property("source locations", PROGRAMS, render: Renderer.method(:call),
      shares: { accepted: 0.5, rejected: 0.05 }) { |program| check(program) }
  end

  Span = Data.define(:start_offset, :end_offset, :start_line, :start_column, :end_line, :end_column)

  test "empty ranges are only accepted between characters" do
    source = "é"
    [0, 2].each { |offset| assert_nothing_raised { check_range(source, Span.new(offset, offset, 1, offset, 1, offset)) } }
    [[1, 1], [0, 1], [1, 2]].each do |from, to|
      error = assert_raise(PropertyTesting::Failure) { check_range(source, Span.new(from, to, 1, from, 1, to)) }
      assert_equal("range inside a character", error.kind)
    end
  end

  test "a source that only one of the parse methods accepts is a failure" do
    { "parse" => :parse_with_locations, "parse_with_locations" => :parse }.each do |succeeded, failing|
      frontend = failing_in(failing)
      error = assert_raise(PropertyTesting::Failure) { check(Program.new("1", []), frontend: frontend) }
      assert_equal("only #{succeeded} succeeded", error.kind)
      assert_include(error.actual, "#{failing} raised")
      # Shrinking keeps the reason.
      report = PropertyTesting.run("one side", Pbt.array(Pbt.constant("1"), min: 1, max: 5), seed: 1, cases: 10,
        render: ->(values) { Program.new(values.join("\n"), []) }) { |program| check(program, frontend: frontend) }
      assert_equal(["only #{succeeded} succeeded", "1"], [report.failure.kind, report.shrunk.source])
    end
  end

  # A frontend that rejects every source in one of its methods.
  def failing_in(failing)
    Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      [:parse, :parse_with_locations].each do |name|
        define_singleton_method(name) do |source|
          raise GeneratedRubyFrontend::LexerError, "invalid" if name == failing

          GeneratedRubyFrontend.public_send(name, source)
        end
      end
    end
  end

  # CRLF of the source is a newline in a value, but not in the range of the node.
  def normalized(text) = text.gsub("\r\n", "\n")

  def check(program, frontend: GeneratedRubyFrontend)
    source = program.source
    plain = outcome { frontend.parse(source) }
    located = outcome { frontend.parse_with_locations(source) }
    rejected = [plain, located].map { |result| result.is_a?(frontend::Error) }
    if rejected.uniq.length > 1
      succeeded, failed = rejected.first ? ["parse_with_locations", "parse"] : ["parse", "parse_with_locations"]
      error = rejected.first ? plain : located
      fail_with("only #{succeeded} succeeded", "both succeed or both fail", "#{failed} raised #{error.class}: #{error.message}")
    end
    if rejected.first
      # Only `parse_with_locations` gives the position of a syntax error.
      message = ->(error) { error.message.sub(/\A\(ruby\):\d+:\d+: /, "") }
      same("same error", [plain.class, message.call(plain)], [located.class, message.call(located)])
      check_range(source, located.location) if located.respond_to?(:location) && located.location
      return :rejected
    end

    same("same tree", plain, located.ast)
    nodes = LocationCompatibility.nodes(located.ast, targets: true)
    nodes.each do |node|
      span = located.location(node)
      check_range(source, span) if span
    end
    same("range of the program", [0, source.bytesize], [located.location.start_offset, located.location.end_offset])
    program.expected.each do |matches, text|
      found = nodes.select(&matches)
      fail_with("node not found", text.dump, "none") if found.empty?
      found.each do |node|
        span = located.location(node)
        fail_with("node without range", text.dump, node.class.name) unless span
        same("text of the range", text, source.byteslice(span.start_offset...span.end_offset))
      end
    end
    :accepted
  end

  def outcome
    yield
  rescue GeneratedRubyFrontend::ParseError, GeneratedRubyFrontend::LexerError => error
    error
  end

  def check_range(source, span)
    unless span.start_offset.between?(0, span.end_offset) && span.end_offset <= source.bytesize
      fail_with("range outside the source", "0 <= start <= end <= #{source.bytesize}", span.inspect)
    end
    [[span.start_offset, span.start_line, span.start_column], [span.end_offset, span.end_line, span.end_column]].each do |offset, line, column|
      before = source.byteslice(0, offset).b
      same("line and column", [before.count("\n") + 1, offset - (before.rindex("\n")&.+(1) || 0)], [line, column])
    end
    # Both ends, as an empty range inside a character is valid as a string.
    fail_with("range inside a character", "whole characters", span.inspect) unless
      [span.start_offset, span.end_offset].all? { |offset| character_boundary?(source, offset) }
  end

  def character_boundary?(source, offset)
    offset == source.bytesize || source.byteslice(0, offset).valid_encoding? &&
      source.byteslice(offset, source.bytesize - offset).valid_encoding?
  end

  def same(kind, expected, actual)
    fail_with(kind, expected.inspect, actual.inspect) unless expected == actual
  end

  def fail_with(kind, expected, actual)
    raise PropertyTesting::Failure.new(kind, expected: expected, actual: actual)
  end
end
