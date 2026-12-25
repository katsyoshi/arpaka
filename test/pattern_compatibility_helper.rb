# frozen_string_literal: true

require_relative "rubyvm_reference_helper"
require_relative "../benchmark/compatibility"

# Pattern syntax shared by every supported Ruby grammar profile.
module PatternCompatibility
  PATTERNS = <<~'PATTERNS'.lines(chomp: true).freeze
    [a, b, c]
    [a, b, c, d]
    [a, *, b]
    [a, *]
    [a, ]
    [a]
    [*r, b, c]
    [a, *r, b, c]
    [*, b, c, *]
    [*x, b, *y]
    a, b
    a, b, c
    a,
    a, *r
    *r, a
    *, a, *
    A
    A::B
    A::B::C
    ::A
    ::A::B
    A()
    A[]
    A(b)
    A[b, c, d]
    A(b, *c, d)
    A(*, b, *c)
    A::B[*, b, *]
    A::B::C(k:)
    ::A(b)
    (1 | 2)
    (A => n)
    A | B | nil
    A(b) => n
    [A => n, *]
    {}
    {k:}
    {k: 1, l:}
    {k:, **r}
    {k:, **nil}
    {**nil}
    {**r}
    {**}
    {"k": 1}
    {"k":}
    k: 1
    k:, l: A(m)
    {k: {l: [m, *n]}}
    %w[a b]
    %i[a b]
    %W[a b]
    %I[a b]
    "s"
    "s#{1}"
    :s
    /r/
    1..
    ..1
    1...2
    "a".."b"
    nil
    self
    true
    -1
    -> (v) { v }
    ^o
    ^@o
    ^$o
    ^(o + 1)
    [^o, ^o]
    x if x > 1
    [x, y] unless x == y
    {x:} if x
  PATTERNS

  EXPRESSIONS = ["a in b", "a => b", "a in [b, *c]", "a => A[b:]", "p(1) if a in {b:}"].freeze

  # RubyVM represents captures and pinned locals with different nodes at the
  # top level, in a method and in a block.
  def self.sources
    PATTERNS.flat_map do |pattern|
      [
        "o = 0; case z; in #{pattern} then [x, n, r]; end",
        "def m(o); case z; in #{pattern} then 1; else 2; end; end",
        "o = 0; foo { case z; in #{pattern} then [n, r]; end }"
      ]
    end + EXPRESSIONS
  end

  def self.rubyvm(source)
    tree = RubyVMReference.parse(source, keep_script_lines: false)
    normalized = Compatibility::Normalizer.new.rubyvm(tree.children.fetch(2))
    normalized.first == :sequence ? normalized : [:sequence, [normalized]]
  end

  def self.arpaka(frontend, source)
    RubyVMReference.keyword_arguments_as_hash(Compatibility::Normalizer.new.arpaka(frontend.parse(source)))
  end
end
