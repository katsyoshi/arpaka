# frozen_string_literal: true

require_relative "pattern_compatibility_helper"

# General syntax shared by every supported Ruby grammar profile.
module SyntaxCompatibility
  SOURCES = <<~'SOURCES'.lines(chomp: true).freeze
    foo(*a)
    foo(1, *a, 2)
    foo *a
    foo(&b)
    foo(1, &b)
    foo(a: 1, &b)
    foo(1, a: 2, &b)
    foo(1, a: 2,)
    foo(a: 1,)
    def m(*) = foo(*)
    def m(**) = foo(**)
    def m(&) = foo(&)
    [1, *a]
    [*a, 1]
    {}
    {a: 1}
    {1 => 2}
    {"a": 1}
    {"a#{b}": 1}
    {**b}
    {a:}
    a = 1; {a:}
    ::A
    A::B
    ::A::B
    A::B::C.new
    ::A = 1
    A::B = 1
    class ::A; end
    class A::B < C; end
    module A::B; end
    class << self; a; end
    def (a).m; end
    def m; return; end
    def m; return 1; end
    def m; return 1, 2; end
    def m; return foo 1; end
    loop { break 1 }
    loop { next 1 }
    a, *b = 1, 2
    *a, b = c
    a, *b, c = d
    a, * = b
    *, a = b
    * = a
    a, *, b = c
    a.b, c = 1, 2
    a&.b = 1
    a::b, c = 1, 2
    a = 1, 2
    a = *b
    a = 1, *b
    a.b = 1, 2
    a = foo 1
    A = foo 1
    a.b = foo 1
    a::b = 1
    a::b += 1
    a.b ||= 1
    a[1] += 1
    defined?(a)
    defined? @a
    defined?(a.b)
    case a when 1 then b else c end
    case a when 1, 2 then b when 3 then c end
    case a when *b then c end
    case when a then b else c end
    begin; a; ensure; b; end
    begin; a; rescue; b; else; c; ensure; d; end
    begin; a; rescue E, F => e; b; end
    begin; a; rescue *E; b; end
    begin; a; end
    a.()
    a::()
    a&.(1)
    foo?
    foo!
    %w[a#{b} c]
    %W[a#{b}c d]
    %I[a#{b}c d]
    %w[]
    "#@a b"
    "#$a b"
    "a" "b#{c}"
    /a#{b}/
    :"a#{b}"
    __LINE__
    __ENCODING__
    __FILE__
    BEGIN { a }
    END { a }
    alias $a $~
    x = begin; 1; end
    (a)
    foo bar 1
    foo(bar 1)
    foo a: 1 do end
    super(*a, &b)
    not a
    def m = foo 1
    def m() = a rescue b
    a.b.c d do |x| x end
    a ? b : c
    -> { _1 }
    while a; b; end
    begin; a; end while b
    for a, b in c do d end
    if a then b elsif c then d else e end
  SOURCES

  def self.sources = SOURCES

  def self.rubyvm(source) = PatternCompatibility.rubyvm(source)

  def self.arpaka(frontend, source) = PatternCompatibility.arpaka(frontend, source)
end
