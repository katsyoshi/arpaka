# frozen_string_literal: true

require "property_helper"
require "generated_frontend_helper"
require "rubyvm_compatibility_helper"

# Compares what the generated frontend and Ruby's parse.y make of a source.
# Nothing is executed.
module SourceProperties
  include PropertyTesting::Assertions

  # Both parsers must accept or both must reject the source. Only the documented
  # errors for invalid code are a rejection: UnsupportedSyntax, trees that cannot
  # be normalized and internal errors fail the property. The block compares the
  # results for a source that is accepted.
  def compare_source(source, frontend: GeneratedRubyFrontend)
    reference = begin
      RubyVMReference.parse(source, keep_script_lines: false)
    rescue SyntaxError => error
      error
    end
    tree = begin
      frontend.parse(source)
    rescue frontend::ParseError, frontend::LexerError => error
      error
    end
    if reference.is_a?(SyntaxError)
      return :rejected if tree.is_a?(frontend::Error)

      raise PropertyTesting::Failure.new("invalid code accepted", expected: "a syntax error: #{reason(reference)}",
        actual: "accepted: #{tree.statements.inspect}")
    end
    if tree.is_a?(frontend::Error)
      raise PropertyTesting::Failure.new("valid code rejected", expected: "accepted", actual: "#{tree.class}: #{tree.message}")
    end

    yield if block_given?
    :accepted
  end

  # Compares types and encodings as well as values: 1 is not 1.0, and 0.0 not -0.0.
  def compare_values(source, frontend: GeneratedRubyFrontend)
    compare_source(source, frontend: frontend) do
      expected = RubyVMCompatibility.rubyvm(source)
      actual = RubyVMCompatibility.arpaka(frontend, source)
      unless expected == actual
        raise PropertyTesting::Failure.new("different values", expected: expected.inspect, actual: actual.inspect)
      end
    end
  end

  # Ruby puts the source and carets around the reason.
  def reason(error)
    error.message.lines.map(&:strip).reject { |line| line.empty? || line.match?(/\A[\^~]+\z/) }.first
  end
end
