# frozen_string_literal: true

require "generated_frontend_helper"
require_relative "../location_compatibility_helper"

class SourceLocationsTest < Test::Unit::TestCase
  test "reports byte ranges for distinct nodes after local read resolution" do
    source = "雪 = 1\n雪 + 1\n"
    result = GeneratedRubyFrontend.parse_with_locations(source, filename: "sample.rb")
    assignment, binary = result.ast.statements
    read = result.location(binary.left)
    first = result.location(assignment.value)
    second = result.location(binary.right)

    assert_equal(assignment.value, binary.right)
    assert_equal([6, 7], [first.start_offset, first.end_offset])
    assert_equal([14, 15], [second.start_offset, second.end_offset])
    assert_equal(["sample.rb", 8, 11, 2, 0, 2, 3],
      [read.filename, read.start_offset, read.end_offset, read.start_line,
        read.start_column, read.end_line, read.end_column])
    assert_equal(source.bytesize, result.location.end_offset)
    assert_equal(GeneratedRubyFrontend.parse(source), result.ast)
  end

  test "reports locations within string interpolation" do
    source = '%Q[pre#{name}]'
    result = GeneratedRubyFrontend.parse_with_locations(source)
    string = result.ast.statements.first
    span = result.location(string.parts.fetch(1))

    assert_equal("name", source.byteslice(span.start_offset...span.end_offset))
    assert_equal(source.bytesize, result.location(string).end_offset)
  end

  test "reports the end of input on a syntax error" do
    error = assert_raise(GeneratedRubyFrontend::ParseError) do
      GeneratedRubyFrontend.parse_with_locations("value =\n", filename: "broken.rb")
    end
    assert_equal(["broken.rb", 8, 8, 2, 0],
      [error.location.filename, error.location.start_offset, error.location.end_offset,
        error.location.start_line, error.location.start_column])
  end

  test "reports an unexpected heredoc at its header" do
    error = assert_raise(GeneratedRubyFrontend::ParseError) do
      GeneratedRubyFrontend.parse_with_locations("def f(<<~E)\nx\nE\nend")
    end
    assert_equal([6, 10], [error.location.start_offset, error.location.end_offset])
  end

  test "source ranges agree with RubyVM" do
    LocationCompatibility::SOURCES.each do |source|
      assert_equal([], LocationCompatibility.mismatches(GeneratedRubyFrontend, source), source)
    end
  end

  test "assignment targets and pairs have ranges" do
    source = "a[1] += 2\n@c = {k: 1}\n"
    result = GeneratedRubyFrontend.parse_with_locations(source)
    text = lambda do |node|
      span = result.location(node)
      source.byteslice(span.start_offset...span.end_offset)
    end
    operation, write = result.ast.statements
    pair = write.value.pairs.first

    assert_equal(["a[1]", "@c", "k: 1", "k:", "1"],
      [operation.target, write.name, pair, pair.key, pair.value].map(&text))
  end

  test "blocks without parameters have no parameter range" do
    result = GeneratedRubyFrontend.parse_with_locations("a { 1 }\n")

    assert_nil(result.location(result.ast.statements.first.parameters))
  end
end
