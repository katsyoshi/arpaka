# frozen_string_literal: true

require_relative "pattern_compatibility_helper"

# Parameter syntax shared by every supported Ruby grammar profile.
module ParameterCompatibility
  PARAMETERS = <<~'PARAMETERS'.lines(chomp: true).freeze
    a
    a, b
    a, *b
    a, *
    *
    *a
    *a, b
    *, b
    a, *b, c
    a, *, c
    a, b = 1
    a, b = 1, c = 2
    a, b = 1, *c
    a, b = 1, *c, d
    a, b = 1, c
    a = 1
    a = 1, b = 2
    a = 1, *b
    a = 1, *b, c
    a = 1, b
    a = 1, *b, c, k:, **o, &blk
    a = 1, *b, &blk
    k:
    k: 1
    k:, l: 2
    k:, **o
    k: 1, &blk
    k:, **o, &blk
    **o
    **
    **nil
    **o, &blk
    &blk
    a, k:
    a, k: 1, **o, &blk
    a, &blk
    a, b = 1, k: 2
    a, *b, k:
    *a, k:
    *a, &blk
    a, *b, c, k: 1, &blk
    a, b = 1, *c, k:, &blk
    a, b = 1, *c, d, k:, &blk
    a, b = 1, c, k:
    a = 1, k:
    a = 1, b, k:
    *a, b, k:
    (a, b)
    (a, b), c
    a, (b, c)
    (a, *b)
    (a, *b, c)
    (*a, b)
    (*a)
    (*)
    (a, *)
    (a, (b, c))
    a, (b, (c, *d)), e
    (a, b), k: 1
    a, b = a
    a, k: a
  PARAMETERS

  SCOPES = <<~'SCOPES'.lines(chomp: true).freeze
    foo { 1 }
    foo { _1 + _2 }
    -> { _1 }
    a = 1; foo { |b| a + b }
    a = 1; foo { |a| a }; a
    foo { |a| a }; a
    foo { |a| a += 1 }
    foo { |a| c = a; c }; c
    foo { |a| bar { |b| [a, b] } }
    foo { |a| bar { |a| a }; a }
    foo { |a| -> (b) { a + b } }
    ->(a) { foo { |b| a + b } }
    foo(1) { |i| i }.bar { |j| j }
    foo a { |b| b }
    foo::Bar { |a| a }
    super(1) { |a| a }
    def m(a); foo { |b| [a, b] }; b; end
    def m(a, b = a); c = a; c; end; a
    def m(a) a end; def n; a; end
    def m(a, ...); foo(a, ...); end
  SCOPES

  def self.sources
    PARAMETERS.flat_map do |parameters|
      [
        "foo { |#{parameters}| x; a; b; k }",
        "r.foo 1 do |#{parameters}| a; blk end",
        "def m(#{parameters}); a; b; k; o; blk; end"
      ]
    end + SCOPES
  end

  def self.rubyvm(source) = PatternCompatibility.rubyvm(source)

  def self.arpaka(frontend, source) = PatternCompatibility.arpaka(frontend, source)
end
