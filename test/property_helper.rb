# frozen_string_literal: true

require "test_helper"
require "digest"
require "pbt"
require "shellwords"

# Runs properties with Pbt from Test::Unit. Inputs are plain data that Pbt can
# shrink; `render` turns them into the text or value that is tested.
module PropertyTesting
  DEFAULT_SEED = 1
  DEFAULT_CASES = 100
  MAX_SHRINKS = 1_000
  # Fewer cases say nothing about how often an outcome occurs.
  MIN_CASES_FOR_SHARE = 100

  # A counterexample. Shrinking keeps its kind.
  class Failure < StandardError
    attr_reader :kind, :expected, :actual

    def initialize(kind, expected:, actual:)
      @kind, @expected, @actual = kind, expected, actual
      super("#{kind}: expected #{expected}, got #{actual}")
    end
  end

  # The text of a failed property and the data it is made of.
  Report = Data.define(:property, :seed, :trial, :original, :shrunk, :failure, :stop_reason, :command) do
    def to_s
      <<~TEXT
        Property failed: #{property}
          kind:     #{failure.kind}
          seed:     #{seed}
          versions: #{RUBY_DESCRIPTION}, pbt #{Pbt::VERSION}
          trial:    #{trial}
          original: #{PropertyTesting.show(original)}
          shrunk:   #{PropertyTesting.show(shrunk)}#{" (stopped at the limit of #{MAX_SHRINKS} attempts)" if stop_reason == :max_shrinks}
          expected: #{failure.expected}
          actual:   #{failure.actual}
        Reproduce with:
          #{command}
      TEXT
    end
  end

  module_function

  def seed = setting("PBT_SEED", DEFAULT_SEED)

  def cases
    count = setting("PBT_CASES", DEFAULT_CASES)
    raise ArgumentError, "PBT_CASES must be positive" unless count.positive?

    count
  end

  def setting(name, default)
    text = ENV[name].to_s
    text.empty? ? default : Integer(text, 10)
  end

  # Every property has its own random numbers, whatever else runs before it.
  def property_seed(name, seed) = Digest::SHA256.digest("#{seed}\0#{name}").unpack1("Q>")

  # Yields rendered inputs until one fails. Returns a Report for a failure, or
  # the number of cases for each value that the block returned.
  def run(name, arbitrary, render: :itself.to_proc, seed: self.seed, cases: self.cases, command: nil)
    kind = nil
    outcomes = Hash.new(0)
    details = Pbt.check(seed: property_seed(name, seed), num_runs: cases, max_shrinks: MAX_SHRINKS, worker: :none) do
      Pbt.property(arbitrary) do |input|
        outcomes[yield(render.call(input))] += 1
      rescue NoMemoryError, SignalException, SystemExit
        raise
      rescue Exception => error # SyntaxError and SystemStackError are no StandardError.
        failure = failure_for(error)
        kind ||= failure.kind
        # Pbt takes a smaller input that fails for another reason as a counterexample, too.
        raise failure if failure.kind == kind
      end
    end
    return outcomes unless details.failed

    trial = details.failures.first.index + 1
    Report.new(property: name, seed: seed, trial: trial, original: render.call(details.failures.first.val),
      shrunk: render.call(details.counterexample), failure: details.error_instance, stop_reason: details.stop_reason,
      command: command&.call(seed, trial))
  end

  def failure_for(error)
    return error if error.is_a?(Failure)

    Failure.new("unexpected #{error.class}", expected: "no exception",
      actual: "#{error.message.lines.first&.chomp} (#{error.backtrace&.first})")
  end

  # Source code is shown so that tabs, CR and non-ASCII characters are visible.
  def show(value) = value.is_a?(String) ? value.dump : value.inspect

  # Test::Unit assertions for properties.
  module Assertions
    # `shares` maps outcomes to the smallest part of the cases they must have, so
    # that a generator cannot pass by making one kind of input only.
    def assert_property(name, arbitrary, render: :itself.to_proc, shares: {}, &)
      file = self.class.instance_method(method_name).source_location.first.delete_prefix("#{Dir.pwd}/")
      command = lambda do |seed, trial|
        "RUBY_BOX=1 PBT_SEED=#{seed} PBT_CASES=#{trial} bundle exec ruby -Itest #{Shellwords.escape(file)} " \
          "--name #{Shellwords.escape(method_name)}"
      end
      result = PropertyTesting.run(name, arbitrary, render: render, command: command, &)
      flunk(result.to_s) if result.is_a?(Report)

      total = result.values.sum
      assert_equal(PropertyTesting.cases, total)
      puts("PBT #{name}: seed=#{PropertyTesting.seed} cases=#{total} #{result.sort_by(&:first).to_h}")
      return if total < MIN_CASES_FOR_SHARE

      shares.each do |outcome, share|
        assert_operator(result[outcome].fdiv(total), :>=, share, "#{name}: too few cases are #{outcome}")
      end
    end
  end
end
