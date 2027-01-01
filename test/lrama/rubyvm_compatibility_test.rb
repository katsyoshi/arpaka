# frozen_string_literal: true

require "generated_frontend_helper"
require_relative "../rubyvm_compatibility_helper"

class RubyVMCompatibilityTest < Test::Unit::TestCase
  test "ASTs have the same meaning as RubyVM::AbstractSyntaxTree" do
    (RubyVMCompatibility::SOURCES + RubyVMCompatibility::SOURCES_SINCE_3_4 +
      RubyVMCompatibility::SOURCES_SINCE_4_0).each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source),
        RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  # Keeps the substitutions of `rubyvm` to the Ruby versions that need them.
  test "only older Ruby gives these blocks to another node" do
    RubyVMCompatibility::BLOCK_BINDING_SOURCES.each do |fixed, forms|
      comparison = RubyVMReference.ruby_before?(fixed) ? :assert_not_equal : :assert_equal
      forms.each do |source, unambiguous|
        intended = RubyVMCompatibility.rubyvm_as_parsed(unambiguous)
        send(comparison, intended, RubyVMCompatibility.rubyvm_as_parsed(source), "#{source} (fixed in #{fixed})")
        assert_equal(intended, RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
      end
    end
  end

  test "a method name before an ambiguous operator starts its arguments" do
    call = GeneratedRubyFrontend.parse("foo &bar").statements.first
    local = GeneratedRubyFrontend.parse("foo = 1; foo &bar").statements.last

    assert_kind_of(GeneratedRubyFrontend::AST::Call, call)
    assert_kind_of(GeneratedRubyFrontend::AST::Binary, local)
  end
end
