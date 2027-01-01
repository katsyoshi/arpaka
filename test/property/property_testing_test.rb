# frozen_string_literal: true

require "property/source_property_helper"

# Tests the helpers that run and compare properties with ones that must fail.
class PropertyTestingTest < Test::Unit::TestCase
  include SourceProperties

  NUMBERS = Pbt.array(Pbt.integer(min: 0, max: 99), max: 10)
  LINES = Pbt.array(Pbt.tuple(Pbt.constant_from("a", "\t", "é"), Pbt.constant_from("\n", "\r\n")), max: 8)

  test "a seed gives the same inputs in every run and for every number of cases" do
    first = inputs("numbers", seed: 5, cases: 50)

    srand(1)
    assert_equal(first, inputs("numbers", seed: 5, cases: 50))
    inputs("other", seed: 5, cases: 50)
    rand
    assert_equal(first, inputs("numbers", seed: 5, cases: 200).first(50))
    assert_not_equal(first, inputs("numbers", seed: 6, cases: 50))
    assert_not_equal(first, inputs("other", seed: 5, cases: 50))
  end

  test "failures are shrunk and can be reproduced" do
    fail_on = ->(numbers) { mismatch if numbers.count { |number| number > 20 } >= 2 }
    report = PropertyTesting.run("numbers", NUMBERS, seed: 7, cases: 100, &fail_on)

    assert_equal([21, 21], report.shrunk)
    assert_operator(report.trial, :>, 1)
    assert_equal(inputs("numbers", seed: 7, cases: report.trial).last, report.original)
    again = PropertyTesting.run("numbers", NUMBERS, seed: 7, cases: report.trial, &fail_on)
    assert_equal([report.trial, report.original, report.shrunk], [again.trial, again.original, again.shrunk])
    assert_equal({ nil => report.trial - 1 }, PropertyTesting.run("numbers", NUMBERS, seed: 7, cases: report.trial - 1, &fail_on))
  end

  test "shrinking keeps the kind of the failure" do
    report = PropertyTesting.run("kinds", NUMBERS, seed: 1, cases: 100) do |numbers|
      mismatch("long") if numbers.length >= 4
      raise ArgumentError, "short" if numbers.length == 1
    end

    assert_equal("long", report.failure.kind)
    assert_equal([0, 0, 0, 0], report.shrunk)
  end

  test "shrinking stops at a limit" do
    calls = 0
    report = PropertyTesting.run("limit", Pbt.array(Pbt.integer(min: 0, max: 1 << 200), min: 60, max: 60), seed: 1, cases: 1) do |numbers|
      calls += 1
      mismatch if numbers.sum > 1 << 200
    end

    assert_equal(:max_shrinks, report.stop_reason)
    assert_operator(calls, :<=, PropertyTesting::MAX_SHRINKS + 1)
    assert_match(/stopped at the limit/, report.to_s)
  end

  test "errors that are no StandardError are failures" do
    [SyntaxError, SystemStackError, NotImplementedError].each do |error|
      report = PropertyTesting.run("errors", NUMBERS, seed: 1, cases: 1) { raise error, "reason" }
      assert_equal("unexpected #{error}", report.failure.kind)
    end
  end

  test "reports show what is needed to reproduce a failure" do
    report = PropertyTesting.run("line \"ends\"", LINES, render: :join.to_proc, seed: 3, cases: 100,
      command: ->(seed, trial) { "PBT_SEED=#{seed} PBT_CASES=#{trial} run" }) do |source|
      mismatch if source.include?("\t\r\n") && source.include?("é\n")
    end

    assert_include(["\t\r\né\n", "é\n\t\r\n"], report.shrunk)
    text = report.to_s
    assert_include(text, "Property failed: line \"ends\"")
    assert_include(text, "kind:     different")
    assert_match(/shrunk: .*\\t\\r\\n/, text)
    assert_match(/shrunk: .*\\u00E9\\n/, text)
    assert_match(/seed:     3$/, text)
    assert_include(text, "versions: #{RUBY_DESCRIPTION}, pbt #{Pbt::VERSION}")
    assert_match(/expected: one$/, text)
    assert_match(/actual:   two$/, text)
    assert_include(text, "PBT_SEED=3 PBT_CASES=#{report.trial} run")
  end

  test "settings come from the environment" do
    with_env("PBT_SEED" => "12", "PBT_CASES" => "34") { assert_equal([12, 34], [PropertyTesting.seed, PropertyTesting.cases]) }
    with_env("PBT_SEED" => nil, "PBT_CASES" => "") do
      assert_equal([PropertyTesting::DEFAULT_SEED, PropertyTesting::DEFAULT_CASES], [PropertyTesting.seed, PropertyTesting.cases])
    end
    ["0", "-1", "many"].each do |value|
      with_env("PBT_CASES" => value) { assert_raise(ArgumentError, value) { PropertyTesting.cases } }
    end
  end

  test "only documented errors for invalid code are a rejection" do
    lexer_error = frontend { raise GeneratedRubyFrontend::LexerError, "invalid" }
    unsupported = frontend { raise GeneratedRubyFrontend::UnsupportedSyntax.new("rule", 1) }
    broken = frontend { raise NoMethodError, "broken" }

    assert_equal(:rejected, compare_source("1 +", frontend: lexer_error))
    assert_equal("valid code rejected", assert_raise(PropertyTesting::Failure) { compare_source("1", frontend: lexer_error) }.kind)
    accepting = frontend { GeneratedRubyFrontend.parse("1") }
    assert_equal("invalid code accepted", assert_raise(PropertyTesting::Failure) { compare_source("1 +", frontend: accepting) }.kind)
    ["1", "1 +"].each do |source|
      assert_raise(GeneratedRubyFrontend::UnsupportedSyntax) { compare_source(source, frontend: unsupported) }
      assert_raise(NoMethodError) { compare_source(source, frontend: broken) }
    end
  end

  test "values of another type or encoding are different" do
    { "1" => "1.0", "0.0" => "-0.0", "1r" => "1", "\"a\"" => "\"b\"", "\"\\n\"" => "\"\\r\\n\"" }.each do |source, other|
      error = assert_raise(PropertyTesting::Failure, source) do
        compare_values(source, frontend: frontend { GeneratedRubyFrontend.parse(other) })
      end
      assert_equal("different values", error.kind)
      assert_equal(:accepted, compare_values(source))
    end
  end

  def inputs(name, **options)
    [].tap { |list| PropertyTesting.run(name, NUMBERS, **options) { |numbers| list << numbers } }
  end

  def mismatch(kind = "different") = raise(PropertyTesting::Failure.new(kind, expected: "one", actual: "two"))

  # A frontend that returns or raises what a test needs.
  def frontend(&parse)
    Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      define_singleton_method(:parse) { |_source| parse.call }
    end
  end

  def with_env(values)
    saved = values.to_h { |name, _| [name, ENV[name]] }
    ENV.update(values)
    yield
  ensure
    ENV.update(saved)
  end
end
