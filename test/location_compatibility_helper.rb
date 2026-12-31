# frozen_string_literal: true

require_relative "rubyvm_reference_helper"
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
    "class A < B; def x; end; end\nmodule C::D; end\nclass << self; a; end\n",
    "x.<< :a\nf(b)[]\ny = :case\nalias :a :b if c\nundef a=, []\n",
    "\"mod\"::A\ndef (a).b(c) [c] end\n%r+\\++\n%\\a\\\n",
    "f(<<\"\", 1)\na\n\ndef m; yield[1]; yield - 1; end\n"
  ].freeze

  PARAMETERS = ["a", "*r", "*", "a, *r, y, z", "*, z", "a, o = 1", "a, o = 1, *r, z, k:, l: 1, **m, &b",
    "o = 1, z", "**nil", "**", "&", "*r, z, &b", "(a, b), c", "(a, *b, c)", "(*, c)", "(*b)",
    "(a, (b, *c), d)", "a, (b, c), *r, (d, *e, f)"].freeze

  # Sources in which every node except the parameters of a plain block has a range.
  LOCATED_SOURCES = (SOURCES + PARAMETERS.flat_map do |parameters|
    ["f { |#{parameters}| }", "->(#{parameters}) {}", "def m(#{parameters}); end"]
  end + [
    "f { |a,| }", "f { |a, *r, z; b, c| }", "f { |;b| }", "-> a, *r, z { }",
    "a, (b, *c), *d, e = 1", "for a, *b in c do end", "alias a b", "undef a, :b",
    "y = 1\ncase x\nin [a, *b, c] then 1\nin {k:, l: 1, **m} if a then 2\nin A(_b) | nil => z\nin ^y\nin [*, 1, *]\nend",
    "x in {a:}", "x => [a, *]", "p(*a, **b, &c)", "p(a:, b: 1, \"c\": 2, f => 1)", "[*a, 1, **b]",
    "class A::B < C; end", "def self.c=(v); end", "A::B::C", "a&.b(1) { }", "a[1, 2] ||= 3", "a = 1, *b",
    "@a, @@b, $c, D, E::F, g.h = 1", "a ? b : c", "(..1)", "/(?<z>a)/ =~ b; z", "a b c, d: 1 do |e| end",
    "+2.abs; -3.a; [+1, +2r, -1i]; +2 ** 3"
  ]).freeze

  # RubyVM has no node for these, or gives it another meaning.
  UNCOMPARED = %w[Program Pair BlockParameters].freeze

  module_function

  # Ranges of nodes that are missing or that no RubyVM node has.
  def mismatches(frontend, source)
    ranges = rubyvm_ranges(RubyVMReference.parse(source))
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

  def unlocated(frontend, source)
    result = frontend.parse_with_locations(source)
    nodes(result.ast, targets: true).select { |node| result.location(node).nil? }.reject do |node|
      node.is_a?(frontend::AST::BlockParameters) && node.kind == :none
    end
  end

  def nodes(value, targets: false)
    case value
    when Array then value.flat_map { |item| nodes(item, targets: targets) }
    when Data
      # RubyVM has no node for the target of an assignment.
      members = value.members
      members -= [:name] if !targets && value.class.name.end_with?("::LocalWrite")
      members -= [:target] if !targets && value.class.name.end_with?("Assign", "Assignment")
      [value] + members.flat_map { |member| nodes(value.public_send(member), targets: targets) }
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
