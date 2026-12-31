# frozen_string_literal: true

require "test_helper"
require_relative "../../tool/external_sources"
require_relative "../location_compatibility_helper"
require_relative "../parameter_compatibility_helper"
require_relative "../pattern_compatibility_helper"
require_relative "../profile_builder_helper"
require_relative "../rubyvm_compatibility_helper"
require_relative "../syntax_compatibility_helper"
require "erb"

class Ruby33ProfileTest < Test::Unit::TestCase
  PROFILE = Arpaka::Ruby::Profile.send(:load, "profiles/ruby_3_3.rb", "ruby-3.3")
  UNSUPPORTED_RULES = {
    29 => ["stmt: \"`alias'\" \"global variable\" \"numbered reference\"", 2385],
    53 => ["command_asgn: backref \"operator-assignment\" lex_ctxt command_rhs", 2592],
    229 => ["arg: backref \"operator-assignment\" lex_ctxt arg_rhs", 3323]
  }.freeze

  test "records the stable Ruby 3.3 source profile" do
    assert_equal("v3_3_10", PROFILE.fetch("source_tag"))
    assert_equal("343ea050023cfc0374fdea6fdf625b2f57b716a4", PROFILE.fetch("source_revision"))
    assert_equal("0347b145280f89b0052aaaa506aa2022c9abdfa2c37677203d53a1a2b3e35861",
      PROFILE.fetch("source_sha256"))
  end

  test "classifies every Ruby 3.3 production" do
    actions = PROFILE.fetch("actions")

    assert_false(actions.empty?)
    assert_equal((1..782).to_a, actions.keys.sort)
    assert_false(actions.values.any? { |classification, _| classification == "pass_through" })
    assert_equal([29, 53, 229], actions.filter_map do |id, (classification, _)|
      id if classification == "unsupported"
    end)
    assert_include(actions.values.map(&:last), "@builder.body_nodes($1)")
    assert_include(actions.values.map(&:last), "@builder.ternary($1, $3, $6)")
    assert_equal("@builder.defined_call($4)", actions.fetch(261).last)
    assert_equal("@builder.case_node($2 || @builder.literal(nil), @builder.case_parts($5).first, @builder.case_parts($5).last)",
      actions.fetch(353).last)
    assert_equal("@builder.lambda_node($6, $8)", actions.fetch(456).last)
    assert_equal("@builder.body_nodes($2)", actions.fetch(594).last)
    assert_equal("@builder.append_arguments($1, $2)", actions.fetch(609).last)
  end

  test "generated Ruby 3.3 builder uses metadata for unsupported actions" do
    metadata = UNSUPPORTED_RULES.map do |id, (rule, line)|
      { "id" => id, "rule" => rule, "line" => line, "status" => "unsupported" }
    end
    template = File.read(File.expand_path("../../lib/arpaka/ruby/runtime/detailed/builder.rb.erb", __dir__))
    builder_source = ERB.new(template, trim_mode: "-").result_with_hash(rules: metadata, runtime: {})
    namespace = Module.new
    namespace.const_set(:UnsupportedSyntax, Class.new(StandardError) do
      attr_reader :rule, :line

      def initialize(rule, line)
        @rule, @line = rule, line
      end
    end)
    namespace.module_eval(builder_source)
    builder = namespace.const_get(:Builder, false).new

    UNSUPPORTED_RULES.each do |id, (rule, line)|
      classification, expression = PROFILE.fetch("actions").fetch(id)
      assert_equal("unsupported", classification)
      assert_equal("@builder.unsupported(#{id})", expression)
      error = assert_raise(namespace::UnsupportedSyntax) { builder.unsupported(id) }
      assert_equal(rule, error.rule)
      assert_equal(line, error.line)
    end
  end

  test "generated Ruby 3.3 frontend reports unsupported syntax with rule metadata" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33RegressionFrontend")
    { "alias $x $1" => 29, "$1 += foo 2" => 53, "$1 += 2" => 229 }.each do |source, id|
      rule, line = UNSUPPORTED_RULES.fetch(id)
      error = assert_raise(frontend::UnsupportedSyntax) { frontend.parse(source) }
      assert_equal(rule, error.rule)
      assert_equal(line, error.line)
    end
  end

  test "actions call only methods that the profile's builder defines" do
    assert_empty(ProfileBuilder.undefined_methods(PROFILE))
  end

  test "Ruby 3.3 patterns agree with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33PatternFrontend")
    PatternCompatibility.sources.each do |source|
      assert_equal(PatternCompatibility.rubyvm(source), PatternCompatibility.arpaka(frontend, source), source)
    end
  end

  test "anonymous arguments of Ruby 3.3 are forwarded only from parameters of the method" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33ForwardingFrontend")
    [
      "f(...)", "f(*)", "f(**)", "f(&)", "def f(*a); g(*); end", "def f(...); g(*); end", "def f(...); def h; g(...); end; end",
      "->(...) { f(...) }", "def f(*a, ...); end", "def f(*); proc { |*| g(*) }; end", "def f(...); g(...) { }; end",
      "def _1; end", "def self._1; end"
    ].each { |source| assert_raise(frontend::ParseError, source) { frontend.parse(source) } }
    [
      "def f(...); proc { g(1, ...) }; end", "def f(*, **, &); ->(x) { g(*, **, &) }; end", "def f a, ...\n g(...)\nend", # Only Ruby 3.3 accepts this.
      "def f(...); g(&); end",
      "def _10; end", "def _1=(a); end"
    ].each { |source| assert_nothing_raised(source) { frontend.parse(source) } }
  end

  test "Ruby 3.3 rejects invalid code that the grammar accepts" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33InvalidFrontend")
    SyntaxCompatibility::INVALID_SOURCES.each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    # Ruby 4.0 rejects alternatives after a variable.
    (SyntaxCompatibility::VALID_SOURCES + ["1 => [a, 1 | 2]", "1 => {a:, **a}"]).each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
  end

  test "Ruby 3.3 parameters agree with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33ParameterFrontend")
    ParameterCompatibility.sources.each do |source|
      assert_equal(ParameterCompatibility.rubyvm(source), ParameterCompatibility.arpaka(frontend, source), source)
    end

    # Ruby 3.3 has no implicit `it` parameter.
    block = frontend.parse("foo { it }").statements.first
    assert_equal(:none, block.parameters.kind)
    assert_equal([frontend::AST::BareCall.new(:it)], block.body)
    ["->() { it }", "proc { || it }", "->(x) { it }", "-> { it + _1 }"].each { |source| assert_nothing_raised(source) { frontend.parse(source) } }
    ["->() { _1 }", "proc { || _1 }", "proc { |x| _1 }", "proc { _1; proc { _2 } }"].each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
  end

  test "Ruby 3.3 rejects invalid parameter names" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33NameFrontend")
    ["_1 = 1", "->(_1) {}", "proc { |a, (b, a)| }", "->(a; a) {}", "def f(a, *a); end", "->(x = _1) {}"].each do |source|
      assert_raise(frontend::ParseError, source) { frontend.parse(source) }
    end
    ["_10 = 1", "proc { |_a, (_a, b), c = 1; _a| }", "def f(_, _, a = 1, b: 2, **c, &d); end", "->(x = it) { x }"].each do |source|
      assert_nothing_raised(source) { frontend.parse(source) }
    end
  end

  test "Ruby 3.3 syntax agrees with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33SyntaxFrontend")
    # Ruby 4.0 still drops part of these two forms.
    (SyntaxCompatibility.sources + ["def m = foo 1 rescue 2", "foo 1 do end.bar 2"]).each do |source|
      assert_equal(SyntaxCompatibility.rubyvm(source), SyntaxCompatibility.arpaka(frontend, source), source)
    end
  end

  test "Ruby 3.3 ASTs have the same meaning as RubyVM" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33MeaningFrontend")
    RubyVMCompatibility::SOURCES.each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(frontend, source), source)
    end
  end

  test "Ruby 3.3 source ranges agree with RubyVM" do
    parse_y = ExternalSources.path("ruby_3_3") || omit("Run rake test:sources")

    frontend = Arpaka.compile(parse_y: parse_y, class_name: "Ruby33LocationFrontend")
    LocationCompatibility::SOURCES.each do |source|
      assert_equal([], LocationCompatibility.mismatches(frontend, source), source)
    end
    LocationCompatibility::LOCATED_SOURCES.each do |source|
      assert_equal([], LocationCompatibility.unlocated(frontend, source), source)
    end
  end
end
