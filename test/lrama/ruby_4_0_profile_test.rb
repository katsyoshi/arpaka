# frozen_string_literal: true

require "test_helper"
require_relative "../generated_frontend_helper"
require_relative "../location_compatibility_helper"
require_relative "../parameter_compatibility_helper"
require_relative "../pattern_compatibility_helper"
require_relative "../rubyvm_compatibility_helper"
require_relative "../syntax_compatibility_helper"

class Ruby40ProfileTest < Test::Unit::TestCase
  include CapturedWarnings

  # Forms whose rules differ between the 4.0 releases and `vendor/ruby`.
  CHANGED_SOURCES = [
    "END { a }",
    "return 1, 2",
    "return foo 1",
    "loop { break 1, 2 }",
    "loop { next foo 1 }",
    "f { |a,| a }",
    "-> { it }",
    "-> { _1 }",
    "->() { 1 }",
    "->(a; b) { a }",
    "-> a, b = 1 { a }",
    "def m; end",
    "def m(); end",
    "def m a, b = 1; end",
    "def m(...) = f(...)"
  ].freeze

  # Every order of parameters that has a rule of its own, for methods, lambdas and blocks.
  PARAMETERS = ["a, ", ""].product(["b = 1, ", ""], ["*c, ", ""], ["d, ", ""],
    ["e:, f: 1, **g, &h", "e:, f: 1, **nil", "e:, &h", "e: 1", "**g, &h", "**g", "**nil", "&h", ""])
    .map { |parts| parts.join.delete_suffix(", ") }.uniq.freeze

  # Forms that Ruby 4.1 introduced.
  INVALID_SOURCES = [
    "def m(a, b,); end",
    "def m(a,\n  b,\n) = a",
    "def m(a = 1,); end",
    "def m(*a,); end",
    "def m(a:,); end",
    "def m(**a,); end",
    "def self.m(a,); end",
    "def m(&nil); end",
    "f { |&nil| }",
    "->(&nil) {}",
    "foo(bar 1 do 2 end)",
    "->(a,) {}"
  ].freeze

  def self.frontend
    @frontend ||= Arpaka.compile(ruby_source: RUBY_4_0_SOURCE, class_name: "Ruby40Frontend")
  end

  def frontend
    self.class.frontend
  end

  test "every rule with an Action in the shared Actions has one in Ruby 4.0" do
    grammar, inventory = Arpaka::Ruby::Grammar.load_upstream(RUBY_4_0_SOURCE)
    profile = Arpaka::Ruby::Profile.select(grammar)
    assert_equal("ruby-4.0", profile.fetch("name"))

    actions = Arpaka::Ruby::Profile.actions(profile, inventory)
    missing = inventory.select { |rule| actions.fetch(rule.fetch("id"))&.first.then { |kind| kind.nil? || kind == "unsupported" } }
    # Assigning to a back reference such as $1 is a syntax error.
    assert_equal(["backref tOP_ASGN lex_ctxt command_rhs", "backref tOP_ASGN lex_ctxt arg_rhs"],
      missing.map { |rule| rule.fetch("rhs").join(" ") })
  end

  test "the vendored source matches the profile" do
    manifest = JSON.parse(File.read(File.join(RUBY_4_0_SOURCE, "source.json")))
    profile = Arpaka::Ruby::Profile.ruby_4_0
    assert_equal(manifest.values_at("revision", "files"), profile.values_at("source_revision", "source_files"))

    generated, warnings = capture_warnings { Arpaka.generate(ruby_source: RUBY_4_0_SOURCE, class_name: "RecordedFrontend") }
    assert_equal("", warnings)
    assert_include(generated, "# Ruby source profile: v4_0_10\n")
  end

  test "Ruby 4.0 agrees with RubyVM" do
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

  test "every order of parameters agrees with RubyVM" do
    PARAMETERS.each do |parameters|
      ["def m(#{parameters}) = a", "->(#{parameters}) { a }", "f { |#{parameters}| a }"].each do |source|
        expected = begin
          RubyVMCompatibility.rubyvm(source)
        rescue SyntaxError
          assert_raise(frontend::ParseError, source) { frontend.parse(source) }
          next
        end
        assert_equal(expected, RubyVMCompatibility.arpaka(frontend, source), source)
      end
    end
  end

  # Ruby 4.1 decides the opposite for each of these.
  test "expressions without a value are found as in Ruby 4.0" do
    ["(return; 1)", "(case a; when 1; return; else; return; end)", "(case a; in 1; return; else; return; end)",
      "begin; 1; rescue; return; else; return; end"].each do |value|
      assert_nothing_raised(value) { frontend.parse("def m; z = #{value}; end") }
    end
    assert_raise(frontend::ParseError) do
      frontend.parse("def m; z = begin; return; rescue; 1; else; return; end; end")
    end
  end

  test "Ruby 4.0 rejects invalid code that the grammar accepts" do
    SyntaxCompatibility::INVALID_SOURCES.each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    SyntaxCompatibility::VALID_SOURCES.each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
  end

  # Ruby 4.1 decides the opposite for each of these.
  test "variables in patterns are checked as in Ruby 4.0" do
    assert_nothing_raised { frontend.parse("1 => {a:, **a}") }
    ["1 => [a, 1 | 2]", "1 => {a: b, c: 1 | 2}"].each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
  end

  test "Ruby 4.0 source ranges agree with RubyVM" do
    LocationCompatibility::SOURCES.each do |source|
      assert_equal([], LocationCompatibility.mismatches(frontend, source), source)
    end
    LocationCompatibility::LOCATED_SOURCES.each do |source|
      assert_equal([], LocationCompatibility.unlocated(frontend, source), source)
    end
  end

  test "syntax new in Ruby 4.1 is rejected" do
    INVALID_SOURCES.each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
      next if RUBY_VERSION >= "4.1"

      assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
    end
  end
end
