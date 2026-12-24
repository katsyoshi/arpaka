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

  test "a method name before an ambiguous operator starts its arguments" do
    call = GeneratedRubyFrontend.parse("foo &bar").statements.first
    local = GeneratedRubyFrontend.parse("foo = 1; foo &bar").statements.last

    assert_kind_of(GeneratedRubyFrontend::AST::Call, call)
    assert_kind_of(GeneratedRubyFrontend::AST::Binary, local)
  end
end
