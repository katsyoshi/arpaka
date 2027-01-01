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
  # be normalized and internal errors fail the property. The block gets both
  # trees of a source that is accepted.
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

    yield reference, tree if block_given?
    :accepted
  end

  # Compares types and encodings as well as values: 1 is not 1.0, and 0.0 not -0.0.
  def compare_values(source, frontend: GeneratedRubyFrontend)
    compare_source(source, frontend: frontend) { |reference, tree| compare_trees(reference, tree) }
  end

  # The trees that `compare_source` gives.
  def compare_trees(reference, tree)
    expected = RubyVMCompatibility.normalize_rubyvm(reference)
    actual = RubyVMCompatibility.normalize_arpaka(tree)
    return if expected == actual

    raise PropertyTesting::Failure.new("different values", expected: expected.inspect, actual: actual.inspect)
  end

  # The frontends are generated from the development revision. Ruby 4.1 and later
  # differ from it in a few rules that its profile follows. A failure of this kind
  # is excluded only if the frontend of that profile agrees with the running Ruby.
  def ruby_4_1_difference?(source, ruby_version: RUBY_VERSION)
    return false if ruby_version < "4.1"

    compare_values(source, frontend: SourceProperties.ruby_4_1_frontend)
    true
  rescue PropertyTesting::Failure
    false
  end

  def self.ruby_4_1_frontend
    @ruby_4_1_frontend ||= Arpaka.compile(ruby_source: RUBY_4_1_SOURCE, class_name: "PropertyRuby41Frontend")
  end

  # Ruby puts the source and carets around the reason.
  def reason(error)
    # The message quotes the source, which can have invalid bytes for its encoding.
    error.message.dup.force_encoding(Encoding::UTF_8).scrub.lines.map(&:strip).reject { |line| line.empty? || line.match?(/\A[\^~]+\z/) }.first
  end
end
