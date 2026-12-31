# frozen_string_literal: true

require "test_helper"
require_relative "../../tool/external_sources"
require_relative "../location_compatibility_helper"
require_relative "../parameter_compatibility_helper"
require_relative "../pattern_compatibility_helper"
require_relative "../profile_builder_helper"
require_relative "../rubyvm_compatibility_helper"
require_relative "../syntax_compatibility_helper"
require_relative "../../benchmark/compatibility"

class Ruby34ProfileTest < Test::Unit::TestCase
  PROFILE = Arpaka::Ruby::Profile.send(:load, "profiles/ruby_3_4.rb", "ruby-3.4")

  test "uses a distinct AST node for self" do
    assert_include(PROFILE.fetch("runtime").fetch("ast_nodes"), "self")
    assert_include(PROFILE.fetch("runtime").fetch("builder_methods"), "self")
    assert_equal("@builder.self_node", PROFILE.fetch("actions").fetch(672).last)
  end

  test "preserves singleton definition wrappers" do
    assert_equal(["pass_through", "$1"], PROFILE.fetch("actions").fetch(391))
  end

  test "does not collapse self receivers into the self symbol" do
    assert_equal([:self], Compatibility::Normalizer.new.rubyvm(
      RubyVMReference.parse("self", keep_script_lines: false).children.fetch(2)))

    source = "self::Outer::Inner"
    tree = RubyVMReference.parse(source, keep_script_lines: false)
    normalized = Compatibility::Normalizer.new.rubyvm(tree.children.fetch(2))
    assert_equal([:constant_path,
      [:constant_path, [:self], [:symbol, [:bytes, "4f75746572", "US-ASCII"]]],
      [:symbol, [:bytes, "496e6e6572", "US-ASCII"]]], normalized)
  end

  test "actions call only methods that the profile's builder defines" do
    assert_empty(ProfileBuilder.undefined_methods(PROFILE))
  end

  test "Ruby 3.4 patterns agree with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34PatternFrontend")
    PatternCompatibility.sources.each do |source|
      assert_equal(PatternCompatibility.rubyvm(source), PatternCompatibility.arpaka(frontend, source), source)
    end
  end

  test "anonymous arguments of Ruby 3.4 are forwarded only from parameters of the method" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34ForwardingFrontend")
    [
      "f(...)", "f(*)", "f(**)", "f(&)", "def f(*a); g(*); end", "def f(...); g(*); end", "def f(...); def h; g(...); end; end",
      "->(...) { f(...) }", "def f(*a, ...); end", "def f(*); proc { |*| g(*) }; end", "def f(...); g(...) { }; end",
      "def f(...); g(&); end",
      "def _1; end", "def self._1; end"
    ].each { |source| assert_raise(frontend::ParseError, source) { frontend.parse(source) } }
    [
      "def f(...); proc { g(1, ...) }; end", "def f(*, **, &); ->(x) { g(*, **, &) }; end", "def f a, ...\n g(...)\nend",
      "def _10; end", "def _1=(a); end"
    ].each { |source| assert_nothing_raised(source) { frontend.parse(source) } }
  end

  test "Ruby 3.4 rejects invalid code that the grammar accepts" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34InvalidFrontend")
    SyntaxCompatibility::INVALID_SOURCES.each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    # Ruby 4.0 rejects alternatives after a variable.
    (SyntaxCompatibility::VALID_SOURCES + ["1 => [a, 1 | 2]", "1 => {a:, **a}"]).each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
  end

  test "Ruby 3.4 parameters agree with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34ParameterFrontend")
    ParameterCompatibility.sources.each do |source|
      assert_equal(ParameterCompatibility.rubyvm(source), ParameterCompatibility.arpaka(frontend, source), source)
    end

    block = frontend.parse("foo { it }").statements.first
    assert_equal([:"<it>"], block.parameters.value)
    ["->() { it }", "->() { _1 }", "proc { || it }", "->(x) { it }", "-> { it + _1 }", "proc { _1; proc { _2 } }"].each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
  end

  test "Ruby 3.4 rejects invalid parameter names" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34NameFrontend")
    ["_1 = 1", "->(_1) {}", "proc { |a, (b, a)| }", "->(a; a) {}", "def f(a, *a); end", "->(x = _1) {}"].each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    ["_10 = 1", "proc { |_a, (_a, b), c = 1; _a| }", "def f(_, _, a = 1, b: 2, **c, &d); end"].each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
    assert_raise(frontend::ParseError) { frontend.parse("->(x = it) { x }") }
  end

  test "Ruby 3.4 syntax agrees with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34SyntaxFrontend")
    # Ruby 4.0 still drops part of these two forms.
    (SyntaxCompatibility.sources + ["def m = foo 1 rescue 2", "foo 1 do end.bar 2"]).each do |source|
      assert_equal(SyntaxCompatibility.rubyvm(source), SyntaxCompatibility.arpaka(frontend, source), source)
    end
  end

  test "Ruby 3.4 ASTs have the same meaning as RubyVM" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34MeaningFrontend")
    (RubyVMCompatibility::SOURCES + RubyVMCompatibility::SOURCES_SINCE_3_4).each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(frontend, source), source)
    end
  end

  test "Ruby 3.4 source ranges agree with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_4") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby34LocationFrontend")
    LocationCompatibility::SOURCES.each do |source|
      assert_equal([], LocationCompatibility.mismatches(frontend, source), source)
    end
    LocationCompatibility::LOCATED_SOURCES.each do |source|
      assert_equal([], LocationCompatibility.unlocated(frontend, source), source)
    end
  end
end
