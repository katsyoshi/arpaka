# frozen_string_literal: true

# Compares the source ranges of a generated frontend with RubyVM.
module LocationCompatibility
  SOURCES = [
    "case a\nwhen 1, 2 then b\nwhen 3\n  c\nelse d\nend\n",
    "begin\n  a\nrescue E, F => e\n  b\nrescue\n  c\nelse\n  d\nensure\n  f\nend\n",
    "f(&b)\nf(1, &b)\nf(1, a: 1, b => 2)\nx = {a: 1, \"b\": 2, c:}\n",
    "a[1] = 2\na.b = 3\na[1] += 2\na.b ||= 1\n@c = 1\nA::B = 2\n",
    "if a then b\nelsif c then d\nelse e end\n",
    "f { a }\nf do |q| q end\nloop { a }\n->(x) { x }\n",
    "%w[a bc]\n%W[a\#{b} c]\n%I[a\#{b} c]\n:\"x\#{y}\"\n",
    "x = <<~E\n    é \#{b}\n  a \#{c.d(1)}\nE\ny\n",
    "foo(<<~A, 1, <<~B).bar(2)\n  a\#{x.y(1)}\nA\n  b \#{z}\nB\nz\n",
    "foo <<~A do\n  text\nA\n  q\nend\n",
    "foo(<<-X) if a > 1\n    t \#{u.v}\n    X\n",
    "a = <<~E.strip + \"z\#{w}\"\nE\nb\n",
    "\"é\#{\"in\#{ner}\"}\" + `ls \#{d}` + /r\#{e}/.x\n",
    "値 = []\n値 [0]\n",
    "a while b\na rescue b\nbegin; a; end while b\ndef q; return a, b; end\nx&.y\n",
    "class A < B; def x; end; end\nmodule C::D; end\nclass << self; a; end\n"
  ].freeze

  # RubyVM has no node for these, or gives it another meaning.
  UNCOMPARED = %w[Program Pair BlockParameters].freeze

  module_function

  # Ranges of nodes that are missing or that no RubyVM node has.
  def mismatches(frontend, source)
    ranges = rubyvm_ranges(RubyVM::AbstractSyntaxTree.parse(source))
    result = frontend.parse_with_locations(source)
    nodes(result.ast).filter_map do |node|
      name = node.class.name.split("::").last
      next if UNCOMPARED.include?(name)

      span = result.location(node)
      next [name, nil] unless span
      next if ranges.include?([span.start_line, span.start_column, span.end_line, span.end_column])

      [name, source.byteslice(span.start_offset...span.end_offset)]
    end
  end

  def nodes(value)
    case value
    when Array then value.flat_map { |item| nodes(item) }
    when Data
      # RubyVM has no node for the target of an assignment.
      members = value.members
      members -= [:name] if value.class.name.end_with?("::LocalWrite")
      members -= [:target] if value.class.name.end_with?("Assign", "Assignment")
      [value] + members.flat_map { |member| nodes(value.public_send(member)) }
    else []
    end
  end

  def rubyvm_ranges(value)
    case value
    when Array then value.flat_map { |item| rubyvm_ranges(item) }
    when RubyVM::AbstractSyntaxTree::Node
      [[value.first_lineno, value.first_column, value.last_lineno, value.last_column]] +
        rubyvm_ranges(value.children)
    else []
    end
  end
end
