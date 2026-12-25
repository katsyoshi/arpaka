# frozen_string_literal: true

require "prism"

# Compares keyword arguments and hash literals with Prism, because
# RubyVM::AbstractSyntaxTree represents both as HASH.
module KeywordArgumentCompatibility
  SOURCES = [
    "f(a: 1)",
    "f({a: 1})",
    "f a: 1",
    "f({})",
    "f({a: 1}, b: 2)",
    "f({a: 1}, {b: 2})",
    "f(a: {b: 1})",
    "f({a: 1} => {b: 2})",
    "f({a: g(b: 1)})",
    "f(1, a: 1)",
    "f(a: 1,)",
    "f(1, a: 1,)",
    "f({a: 1},)",
    "f(\"a\" => 1, \"b\": 2)",
    "f(a:)",
    "f(**h)",
    "f({**h})",
    "f(**nil)",
    "f(*a, b: 1)",
    "f(*a, {b: 1})",
    "f(a: 1, &b)",
    "f({a: 1}, &b)",
    "f(*a, **h, &b)",
    "f(a: 1) { b }",
    "f a: 1 do b end",
    "f.(a: 1)",
    "x.f(a: 1)",
    "x.f({a: 1})",
    "x&.f a: 1",
    "X::f(a: 1,)",
    "x.y = {a: 1}",
    "x[a: 1]",
    "x[{a: 1}]",
    "x[1, a: 1]",
    "[a: 1]",
    "[{a: 1}]",
    "[1, a: 1]",
    "[*a, b: 1]",
    "def m(*, **, &) = f(*, **, &)",
    "def m = super(a: 1)",
    "def m = super({a: 1})",
    "def m = super(1, a: 1,)",
    "def m = super(a: 1, &b)",
    "def m; super a: 1; end",
    "def m; yield(a: 1); end",
    "def m; yield({a: 1}); end",
    "def m; yield 1, a: 1; end",
    "def m; return :a => 1; end",
    "def m; return 1, :a => 1; end",
    "def m; return f(a: 1), {b: 1}; end",
    "f { next :a => 1 }",
    "f { break 1, :a => 1 }"
  ].freeze

  module_function

  # The kind and byte range of each hash, in source order.
  def prism(source)
    parsed = Prism.parse(source)
    raise ArgumentError, "invalid source: #{source}" if parsed.failure?

    result = []
    queue = [[parsed.value, nil]]
    until queue.empty?
      node, parent = queue.shift
      kind = case node
      when Prism::HashNode then :HashLiteral
      when Prism::KeywordHashNode then keyword_arguments?(parent) ? :KeywordArguments : :HashLiteral
      end
      result << [kind, node.location.start_offset, node.location.end_offset] if kind
      # An argument list belongs to the node that receives it.
      queue.concat(node.compact_child_nodes.map { |child| [child, node.is_a?(Prism::ArgumentsNode) ? parent : node] })
    end
    sort(result)
  end

  def arpaka(frontend, source)
    result = frontend.parse_with_locations(source)
    sort(result.locations.filter_map do |node, location|
      kind = node.class.name.split("::").last.to_sym
      [kind, location.start_offset, location.end_offset] if [:HashLiteral, :KeywordArguments].include?(kind)
    end)
  end

  # An array, `return`, `break` and `next` turn the pairs into a hash.
  def keyword_arguments?(parent)
    [Prism::ArrayNode, Prism::ReturnNode, Prism::BreakNode, Prism::NextNode].none? { |type| parent.is_a?(type) }
  end

  def sort(hashes) = hashes.sort_by { |kind, first, last| [first, -last, kind] }
end
