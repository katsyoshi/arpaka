# frozen_string_literal: true

require "test_helper"
require_relative "../generated_frontend_helper"

class Trick18Test < Test::Unit::TestCase
  test "parses the kinaba keyword alias program" do
    source = <<~'RUBY'
      alias    BEGIN    for      unless   def      class
      super    true     or       return   defined? next
      break    while    begin    undef    do       end
      rescue   then     retry    else     undef    module
      nil      ensure   case     if       yield    __LINE__
      self     and      redo     elsif    not      __FILE__
      alias    END      in       end      when     __ENCODING__
      end      until    false    end
    RUBY

    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "keeps undef direct inside a begin expression" do
    loop = GeneratedRubyFrontend.parse("break while begin undef do end").statements.first

    assert_equal(GeneratedRubyFrontend::AST::Undef.new([:do].freeze), loop.condition)
  end

  test "does not split equality after a receiver method" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value.__id__ == __id__\n") }
  end

  test "keeps unary operator method names together after def" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def -@; end\ndef +@; end\n") }
  end

  test "keeps unary operator method names together in aliases" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias +@ -@\nalias + -\n") }
  end

  test "ignores newlines inside array literals" do
    source = "value = [*self, nil, *items\n]\n"

    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "continues comparisons across newlines" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = first >\nsecond\n") }
  end

  test "recognizes the slash special global variable" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("$/\n").each.to_a

    assert_equal(:tGVAR, tokens.first.first)
    assert_equal(:"$/", tokens.first.last)
  end

  test "recognizes the comma special global variable" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("$,\n").each.to_a

    assert_equal(:tGVAR, tokens.first.first)
    assert_equal(:"$,", tokens.first.last)
  end

  test "uses indexing brackets for calls nested in arrays" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("second = values\nvalues = [first, second [item]]\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("index = values\nvalues = [first * index [0]]\n") }
  end

  test "uses regular parentheses for receiver method definitions" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def STDOUT.write (value); end\n") }
  end

  test "tokenizes empty brackets after a closed expression" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("value = [1][]\n").each.to_a

    assert_equal(["]", "[", "]"], tokens[4, 3].map(&:first))
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = [1][]\n") }
  end

  test "continues expressions after a newline following the root namespace" do
    source = <<~'RUBY'
      def value
        result = first - ::
          Second
        result
      end
    RUBY

    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "parses unary command arguments after invisible unicode method names" do
    source = "return\u200b -tmp\n"
    call = GeneratedRubyFrontend.parse(source).statements.first

    assert_instance_of(GeneratedRubyFrontend::AST::Call, call)
    assert_equal(:"return\u200b", call.name)
    assert_instance_of(GeneratedRubyFrontend::AST::Unary, call.arguments.first)
    assert_equal(:-, call.arguments.first.operator)
  end

  test "keeps command operators unary when their argument has no space" do
    expression = GeneratedRubyFrontend.parse("foo -tmp\n").statements.first

    assert_instance_of(GeneratedRubyFrontend::AST::Call, expression)
    assert_equal(:foo, expression.name)
    assert_equal(GeneratedRubyFrontend::AST::Unary.new(:-, GeneratedRubyFrontend::AST::BareCall.new(:tmp)),
      expression.arguments.first)

    expression = GeneratedRubyFrontend.parse("foo +2018\n").statements.first
    assert_instance_of(GeneratedRubyFrontend::AST::Call, expression)
    assert_equal(GeneratedRubyFrontend::AST::Unary.new(:+, GeneratedRubyFrontend::AST::Literal.new(2018)),
      expression.arguments.first)
  end
end
