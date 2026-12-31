# frozen_string_literal: true

require "test_helper"
require_relative "../generated_frontend_helper"
require_relative "../keyword_argument_compatibility_helper"
require_relative "../location_compatibility_helper"
require_relative "../parameter_compatibility_helper"
require_relative "../pattern_compatibility_helper"
require_relative "../rubyvm_compatibility_helper"
require_relative "../syntax_compatibility_helper"

class Ruby41ProfileTest < Test::Unit::TestCase
  include CapturedWarnings

  # Forms whose rules changed in Ruby 4.1. Older versions of Ruby parse them too.
  CHANGED_SOURCES = [
    "begin; a; rescue; b; else; c; ensure; d; end",
    "begin; a; ensure; d; end",
    "begin; rescue A, B; end",
    "begin; rescue A, *B; end",
    "begin; rescue *A; end",
    "begin; rescue *A, B, *C => e; retry; end",
    "case x; when a, *b, c; 1; when *d; 2; else; 3; end",
    "a = *b",
    "a = 1, *b",
    "a, b = *c, 1",
    "return 1, 2",
    "return foo 1",
    "loop { break 1, 2 }",
    "loop { next foo 1 }",
    "for a, b in c do d end",
    "class << self; def x = 1; end",
    "def f(a) = puts a",
    "def self.f = 1",
    "-> { _1 }",
    "->(a) do a end",
    "foo { |a| a }",
    "foo(bar 1)",
    "case x; in 1 | 2 | [3] then a; end"
  ].freeze

  # Forms that Ruby 4.1 introduced, with a spelling that Ruby 4.0 accepts too.
  NEW_SOURCES = {
    "foo(bar 1 do 2 end)" => "foo((bar 1 do 2 end))",
    "def m(a, b,); end" => "def m(a, b); end",
    "def m(a,\n  b,\n) = a" => "def m(a,\n  b\n) = a",
    "def m(a = 1,); end" => "def m(a = 1); end",
    "def m(*a,); end" => "def m(*a); end",
    "def m(a:, b: 1,); end" => "def m(a:, b: 1); end",
    "def m(**a,); end" => "def m(**a); end",
    "def m(**nil,); end" => "def m(**nil); end",
    "def self.m(a,); end" => "def self.m(a); end"
  }.freeze

  # Forms that Ruby 4.1 introduced, without an older spelling.
  NO_BLOCK_SOURCES = [
    "def m(&nil); end",
    "def m(a, b = 1, *c, d:, **e, &nil); end",
    "def m(**nil, &nil) = 1",
    "f { |&nil| }",
    "f { |a, &nil| a }",
    "->(a, &nil) { a }"
  ].freeze

  # A trailing comma is only allowed after some parameters of a method in parentheses.
  INVALID_SOURCES = [
    "def m(,); end",
    "def m(&a,); end",
    "def m(&nil,); end",
    "def m(...,); end",
    "def m a,\nend",
    "->(a,) {}"
  ].freeze

  def self.frontend
    @frontend ||= Arpaka.compile(ruby_source: RUBY_4_1_SOURCE, class_name: "Ruby41Frontend")
  end

  def frontend
    self.class.frontend
  end

  test "every rule with an Action in Ruby 4.0 has one in Ruby 4.1" do
    grammar, inventory = Arpaka::Ruby::Grammar.load_upstream(RUBY_4_1_SOURCE)
    profile = Arpaka::Ruby::Profile.select(grammar)
    assert_equal("ruby-4.1", profile.fetch("name"))

    actions = Arpaka::Ruby::Profile.actions(profile, inventory)
    missing = inventory.select { |rule| actions.fetch(rule.fetch("id"))&.first.then { |kind| kind.nil? || kind == "unsupported" } }
    # Assigning to a back reference such as $1 is a syntax error.
    assert_equal(["backref tOP_ASGN lex_ctxt command_rhs", "backref tOP_ASGN lex_ctxt arg_rhs"],
      missing.map { |rule| rule.fetch("rhs").join(" ") })
  end

  test "the vendored source matches the profile" do
    manifest = JSON.parse(File.read(File.join(RUBY_4_1_SOURCE, "source.json")))
    profile = Arpaka::Ruby::Profile.ruby_4_1
    assert_equal(manifest.values_at("revision", "files"), profile.values_at("source_revision", "source_files"))

    generated, warnings = capture_warnings { Arpaka.generate(ruby_source: RUBY_4_1_SOURCE, class_name: "RecordedFrontend") }
    assert_equal("", warnings)
    assert_include(generated, "# Ruby source profile: v4_1_0\n")
  end

  test "Ruby 4.1 agrees with RubyVM" do
    PatternCompatibility.sources.each do |source|
      assert_equal(PatternCompatibility.rubyvm(source), PatternCompatibility.arpaka(frontend, source), source)
    end
    ParameterCompatibility.sources.each do |source|
      assert_equal(ParameterCompatibility.rubyvm(source), ParameterCompatibility.arpaka(frontend, source), source)
    end
    SyntaxCompatibility.sources.each do |source|
      assert_equal(SyntaxCompatibility.rubyvm(source), SyntaxCompatibility.arpaka(frontend, source), source)
    end
    (RubyVMCompatibility::SOURCES + RubyVMCompatibility::SOURCES_SINCE_3_4 +
      RubyVMCompatibility::SOURCES_SINCE_4_0 + CHANGED_SOURCES).each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(frontend, source), source)
    end
  end

  test "Ruby 4.1 rejects invalid code that the grammar accepts" do
    SyntaxCompatibility::INVALID_SOURCES.each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    SyntaxCompatibility::VALID_SOURCES.each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
  end

  test "variables in patterns are checked as in Ruby 4.1" do
    ["1 => {a:, **a}", "1 => {**a} | 1", "1 => a | 1", "1 => 1 | [2 | 3, a]", "1 => [a, a]"].each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    ["1 => [a, 1 | 2]", "1 => {a: b, c: 1 | 2}", "1 => {_a:, **_a}", "1 => {a:, **b}", "1 => 1 | [2 | 3, _a]"].each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
  end

  # The development revision checks the encoding of `/é/en`.
  test "a last n drops the encoding of a regexp" do
    source = "# encoding: binary\n/é/en"
    assert_nothing_raised { frontend.parse(source) }
    assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse(source) }
    assert_raise(frontend::LexerError) { frontend.parse("# encoding: binary\n/é/ne") }
    assert_nothing_raised(source) { RubyVMReference.parse(source) } unless RUBY_VERSION < "4.1"
  end

  test "keyword arguments are distinct from hash literals" do
    KeywordArgumentCompatibility::SOURCES.each do |source|
      assert_equal(KeywordArgumentCompatibility.prism(source),
        KeywordArgumentCompatibility.arpaka(frontend, source), source)
    end
  end

  test "older profiles represent keyword arguments as hash literals" do
    ["f(a: 1)", "f(a: 1,)", "f(1, a: 1,)", "f(a: 1, &b)", "x[a: 1]"].each do |source|
      kinds = KeywordArgumentCompatibility.arpaka(GeneratedRubyFrontend, source).map(&:first)
      assert_equal([:HashLiteral], kinds, source)
    end
  end

  test "Ruby 4.1 source ranges agree with RubyVM" do
    LocationCompatibility::SOURCES.each do |source|
      assert_equal([], LocationCompatibility.mismatches(frontend, source), source)
    end
    LocationCompatibility::LOCATED_SOURCES.each do |source|
      assert_equal([], LocationCompatibility.unlocated(frontend, source), source)
    end
  end

  test "syntax new in Ruby 4.1 has the AST of its older spelling" do
    NEW_SOURCES.each do |source, older|
      assert_equal(RubyVMCompatibility.arpaka(frontend, older), RubyVMCompatibility.arpaka(frontend, source), source)
      next if RUBY_VERSION < "4.1"

      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(frontend, source), source)
    end
  end

  test "&nil declares that a method or block accepts no block" do
    parameters = frontend.parse("def m(a, &nil); end").statements.first.arguments
    assert_equal([:a, frontend::AST::Parameter.new(:block_disabled, nil, nil)], parameters)

    NO_BLOCK_SOURCES.each do |source|
      actual = RubyVMCompatibility.arpaka(frontend, source)
      assert_include(actual.inspect, "[:block, false]", source)
      next if RUBY_VERSION < "4.1"

      assert_equal(RubyVMCompatibility.rubyvm(source), actual, source)
    end
  end

  test "misplaced trailing commas in parameters are rejected" do
    INVALID_SOURCES.each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
      assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
    end
  end
end
