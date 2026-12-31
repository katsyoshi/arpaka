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

  test "ranges count a byte order mark" do
    source = "\uFEFFa = 1\nb"
    result = GeneratedRubyFrontend.parse_with_locations(source)
    first, second = result.ast.statements.map { |node| result.location(node) }

    assert_equal([3, 8, 1, 3], [first.start_offset, first.end_offset, first.start_line, first.start_column])
    assert_equal([9, 10, 2, 0], [second.start_offset, second.end_offset, second.start_line, second.start_column])
    assert_equal([0, source.bytesize], [result.location.start_offset, result.location.end_offset])

    error = assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse("\uFEFF\"a") }
    assert_match(/:1:5: /, error.message)
  end

  test "reports an implicit parameter where it is read" do
    ["x\n->() { a; it }", "x\nproc { || it }", "x\nproc { |a| a; it }", "x\n-> { _1; it }"].each do |source|
      error = assert_raise(GeneratedRubyFrontend::ParseError) do
        GeneratedRubyFrontend.parse_with_locations(source, filename: "broken.rb")
      end
      offset = source.index("it")
      assert_equal([offset, offset + 2, 2], [error.location.start_offset, error.location.end_offset, error.location.start_line])
      assert_match(/\Abroken\.rb:2:\d+: `it` is not allowed/, error.message)
    end
  end

  test "reports an invalid name where it is written" do
    { "x\nproc { _1 = 3 }" => "_1", "x\nproc { |a, (b, _1)| }" => "_1", "x\n->(a; _1) { }" => "_1", "x\ndef f(y, *_1); end" => "_1",
      "x\nproc { |a, (b, a)| }" => "a)", "x\n->(b; b) { }" => "b)", "x\ndef f(a, &a); end" => "a)",
      "x\nproc { |a = _1| }" => "_1" }.each do |source, name|
      error = assert_raise(GeneratedRubyFrontend::ParseError, source) do
        GeneratedRubyFrontend.parse_with_locations(source, filename: "broken.rb")
      end
      offset = source.index(name)
      length = name.delete(")").length
      assert_equal([offset, offset + length, 2], [error.location.start_offset, error.location.end_offset, error.location.start_line], source)
      assert_match(/\Abroken\.rb:2:#{offset - 2}: /, error.message, source)
    end
  end

  test "reports an unexpected heredoc at its header" do
    error = assert_raise(GeneratedRubyFrontend::ParseError) do
      GeneratedRubyFrontend.parse_with_locations("def f(<<~E)\nx\nE\nend")
    end
    assert_equal([6, 10], [error.location.start_offset, error.location.end_offset])
  end

  test "anonymous forwarded arguments have ranges" do
    source = "def f(*, **, &); g(1, *, **, &); end"
    result = GeneratedRubyFrontend.parse_with_locations(source)
    pass = result.ast.statements.first.body.first.arguments.first
    splat = pass.arguments.find { |argument| argument.is_a?(GeneratedRubyFrontend::AST::Splat) }

    assert_equal([[22, 23], [22, 23], [29, 30]], [splat, splat.value, pass.value].map do |node|
      span = result.location(node)
      [span.start_offset, span.end_offset]
    end)
  end

  test "heredoc interpolations are located on their own lines" do
    source = "x = <<~E\n" + "    a\#{b}\n" * 50 + "E\n"
    result = GeneratedRubyFrontend.parse_with_locations(source)
    reads = LocationCompatibility.nodes(result.ast).grep(GeneratedRubyFrontend::AST::BareCall)

    assert_equal((2..51).map { |line| [line, 7] }, reads.map do |node|
      span = result.location(node)
      [span.start_line, span.start_column]
    end)
  end

  test "CRLF and removed indentation do not move ranges" do
    body = "\t雪 \#{foo}\r\n  b \#{\"x\r\n \#{bar}\"}\r\n  \#@baz\r\n"
    ["<<~TXT\r\n#{body}TXT\r\nqux", "%Q(a\r\n#{body})\r\nqux", "\"a\\\r\n#{body}\"\r\nqux", "<<TXT\r\n#{body}TXT\r\nqux"].each do |source|
      result = GeneratedRubyFrontend.parse_with_locations(source)
      string, last = result.ast.statements
      foo, inner, baz = string.parts.grep_v(String)
      bar = inner.parts.grep_v(String).first
      { foo => "foo", bar => "bar", baz => "@baz", last => "qux" }.each do |node, text|
        location = result.location(node)
        before = source.byteslice(0, location.start_offset)
        assert_equal(text, source.byteslice(location.start_offset...location.end_offset), source)
        assert_equal([before.count("\n") + 1, before.lines.last.bytesize], [location.start_line, location.start_column], source) unless node == last
      end
    end
  end

  test "every written node has a range" do
    LocationCompatibility::LOCATED_SOURCES.each do |source|
      assert_equal([], LocationCompatibility.unlocated(GeneratedRubyFrontend, source), source)
    end
  end

  test "destructured, rest and block-local parameters have their own ranges" do
    source = "f { |a, *r, (c, *d), z; q, w| }"
    result = GeneratedRubyFrontend.parse_with_locations(source)
    parameters = LocationCompatibility.nodes(result.ast).grep(GeneratedRubyFrontend::AST::BlockParameters)
    ranges = parameters.map do |node|
      span = result.location(node)
      [node.kind, source.byteslice(span.start_offset...span.end_offset)]
    end

    assert_equal([[:required, "|a, *r, (c, *d), z; q, w|"], [:rest, "*r"], [:post, "(c, *d)"],
      [:destructured, "(c, *d)"], [:rest, "*d"], [:post, "z"], [:locals, "q, w"]], ranges)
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
