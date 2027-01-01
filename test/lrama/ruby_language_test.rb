# frozen_string_literal: true

require "test_helper"
require_relative "../generated_frontend_helper"
require_relative "../parameter_compatibility_helper"
require_relative "../pattern_compatibility_helper"
require_relative "../rubyvm_compatibility_helper"
require_relative "../syntax_compatibility_helper"
require "open3"
require "rbconfig"

class ArpakaTest < Test::Unit::TestCase
  AST = GeneratedRubyFrontend::AST

  def parse(*tokens)
    GeneratedRubyFrontend.send(:parse_tokens, tokens)
  end

  def literal(value)
    AST::Literal.new(value)
  end

  test "generic parsers and Ruby ASTs coexist" do
    parser = Lrama::Ruby.compile("%%\nstart: %empty { $$ = 42 };").new
    assert_equal(AST::Program.new([]), parse)
    assert_equal(42, parser.parse([]))
    assert_false(Object.const_defined?(:RubyParser))
  end

  test "generated reductions omit per-rule comments and retain named actions" do
    source = Arpaka.generate(ruby_source: RUBY_SOURCE)
    assert_not_include(source, "# arg: arg '+' arg")
    assert_include(source, "@builder.binary(:+, ")
    assert_not_include(source, "@builder.reduce(")
  end

  test "failed parsing and concurrent calls do not share local state" do
    assert_raise(GeneratedRubyFrontend::ParseError) { GeneratedRubyFrontend.parse("a =") }
    threads = 4.times.map { Thread.new { GeneratedRubyFrontend.parse("a = 3") } }
    assert(threads.map(&:value).all? { |tree| tree.statements.first.value.value == 3 })
    assert_kind_of(AST::BareCall, GeneratedRubyFrontend.parse("a").statements.first)
  end

  test "empty program and literal statements" do
    assert_equal(AST::Program.new([]), parse)
    { tINTEGER: 3, tFLOAT: 1.5, keyword_nil: nil, keyword_true: true, keyword_false: false }.each do |token, value|
      assert_equal(AST::Program.new([literal(value)]), parse([token, value]))
    end
  end

  test "END blocks use the Ruby 4 grammar action" do
    assert_equal(AST::Program.new([AST::EndBlock.new([literal(1)])]),
      GeneratedRubyFrontend.parse("END { 1 }"))
  end

  test "BEGIN blocks use the Ruby 4 grammar action" do
    assert_equal(AST::Program.new([AST::BeginBlock.new([literal(1)])]),
      GeneratedRubyFrontend.parse("BEGIN { 1 }"))
  end

  test "BEGIN blocks inside statements retain their node" do
    assert_equal(AST::Program.new([
      AST::If.new(AST::Literal.new(true), [AST::BeginBlock.new([literal(1)])], nil)
    ]), GeneratedRubyFrontend.parse("if true; BEGIN { 1 }; end"))
  end

  test "precedence and grouping" do
    tree = AST::Binary.new(:+, literal(2), AST::Binary.new(:*, literal(3), literal(4)))
    assert_equal(AST::Program.new([tree]), parse([:tINTEGER, 2], ["+", nil], [:tINTEGER, 3], ["*", nil], [:tINTEGER, 4]))
    grouped = AST::Binary.new(:*, AST::Binary.new(:+, literal(2), literal(3)), literal(4))
    assert_equal(AST::Program.new([grouped]), parse([:tLPAREN, nil], [:tINTEGER, 2], ["+", nil], [:tINTEGER, 3], [")", nil], ["*", nil], [:tINTEGER, 4]))
  end

  test "left associativity and division without evaluation" do
    tree = AST::Binary.new(:-, AST::Binary.new(:-, literal(8), literal(3)), literal(2))
    assert_equal(AST::Program.new([tree]), parse([:tINTEGER, 8], ["-", nil], [:tINTEGER, 3], ["-", nil], [:tINTEGER, 2]))
    assert_equal(AST::Program.new([AST::Binary.new(:/, literal(1), literal(0))]), parse([:tINTEGER, 1], ["/", nil], [:tINTEGER, 0]))
  end

  test "comparison and logical operators build binary ASTs" do
    expected = AST::Binary.new(:"&&", AST::Binary.new(:"<", literal(1), literal(2)), literal(true))
    assert_equal(AST::Program.new([expected]), parse([:tINTEGER, 1], ["<", nil], [:tINTEGER, 2], ["&&", nil], [:keyword_true, nil]))
    assert_equal(AST::Program.new([AST::Unary.new(:"!", literal(false))]), parse(["!", nil], [:keyword_false, nil]))
  end

  test "range literals preserve inclusive and exclusive operators" do
    inclusive = AST::RangeLiteral.new(:"..", literal(1), literal(3))
    exclusive = AST::RangeLiteral.new(:"...", literal(1), literal(3))
    assert_equal(AST::Program.new([inclusive]), parse([:tINTEGER, 1], ["..", nil], [:tINTEGER, 3]))
    assert_equal(AST::Program.new([exclusive]), parse([:tINTEGER, 1], ["...", nil], [:tINTEGER, 3]))
  end

  test "ternary expressions preserve all branches" do
    expected = AST::Ternary.new(literal(true), literal(1), literal(2))
    assert_equal(AST::Program.new([expected]), parse([:keyword_true, nil], ["?", nil], [:tINTEGER, 1], [":", nil], [:tINTEGER, 2]))
  end

  test "simple method calls preserve the method name and arguments" do
    expected = AST::Call.new(:f, [literal(1), literal(2)])
    assert_equal(AST::Program.new([expected]), parse([:tIDENTIFIER, :f], ["(", nil], [:tINTEGER, 1], [",", nil], [:tINTEGER, 2], [")", nil]))
    assert_equal(AST::Program.new([AST::Call.new(:f, [])]), parse([:tIDENTIFIER, :f], ["(", nil], [")", nil]))
  end

  test "splat call arguments retain their explicit AST node" do
    expected = AST::Call.new(:g, [AST::Splat.new(AST::LocalRead.new(:values))])
    assert_equal(expected, GeneratedRubyFrontend.parse("def f(values); g(*values); end").statements.first.body.first)
  end

  test "array literals and arguments keep the values after a splat" do
    expected = AST::ArrayLiteral.new([
      AST::Splat.new(AST::BareCall.new(:values)),
      literal(1), literal(2)
    ])
    assert_equal(expected, GeneratedRubyFrontend.parse("[*values, 1, 2]").statements.first)

    call = GeneratedRubyFrontend.parse("f(*values, 1, key: 2)").statements.first
    assert_equal([AST::Splat.new(AST::BareCall.new(:values)), literal(1),
      AST::HashLiteral.new([AST::Pair.new(literal(:key), literal(2))])], call.arguments)
  end

  test "splat rescue exceptions retain their array expression" do
    clause = GeneratedRubyFrontend.parse("begin; work; rescue *ERRORS; recover; end").statements.first.clauses.first
    assert_equal([AST::Splat.new(AST::Variable.new(:constant, :ERRORS))], clause.exceptions.first.elements)
  end

  test "mixed rescue exceptions retain their array expression" do
    clause = GeneratedRubyFrontend.parse("begin; work; rescue Errors::Encoding, *DECRYPT_ERRORS; recover; end").statements.first.clauses.first
    assert_equal(
      [AST::ConstantPath.new(AST::Variable.new(:constant, :Errors), :Encoding),
       AST::Splat.new(AST::Variable.new(:constant, :DECRYPT_ERRORS))],
      clause.exceptions.first.elements
    )
  end

  test "predicate and bang method identifiers become no-argument calls" do
    assert_equal(AST::Call.new(:block_given?, []), GeneratedRubyFrontend.parse("block_given?").statements.first)
    assert_equal(AST::ReceiverCall.new(AST::BareCall.new(:value), :".", :empty?, []),
      GeneratedRubyFrontend.parse("value.empty?").statements.first)
    assert_equal(AST::Call.new(:update!, []), GeneratedRubyFrontend.parse("update!").statements.first)
  end

  test "block pass arguments remain distinct from ordinary symbols" do
    block_pass = GeneratedRubyFrontend.parse("map(&:to_s)").statements.first
    assert_equal(AST::Call.new(:map, [AST::BlockPass.new([], literal(:to_s))]), block_pass)

    symbol_argument = GeneratedRubyFrontend.parse("map(:to_s)").statements.first
    assert_equal(AST::Call.new(:map, [literal(:to_s)]), symbol_argument)

    with_arguments = GeneratedRubyFrontend.parse("map(value, &block)").statements.first
    assert_equal(AST::Call.new(:map, [AST::BlockPass.new([AST::BareCall.new(:value)], AST::BareCall.new(:block))]),
      with_arguments)

    keyword_arguments = GeneratedRubyFrontend.parse("map(name: value, &block)").statements.first
    assert_kind_of(AST::BlockPass, keyword_arguments.arguments.fetch(0))
    assert_kind_of(AST::HashLiteral, keyword_arguments.arguments.fetch(0).arguments.fetch(0))
  end

  test "quoted labels retain their hash pair in call arguments" do
    call = GeneratedRubyFrontend.parse(
      'assert_selector :element, "trix-editor", "aria-label": "Message content aria-label"'
    ).statements.first

    assert_equal(AST::HashLiteral.new([
      AST::Pair.new(AST::Literal.new(:"aria-label"), AST::StringLiteral.new("Message content aria-label"))
    ].freeze), call.arguments.last)
  end

  test "trailing commas retain keyword call arguments" do
    call = GeneratedRubyFrontend.parse(<<~RUBY).statements.first
      emit_event("event",
        controller: event.payload[:controller],
        action: event.payload[:action],
      )
    RUBY

    assert_kind_of(AST::HashLiteral, call.arguments.last)
    assert_equal([:controller, :action], call.arguments.last.pairs.map { |pair| pair.key.value })
  end

  test "simple method definitions preserve name and body" do
    expected = AST::Def.new(:foo, [], [literal(1)])
    tokens = [[:keyword_def, nil], [:tIDENTIFIER, :foo], [";", nil], [:tINTEGER, 1], [";", nil], [:keyword_end, nil]]
    assert_equal(AST::Program.new([expected]), parse(*tokens))
  end

  test "method parameters are local variables only inside their method" do
    expected = AST::Program.new([
      AST::Def.new(:serialize, :object, [AST::LocalRead.new(:object)])
    ])
    assert_equal(expected, GeneratedRubyFrontend.parse("def serialize(object); object; end"))
    assert_kind_of(AST::BareCall, GeneratedRubyFrontend.parse("def serialize(object); object; end; object").statements.last)

    parameters = GeneratedRubyFrontend.parse(
      "def serialize(required, optional = required, *rest, key:, **keywords, &block); " \
        "[required, optional, rest, key, keywords, block]; end"
    ).statements.first.body.first.elements
    assert_equal(%i[required optional rest key keywords block], parameters.map(&:name))
    assert(parameters.all? { |parameter| parameter.is_a?(AST::LocalRead) })
  end

  test "multiple assignment locals are visible inside following blocks" do
    tree = GeneratedRubyFrontend.parse("def parse; list, index = [], 0; [1].each { list << index }; end")
    block = tree.statements.first.body.fetch(1)

    assert_equal(AST::LocalRead.new(:list), block.body.first.left)
    assert_equal(AST::LocalRead.new(:index), block.body.first.right)
  end

  test "block parameters do not change the block call receiver scope" do
    block = GeneratedRubyFrontend.parse("Array(header[:x]).collect { |header| header.to_s }").statements.first

    assert_equal(AST::LocalRead.new(:header), block.body.first.receiver)
    assert_equal(AST::BareCall.new(:header), block.call.receiver.arguments.first.receiver)

    block = GeneratedRubyFrontend.parse("header = 1; Array(header[:x]).collect { |header| header.to_s }").statements.fetch(1)
    assert_equal(AST::LocalRead.new(:header), block.call.receiver.arguments.first.receiver)
  end

  test "method optional rest and block parameters retain their kinds" do
    parameters = GeneratedRubyFrontend.parse("def sample(first, optional = 1, *rest, last, &block); end").statements.first.arguments
    assert_equal(:first, parameters[0])
    assert_equal([:optional, :rest], parameters.grep(AST::Parameter).first(2).map(&:kind))
    assert_equal(:last, parameters[3])
    assert_equal(:block, parameters[4].kind)
    anonymous_rest = GeneratedRubyFrontend.parse("def sample(*); end").statements.first.arguments
    assert_equal(:rest, anonymous_rest.kind)
    assert_nil(anonymous_rest.name)
    anonymous_block = GeneratedRubyFrontend.parse("def sample(&); end").statements.first.arguments
    assert_equal(:block, anonymous_block.kind)
    assert_nil(anonymous_block.name)
  end

  test "block parameters retain multiple optional defaults" do
    parameters = GeneratedRubyFrontend.parse(
      "define_method(:sample) do |_required, _first = [], _second = {}|; end"
    ).statements.first.parameters
    assert_equal(["_required", :_first, :_second], parameters.value.map { |parameter| parameter.respond_to?(:name) ? parameter.name : parameter })
  end

  test "method keyword parameters retain required optional rest and disabled forms" do
    parameters = GeneratedRubyFrontend.parse("def sample(required:, optional: 1, **keywords, &block); end")
      .statements.first.arguments
    assert_equal([:keyword_required, :keyword_optional, :keyword_rest, :block], parameters.map(&:kind))
    assert_equal(%i[required optional keywords block], parameters.map(&:name))
    anonymous = GeneratedRubyFrontend.parse("def sample(**); end").statements.first.arguments
    assert_equal(AST::Parameter.new(:keyword_rest, nil, nil), anonymous)
    disabled = GeneratedRubyFrontend.parse("def sample(**nil); end").statements.first.arguments
    assert_equal(AST::Parameter.new(:keyword_rest_disabled, nil, nil), disabled)
  end

  test "method argument forwarding is retained as a parameter marker" do
    forwarded = GeneratedRubyFrontend.parse("def transmit(...); end").statements.first.arguments
    assert_equal(AST::Parameter.new(:forwarding, nil, nil), forwarded)

    with_required = GeneratedRubyFrontend.parse("def stream_for(args, ...); end").statements.first.arguments
    assert_equal([:args, AST::Parameter.new(:forwarding, nil, nil)], with_required)
  end

  test "setter method definitions preserve the equals suffix" do
    expected = AST::Program.new([AST::Def.new(:"value=", :value, [AST::LocalRead.new(:value)])])
    assert_equal(expected, GeneratedRubyFrontend.parse("def value=(value)\n  value\nend"))
    assert_nothing_raised { GeneratedRubyFrontend.parse("def self.value=; end") }
  end

  test "alias preserves bracket operator names" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias store []=") }
  end

  test "keywords after a receiver are method names" do
    receiver = AST::ReceiverCall.new(AST::Self.new, :".", :class, [])
    assert_equal(AST::Program.new([AST::ReceiverCall.new(receiver, :".", :to_s, [])]),
      GeneratedRubyFrontend.parse("self.class.to_s"))
  end

  test "operator calls use ordinary argument parentheses" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("handler.(message)").each.to_a
    assert_equal([".", "(", :tIDENTIFIER], tokens[1, 3].map(&:first))
  end

  test "class and module definitions preserve name and body" do
    class_tokens = [[:keyword_class, nil], [:tCONSTANT, :Foo], [";", nil], [:tINTEGER, 1], [";", nil], [:keyword_end, nil]]
    module_tokens = [[:keyword_module, nil], [:tCONSTANT, :Bar], [";", nil], [:tINTEGER, 2], [";", nil], [:keyword_end, nil]]
    assert_equal(AST::Program.new([AST::ClassDef.new(:Foo, nil, [literal(1)])]), parse(*class_tokens))
    assert_equal(AST::Program.new([AST::ModuleDef.new(:Bar, [literal(2)])]), parse(*module_tokens))
    assert_equal(AST::ClassDef.new(:Error, AST::Variable.new(:constant, :StandardError), []),
      GeneratedRubyFrontend.parse("class Error < StandardError\nend").statements.first)
    assert_equal(AST::ClassDef.new(AST::ConstantPath.new(AST::Variable.new(:constant, :Editor), :TrixEditor), nil, []),
      GeneratedRubyFrontend.parse("class Editor::TrixEditor\nend").statements.first)
  end

  test "qualified and absolute constants preserve their path" do
    assert_equal(AST::ConstantPath.new(AST::Variable.new(:constant, :A), :B),
      GeneratedRubyFrontend.parse("A::B").statements.first)
    assert_equal(AST::AbsoluteConstant.new(:A),
      GeneratedRubyFrontend.parse("::A").statements.first)
    assert_equal(AST::ConstantPath.new(AST::ConstantPath.new(AST::Variable.new(:constant, :A), :B), :C),
      GeneratedRubyFrontend.parse("A::B::C").statements.first)
    assert_equal(AST::ConstantPath.new(AST::AbsoluteConstant.new(:A), :B),
      GeneratedRubyFrontend.parse("::A::B").statements.first)
  end

  test "qualified and absolute class and module names preserve their paths" do
    assert_equal(AST::ConstantPath.new(AST::Variable.new(:constant, :Outer), :Inner),
      GeneratedRubyFrontend.parse("class Outer::Inner; end").statements.first.name)
    assert_equal(AST::ConstantPath.new(AST::AbsoluteConstant.new(:Outer), :Inner),
      GeneratedRubyFrontend.parse("class ::Outer::Inner; end").statements.first.name)
    assert_equal(AST::ConstantPath.new(AST::Variable.new(:constant, :Outer), :Inner),
      GeneratedRubyFrontend.parse("module Outer::Inner; end").statements.first.name)
    assert_equal(AST::AbsoluteConstant.new(:Thing),
      GeneratedRubyFrontend.parse("module ::Thing; end").statements.first.name)
  end

  test "singleton method definitions preserve receiver, name, and body" do
    expected = AST::SingletonMethodDef.new(AST::Self.new, :value, [], [literal(1)])
    assert_equal(expected, GeneratedRubyFrontend.parse("def self.value; 1; end").statements.first)

    object_method = GeneratedRubyFrontend.parse("def object.value; 1; end").statements.first
    assert_kind_of(AST::SingletonMethodDef, object_method)
    assert_kind_of(AST::BareCall, object_method.receiver)

    ordinary_method = GeneratedRubyFrontend.parse("def value; 1; end").statements.first
    assert_kind_of(AST::Def, ordinary_method)
  end

  test "simple string literals preserve their content" do
    expected = AST::StringLiteral.new("text")
    assert_equal(AST::Program.new([expected]), parse([:tSTRING_BEG, nil], [:tSTRING_CONTENT, "text"], [:tSTRING_END, nil]))
  end

  test "simple regexp literals preserve their content" do
    expected = AST::RegexpLiteral.new("text", 0, "US-ASCII")
    assert_equal(AST::Program.new([expected]), parse([:tREGEXP_BEG, nil], [:tSTRING_CONTENT, "text"], [:tREGEXP_END, nil]))
  end

  test "simple xstring literals preserve their content" do
    expected = AST::XStringLiteral.new("echo")
    assert_equal(AST::Program.new([expected]), parse([:tXSTRING_BEG, nil], [:tSTRING_CONTENT, "echo"], [:tSTRING_END, nil]))
  end

  test "simple for loops preserve variable, enumerable and body" do
    variable = :i
    enumerable = AST::ArrayLiteral.new([literal(1)])
    expected = AST::For.new(variable, enumerable, [literal(2)])
    assert_equal(AST::Program.new([expected]), parse([:keyword_for, nil], [:tIDENTIFIER, :i], [:keyword_in, nil], [:tLBRACK, nil], [:tINTEGER, 1], ["]", nil], [:keyword_do_cond, nil], [:tINTEGER, 2], [:keyword_end, nil]))
  end

  test "simple symbol literals preserve their symbol value" do
    assert_equal(AST::Program.new([literal(:foo)]), parse([:tSYMBEG, nil], [:tIDENTIFIER, :foo]))
  end

  test "for target locals are visible after the loop in the surrounding scope" do
    tree = GeneratedRubyFrontend.parse("you != program; for you, program in values; end; you != program")

    assert_equal(AST::Binary.new(:!=, AST::BareCall.new(:you), AST::BareCall.new(:program)),
      tree.statements.first)
    assert_equal(AST::Binary.new(:!=, AST::LocalRead.new(:you), AST::LocalRead.new(:program)),
      tree.statements.last)
  end

  test "index access preserves receiver and index arguments" do
    receiver = AST::ArrayLiteral.new([literal(1), literal(2)])
    expected = AST::Index.new(receiver, [literal(0)])
    assert_equal(AST::Program.new([expected]), parse([:tLBRACK, nil], [:tINTEGER, 1], [",", nil], [:tINTEGER, 2], ["]", nil], ["[", nil], [:tINTEGER, 0], ["]", nil]))
    assert_equal(AST::Index.new(AST::BareCall.new(:values), [literal(0)]),
      GeneratedRubyFrontend.parse("values[0]").statements.first)
  end

  test "label hash entries build the same pair AST" do
    pair = AST::Pair.new(literal(:foo), literal(1))
    expected = AST::HashLiteral.new([pair])
    assert_equal(AST::Program.new([expected]), parse([:tLBRACE, nil], [:tLABEL, :foo], [:tINTEGER, 1], ["}", nil]))
  end

  test "while and until loops preserve condition and body" do
    while_tree = AST::Loop.new(:while, literal(true), [literal(1)])
    until_tree = AST::Loop.new(:until, literal(false), [literal(2)])
    assert_equal(AST::Program.new([while_tree]), parse([:keyword_while, nil], [:keyword_true, nil], [:keyword_do_cond, nil], [:tINTEGER, 1], [:keyword_end, nil]))
    assert_equal(AST::Program.new([until_tree]), parse([:keyword_until, nil], [:keyword_false, nil], [:keyword_do_cond, nil], [:tINTEGER, 2], [:keyword_end, nil]))
  end

  test "loops tell whether the body runs before the condition" do
    [:while, :until].each do |kind|
      body = [AST::BareCall.new(:a)]
      condition = AST::BareCall.new(:b)
      after = GeneratedRubyFrontend.parse("begin; a; end #{kind} b").statements.first
      before = ["#{kind} b; begin; a; end; end", "(begin; a; end) #{kind} b"].map do |source|
        GeneratedRubyFrontend.parse(source).statements.first
      end

      assert_equal(AST::PostTestLoop.new(kind, condition, body), after)
      assert_equal([AST::Loop.new(kind, condition, [body])] * 2, before)
    end
    assert_equal(AST::PostTestLoop.new(:while, [], []),
      GeneratedRubyFrontend.parse("begin; end while (begin; end)").statements.first)
  end

  test "break and next become loop control nodes" do
    assert_equal(AST::Program.new([AST::Control.new(:break, nil)]), parse([:keyword_break, nil]))
    assert_equal(AST::Program.new([AST::Control.new(:next, nil)]), parse([:keyword_next, nil]))
  end

  test "redo and retry become loop control nodes" do
    assert_equal(AST::Program.new([AST::Control.new(:redo, nil)]), parse([:keyword_redo, nil]))
    assert_equal(AST::Program.new([AST::Control.new(:retry, nil)]), parse([:keyword_retry, nil]))
  end

  test "bare return becomes a control node" do
    assert_equal(AST::Program.new([AST::Control.new(:return, nil)]), parse([:keyword_return, nil]))
  end

  test "return arguments stay on the return control node" do
    expected = AST::Control.new(:return, literal(1))
    tree = GeneratedRubyFrontend.parse("def f; return 1; end")
    assert_equal(expected, tree.statements.first.body.first)
  end

  test "self is preserved as a literal value" do
    assert_equal(AST::Program.new([AST::Self.new]), parse([:keyword_self, nil]))
    assert_equal(AST::Program.new([literal(:self)]), GeneratedRubyFrontend.parse(":self"))
    assert_equal(AST::Program.new([AST::ReceiverCall.new(AST::Self.new, :".", :name, [])]),
      GeneratedRubyFrontend.parse("self.name"))
    assert_equal(AST::Program.new([AST::ArrayLiteral.new([AST::Self.new, literal(:self)])]),
      GeneratedRubyFrontend.parse("[self, :self]"))
  end

  test "character, rational and imaginary literals preserve token values" do
    {tCHAR: "a", tRATIONAL: Rational(1, 3), tIMAGINARY: Complex(0, 2)}.each do |token, value|
      assert_equal(AST::Program.new([literal(value)]), parse([token, value]))
    end
  end

  test "instance, global and class variables preserve their kinds" do
    {tIVAR: :@value, tGVAR: :$value, tCVAR: :@@value}.each do |token, name|
      assert_equal(AST::Program.new([AST::Variable.new(token == :tIVAR ? :instance : token == :tGVAR ? :global : :class, name)]), parse([token, name]))
    end
  end

  test "constant references preserve their constant kind" do
    expected = AST::Variable.new(:constant, :Foo)
    assert_equal(AST::Program.new([expected]), parse([:tCONSTANT, :Foo]))
  end

  test "special keyword variables preserve their names" do
    {keyword__FILE__: :__FILE__, keyword__LINE__: :__LINE__}.each do |token, value|
      assert_equal(AST::Program.new([literal(value)]), parse([token, nil]))
    end
    assert_equal(AST::Program.new([AST::EncodingLiteral.new("UTF-8")]), parse([:keyword__ENCODING__, nil]))
  end

  test "__LINE__ preserves the source line" do
    tree = GeneratedRubyFrontend.parse("first = __LINE__\nsecond = __LINE__")
    assert_equal([1, 2], tree.statements.map { |statement| statement.value.value })
  end

  test "__LINE__ in a heredoc is the line of its body" do
    tree = GeneratedRubyFrontend.parse("a\nb <<~A\n  c\n  \#{__LINE__}\nA\n")
    assert_equal(["c\n", literal(4), "\n"], tree.statements.last.arguments.first.parts)
  end

  test "the sign of a numeric literal binds tighter than a method call" do
    [:+, :-].each do |sign|
      signed = AST::Unary.new(sign, literal(2))
      assert_equal(signed, GeneratedRubyFrontend.parse("#{sign}2").statements.first)
      assert_equal(AST::ReceiverCall.new(signed, :".", :abs, []), GeneratedRubyFrontend.parse("#{sign}2.abs").statements.first)
    end
    assert_equal(AST::Binary.new(:"**", AST::Unary.new(:+, literal(2)), literal(3)),
      GeneratedRubyFrontend.parse("+2 ** 3").statements.first)
  end

  test "numeric literals keep the type of their parts" do
    {"3i" => 3i, "3.0i" => 3.0i, "42ri" => 42ri, "1.2ri" => 1.2ri, "0x1fr" => 31r, "0d10" => 10}.each do |source, value|
      parsed = GeneratedRubyFrontend.parse(source).statements.first.value
      assert_equal(value, parsed, source)
      assert_equal(value.inspect, parsed.inspect, source)
    end
  end

  test "leading zeros make a number octal only without an explicit base" do
    {
      "0d010" => 10, "0d09" => 9, "0D0_9" => 9, "0d00" => 0, "0d0123r" => 123r, "0d0010i" => 10i, "0d010ri" => 10ri,
      "010" => 8, "0_1_0" => 8, "010r" => 8r, "010i" => 8i, "0" => 0, "00" => 0, "0o10" => 8, "0x010" => 16, "0b010" => 2,
      "0.1" => 0.1, "0.0" => 0.0, "0.01" => 0.01, "0e1" => 0.0, "0.0e01" => 0.0, "0.1r" => 0.1r, "10.05" => 10.05
    }.each do |source, value|
      assert_equal(value, eval(source), source)
      assert_equal([AST::Literal.new(value)], GeneratedRubyFrontend.parse(source).statements, source)
      assert_equal(value.class, GeneratedRubyFrontend.parse(source).statements.first.value.class, source)
    end
  end

  test "invalid numeric literals are rejected" do
    %w[1_ 1__0 0x 0x_1 08 0_8 1_.5 1_e5 1e5r 0b2 00.1 08.0 01.5 0_0.1 00.1r 00.1i 00e1 09e1 0d_1].each do |source|
      assert_raise_kind_of(GeneratedRubyFrontend::Error, source) { GeneratedRubyFrontend.parse(source) }
    end
  end

  test "names after alias and undef do not affect the next statement" do
    tree = GeneratedRubyFrontend.parse("undef a, if\nx, y = 1, 2\nalias :a :b\n[c]\n")
    assert_equal(%w[Undef MultipleAssign Alias ArrayLiteral], tree.statements.map { |node| node.class.name.split("::").last })
  end

  test "nested targets keep their parentheses" do
    assert_equal([[:a, :b]], GeneratedRubyFrontend.parse("((a, b)) = c").statements.first.targets)
    assert_equal([[:c, :d]], GeneratedRubyFrontend.parse("a, *b, (c, d) = e").statements.first.post)
  end

  test "names keep the encoding of the source" do
    assert_equal([:@é, :@@é, :$é], GeneratedRubyFrontend.parse("[@é, @@é, $é]").statements.first.elements.map(&:name))
    symbol = GeneratedRubyFrontend.parse("# encoding: binary\n:é").statements.first.value
    assert_equal(Encoding::BINARY, symbol.encoding)
  end

  test "literals that mix encodings are rejected" do
    assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse("# encoding: euc-jp\n\"\\xa4\\u3042\"") }
  end

  test "__LINE__ and __ENCODING__ honor source comments" do
    source = "#!/usr/bin/env ruby\n# encoding: ISO-8859-1\n__LINE__\n__ENCODING__"
    tree = GeneratedRubyFrontend.parse(source)

    assert_equal(3, tree.statements.fetch(0).value)
    assert_equal(AST::EncodingLiteral.new("ISO-8859-1"), tree.statements.fetch(1))
  end

  test "numbered and named back references preserve their values" do
    assert_equal(AST::Program.new([AST::Variable.new(:backref, 1)]), parse([:tNTH_REF, 1]))
    assert_equal(AST::Program.new([AST::Variable.new(:backref, :$&)]), parse([:tBACK_REF, "$&"]))
  end

  test "yield without arguments becomes a call node" do
    expected = AST::Call.new(:yield, [])
    assert_equal(AST::Program.new([expected]), parse([:keyword_yield, nil]))
  end

  test "super preserves implicit and explicit arguments" do
    assert_equal(AST::Program.new([AST::Super.new(nil)]), parse([:keyword_super, nil]))
    assert_equal(AST::Program.new([AST::Super.new(nil)]), GeneratedRubyFrontend.parse("super"))
    assert_equal(AST::Program.new([AST::Super.new([])]), GeneratedRubyFrontend.parse("super()"))
  end

  test "parenthesized not becomes a logical negation" do
    expected = AST::Unary.new(:"!", literal(true))
    assert_equal(AST::Program.new([expected]), parse([:keyword_not, nil], ["(", nil], [:keyword_true, nil], [")", nil]))
  end

  test "unparenthesized not becomes a logical negation" do
    assert_equal(AST::Program.new([AST::Unary.new(:"!", literal(true))]), parse([:keyword_not, nil], [:keyword_true, nil]))
  end

  test "keyword and and or build binary ASTs" do
    assert_equal(AST::Program.new([AST::Binary.new(:and, literal(true), literal(false))]), parse([:keyword_true, nil], [:keyword_and, nil], [:keyword_false, nil]))
    assert_equal(AST::Program.new([AST::Binary.new(:or, literal(true), literal(false))]), parse([:keyword_true, nil], [:keyword_or, nil], [:keyword_false, nil]))
  end

  test "defined query becomes a call node" do
    expected = AST::Call.new(:defined, [literal(true)])
    assert_equal(AST::Program.new([expected]), parse([:keyword_defined, nil], ["(", nil], [:keyword_true, nil], [")", nil]))
  end

  test "unparenthesized defined query becomes a call node" do
    assert_equal(AST::Program.new([AST::Call.new(:defined, [literal(true)])]), parse([:keyword_defined, nil], [:keyword_true, nil]))
  end

  test "yield with an argument preserves the argument" do
    assert_equal(AST::Program.new([AST::Call.new(:yield, [literal(1)])]), parse([:keyword_yield, nil], [:tINTEGER, 1]))
  end

  test "super with an argument preserves the argument" do
    assert_equal(AST::Program.new([AST::Super.new([literal(1)])]), parse([:keyword_super, nil], [:tINTEGER, 1]))
    assert_equal(AST::Program.new([AST::Super.new([literal(1)])]), GeneratedRubyFrontend.parse("super(1)"))
  end

  test "super distinguishes binary operators from command arguments" do
    [:+, :-, :*, :/].each do |operator|
      source = "def f; super #{operator} 2; end"
      expected = AST::Def.new(:f, [], [AST::Binary.new(operator, AST::Super.new(nil), literal(2))])
      assert_equal(expected, GeneratedRubyFrontend.parse(source).statements.first, source)
    end

    assert_equal(AST::Def.new(:f, [], [AST::Super.new([AST::Unary.new(:+, literal(2))])]),
      GeneratedRubyFrontend.parse("def f; super +2; end").statements.first)
    assert_equal(AST::Def.new(:f, [], [AST::Super.new([AST::Splat.new(literal(2))])]),
      GeneratedRubyFrontend.parse("def f; super *2; end").statements.first)
  end

  test "command style method calls preserve their arguments" do
    assert_equal(AST::Program.new([AST::Call.new(:f, [literal(1)])]), parse([:tIDENTIFIER, :f], [:tINTEGER, 1]))
  end

  test "return with a value becomes a control node" do
    assert_equal(AST::Program.new([AST::Control.new(:return, literal(1))]), parse([:keyword_return, nil], [:tINTEGER, 1]))
  end

  test "break and next with values become control nodes" do
    assert_equal(AST::Program.new([AST::Control.new(:break, literal(1))]), parse([:keyword_break, nil], [:tINTEGER, 1]))
    assert_equal(AST::Program.new([AST::Control.new(:next, literal(2))]), parse([:keyword_next, nil], [:tINTEGER, 2]))
  end

  test "postfix condition and loop modifiers preserve statement order" do
    assert_equal(AST::Program.new([AST::If.new(literal(true), [literal(1)], nil)]), parse([:tINTEGER, 1], [:modifier_if, nil], [:keyword_true, nil]))
    assert_equal(AST::Program.new([AST::If.new(AST::Unary.new(:!, literal(false)), [literal(1)], nil)]), parse([:tINTEGER, 1], [:modifier_unless, nil], [:keyword_false, nil]))
  end

  test "rescue modifier preserves expression and fallback" do
    expected = AST::Rescue.new(literal(1), literal(2))
    assert_equal(AST::Program.new([expected]), parse([:tINTEGER, 1], [:modifier_rescue, nil], [:tINTEGER, 2]))
  end

  test "simple case and when build case AST nodes" do
    clause = AST::When.new([literal(1)], [literal(2)])
    expected = AST::Case.new(literal(true), [clause], nil)
    assert_equal(AST::Program.new([expected]), parse([:keyword_case, nil], [:keyword_true, nil], [:keyword_when, nil], [:tINTEGER, 1], [:keyword_then, nil], [:tINTEGER, 2], [:keyword_end, nil]))
  end

  test "case else body is preserved" do
    clause = AST::When.new([literal(1)], [literal(2)])
    expected = AST::Case.new(literal(true), [clause], [literal(3)])
    assert_equal(AST::Program.new([expected]), parse([:keyword_case, nil], [:keyword_true, nil], [:keyword_when, nil], [:tINTEGER, 1], [:keyword_then, nil], [:tINTEGER, 2], [:keyword_else, nil], [:tINTEGER, 3], [:keyword_end, nil]))
  end

  test "an empty case else differs from no else" do
    ["when", "in"].each do |keyword|
      ["#{keyword} 1; 2", "#{keyword} 1; 2; #{keyword} 3; 4"].each do |clauses|
        without_else = GeneratedRubyFrontend.parse("case value; #{clauses}; end").statements.first
        with_else = GeneratedRubyFrontend.parse("case value; #{clauses}; else; end").statements.first

        assert_nil(without_else.else_body, clauses)
        assert_equal([], with_else.else_body, clauses)
        assert_equal(without_else.whens, with_else.whens, clauses)
      end
    end
  end

  test "case keeps multiple when clauses and else body at the same level" do
    first = AST::When.new([literal(1)], [literal(:first)])
    second = AST::When.new([literal(2)], [literal(:second)])
    expected = AST::Case.new(AST::BareCall.new(:value), [first, second], [literal(:other)])

    assert_equal(expected,
      GeneratedRubyFrontend.parse("case value; when 1; :first; when 2; :second; else; :other; end").statements.first)
  end

  test "case without an expression preserves when clauses" do
    clause = AST::When.new([literal(true)], [literal(1)])
    expected = AST::Case.new(nil, [clause], nil)
    assert_equal(AST::Program.new([expected]), parse([:keyword_case, nil], [:keyword_when, nil], [:keyword_true, nil], [:keyword_then, nil], [:tINTEGER, 1], [:keyword_end, nil]))
  end

  test "case in connects its expression, pattern, and body" do
    pattern = AST::Pattern.new(:value, [literal(1)])
    clause = AST::When.new([pattern], [literal(:one)])
    expected = AST::Case.new(AST::BareCall.new(:value), [clause], nil)
    assert_equal(expected, GeneratedRubyFrontend.parse("case value; in 1; :one; end").statements.first)
  end

  test "rightward pattern matches retain their single case clause" do
    pattern = AST::Pattern.new(:hash, [[AST::Pair.new(literal(:key), AST::Pattern.new(:variable, [:value]))], nil])
    asserted = AST::Case.new(AST::BareCall.new(:input), [AST::When.new([pattern], [])], nil)
    tested = AST::Case.new(AST::BareCall.new(:input), [AST::When.new([pattern], [literal(true)])], [literal(false)])

    assert_equal(asserted, GeneratedRubyFrontend.parse("input => {key: value}").statements.first)
    assert_equal(tested, GeneratedRubyFrontend.parse("input in {key: value}").statements.first)
  end

  test "qualified array and find patterns keep their constant and elements" do
    constant = AST::Variable.new(:constant, :Point)
    x, y, z = %i[x y z].map { |name| AST::Pattern.new(:variable, [name]) }
    rest = AST::Pattern.new(:rest, [nil])
    {
      "Point[x, y, z]" => [:array, [[x, y, z], nil, [], constant]],
      "Point(x, *, y)" => [:array, [[x], rest, [y], constant]],
      "Point()" => [:array, [[], nil, [], constant]],
      "Point(*, x, *)" => [:find, [rest, [x], rest, constant]],
      "x, y, z" => [:array, [[x, y, z], nil, []]],
      "x," => [:array, [[x], rest, []]],
      "(Point)" => [:value, [constant]]
    }.each do |source, (kind, values)|
      assert_equal(AST::Pattern.new(kind, values), parse_pattern(source), source)
    end
  end

  test "hash patterns distinguish string keys and rest forms" do
    pair = AST::Pair.new(literal(:key), AST::Pattern.new(:value, [literal(1)]))
    {
      '{"key": 1}' => [[pair], nil],
      "{key: 1, **nil}" => [[pair], AST::Pattern.new(:no_rest, [])],
      "{key: 1, **rest}" => [[pair], AST::Pattern.new(:rest, [:rest])],
      "{**}" => [[], AST::Pattern.new(:rest, [nil])],
      "{}" => [[], nil]
    }.each do |source, values|
      assert_equal(AST::Pattern.new(:hash, values), parse_pattern(source), source)
    end
  end

  test "general syntax agrees with RubyVM" do
    SyntaxCompatibility.sources.each do |source|
      assert_equal(SyntaxCompatibility.rubyvm(source),
        SyntaxCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  test "parameters agree with RubyVM" do
    ParameterCompatibility.sources.each do |source|
      assert_equal(ParameterCompatibility.rubyvm(source),
        ParameterCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  test "block parameters keep optional defaults before a rest parameter" do
    rest = AST::BlockParameters.new(:rest, :b)
    optional = AST::Parameter.new(:optional, :a, literal(1))
    assert_equal([optional, rest], block_parameters("foo { |a = 1, *b| }").value)
    assert_equal([optional, rest, AST::BlockParameters.new(:post, :c), AST::Parameter.new(:block, :d, nil)],
      block_parameters("foo { |a = 1, *b, c, &d| }").value)
  end

  test "destructured parameters keep their rest and post names" do
    rest = AST::BlockParameters.new(:rest, :b)
    post = AST::BlockParameters.new(:post, :c)
    assert_equal(AST::BlockParameters.new(:destructured, [[:a, rest, post]]),
      block_parameters("foo { |(a, *b, c)| }"))
    assert_equal(AST::BlockParameters.new(:destructured, [rest]), block_parameters("foo { |(*b)| }"))
    assert_equal(AST::BlockParameters.new(:destructured, [AST::BlockParameters.new(:rest, nil)]),
      block_parameters("foo { |(*)| }"))
  end

  test "blocks keep every block-local variable" do
    assert_equal([:a, AST::BlockParameters.new(:locals, [:x, :y])],
      block_parameters("foo { |a; x, y| }").value)
  end

  test "patterns agree with RubyVM" do
    # Captures and pinned locals also resolve around block parameters.
    sources = PatternCompatibility.sources +
      ["o = 0; foo { |i| case z; in [n, ^o, ^i] then [n, i]; end }"]
    sources.each do |source|
      assert_equal(PatternCompatibility.rubyvm(source),
        PatternCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  test "pattern guards read variables captured by their pattern" do
    guard = parse_pattern("captured if captured")
    assert_equal(AST::Pattern.new(:guard,
      [AST::Pattern.new(:variable, [:captured]), AST::LocalRead.new(:captured)]), guard)
  end

  def block_parameters(source)
    GeneratedRubyFrontend.parse(source).statements.first.parameters
  end

  def parse_pattern(source)
    GeneratedRubyFrontend.parse("case value; in #{source} then nil; end").statements.first.whens.first.patterns.first
  end

  test "rightward scalar patterns retain their pattern wrapper" do
    literal_pattern = AST::Pattern.new(:value, [AST::StringLiteral.new("foo")])
    variable_pattern = AST::Pattern.new(:variable, [:value])

    assert_equal(AST::Case.new(AST::StringLiteral.new("input"), [AST::When.new([literal_pattern], [])], nil),
      GeneratedRubyFrontend.parse('"input" => "foo"').statements.first)
    assert_equal(AST::Case.new(AST::BareCall.new(:input), [AST::When.new([variable_pattern], [])], nil),
      GeneratedRubyFrontend.parse("input => value").statements.first)
  end

  test "case in array patterns preserves captures and rest captures" do
    captures = AST::Pattern.new(:array, [[AST::Pattern.new(:variable, [:a]), AST::Pattern.new(:variable, [:b])], nil, []])
    captures_clause = AST::When.new([captures], [literal(:pair)])
    captures_case = AST::Case.new(AST::BareCall.new(:value), [captures_clause], nil)
    assert_equal(captures_case, GeneratedRubyFrontend.parse("case value; in [a, b]; :pair; end").statements.first)

    rest = AST::Pattern.new(:array, [[AST::Pattern.new(:variable, [:a])], AST::Pattern.new(:rest, [:rest]), []])
    rest_clause = AST::When.new([rest], [literal(:rest)])
    rest_case = AST::Case.new(AST::BareCall.new(:value), [rest_clause], nil)
    assert_equal(rest_case, GeneratedRubyFrontend.parse("case value; in [a, *rest]; :rest; end").statements.first)
  end

  test "case in supports pinned values and pattern guards" do
    pinned = AST::Pattern.new(:pin, [AST::LocalRead.new(:expected)])
    pinned_clause = AST::When.new([pinned], [AST::BareCall.new(:matched)])
    pinned_source = "expected = 1; case value; in ^expected; matched; end"
    pinned_tree = GeneratedRubyFrontend.parse(pinned_source)
    assert_equal(AST::LocalWrite.new(:expected, literal(1)), pinned_tree.statements.first)
    assert_equal(AST::Case.new(AST::BareCall.new(:value), [pinned_clause], nil), pinned_tree.statements.last)

    array = AST::Pattern.new(:array, [[AST::Pattern.new(:variable, [:a]), AST::Pattern.new(:variable, [:b])], nil, []])
    guarded = AST::Pattern.new(:guard, [array, AST::BareCall.new(:ready)])
    guard_clause = AST::When.new([guarded], [AST::BareCall.new(:matched)])
    guard_case = AST::Case.new(AST::BareCall.new(:value), [guard_clause], nil)
    assert_equal(guard_case, GeneratedRubyFrontend.parse("case value; in [a, b] if ready; matched; end").statements.first)
  end

  test "case in hash patterns and multiple clauses are preserved" do
    hash_pattern = AST::Pattern.new(:hash, [[AST::Pair.new(literal(:key), AST::Pattern.new(:variable, [:value]))], nil])
    first_clause = AST::When.new([hash_pattern], [AST::BareCall.new(:matched)])
    second_pattern = AST::Pattern.new(:value, [literal(2)])
    second_clause = AST::When.new([second_pattern], [AST::BareCall.new(:other)])
    expected = AST::Case.new(AST::BareCall.new(:value), [first_clause, second_clause], nil)
    source = "case value; in {key: value}; matched; in 2; other; end"
    assert_equal(expected, GeneratedRubyFrontend.parse(source).statements.first)
  end

  test "qualified hash patterns preserve their constant receiver" do
    pair = AST::Pair.new(literal(:key), AST::Pattern.new(:variable, [:value]))
    constant = AST::Variable.new(:constant, :Integer)
    pattern = AST::Pattern.new(:hash, [[pair], nil, constant])
    clause = AST::When.new([pattern], [AST::BareCall.new(:matched)])
    expected = AST::Case.new(AST::BareCall.new(:input), [clause], nil)

    ["case input; in Integer[key: value]; matched; end",
      "case input; in Integer(key: value); matched; end"].each do |source|
      assert_equal(expected, GeneratedRubyFrontend.parse(source).statements.first, source)
    end
  end

  test "qualified constant paths in patterns retain their full path" do
    constant = AST::ConstantPath.new(AST::Variable.new(:constant, :Prism), :CaseNode)
    pair = AST::Pair.new(literal(:key), AST::Pattern.new(:variable, [:captured]))
    pattern = AST::Pattern.new(:hash, [[pair], nil, constant])
    expected = AST::Case.new(AST::BareCall.new(:value), [AST::When.new([pattern], [])], nil)

    assert_equal(expected, GeneratedRubyFrontend.parse("case value; in Prism::CaseNode[key: captured]; end").statements.first)
  end

  test "nested case patterns preserve array and hash captures" do
    nested_hash = AST::Pattern.new(:hash, [[AST::Pair.new(literal(:key), AST::Pattern.new(:variable, [:b]))], nil])
    nested_array = AST::Pattern.new(:array, [[AST::Pattern.new(:variable, [:a]), nested_hash], nil, []])
    clause = AST::When.new([nested_array], [literal(:nested)])
    expected = AST::Case.new(AST::BareCall.new(:value), [clause], nil)
    source = "case value; in [a, {key: b}]; :nested; end"
    assert_equal(expected, GeneratedRubyFrontend.parse(source).statements.first)
  end

  test "case in supports alternative literal patterns" do
    alternative = AST::Pattern.new(:or, [AST::Pattern.new(:value, [literal(1)]), AST::Pattern.new(:value, [literal(2)])])
    clause = AST::When.new([alternative], [AST::BareCall.new(:matched)])
    expected = AST::Case.new(AST::BareCall.new(:value), [clause], nil)
    assert_equal(expected, GeneratedRubyFrontend.parse("case value; in 1 | 2; matched; end").statements.first)
  end

  test "case in supports as and find patterns" do
    as_pattern = AST::Pattern.new(:as, [AST::Pattern.new(:value, [literal(1)]), AST::Pattern.new(:variable, [:value])])
    as_clause = AST::When.new([as_pattern], [AST::BareCall.new(:matched)])
    assert_equal(AST::Case.new(AST::BareCall.new(:input), [as_clause], nil),
      GeneratedRubyFrontend.parse("case input; in 1 => value; matched; end").statements.first)

    anonymous_rest = AST::Pattern.new(:rest, [nil])
    find_pattern = AST::Pattern.new(:find, [anonymous_rest, [AST::Pattern.new(:value, [literal(1)])], anonymous_rest])
    find_clause = AST::When.new([find_pattern], [AST::BareCall.new(:matched)])
    assert_equal(AST::Case.new(AST::BareCall.new(:input), [find_clause], nil),
      GeneratedRubyFrontend.parse("case input; in [*, 1, *]; matched; end").statements.first)
  end

  test "array and hash literals build structured AST nodes" do
    array = AST::ArrayLiteral.new([literal(1), literal(2)])
    assert_equal(AST::Program.new([array]), parse([:tLBRACK, nil], [:tINTEGER, 1], [",", nil], [:tINTEGER, 2], ["]", nil]))
    pair = AST::Pair.new(literal(1), literal(2))
    hash = AST::HashLiteral.new([pair])
    assert_equal(AST::Program.new([hash]), parse([:tLBRACE, nil], [:tINTEGER, 1], ["=>", nil], [:tINTEGER, 2], ["}", nil]))
    assert_equal(AST::Program.new([AST::ArrayLiteral.new([])]), parse([:tLBRACK, nil], ["]", nil]))
    assert_equal(AST::Program.new([AST::HashLiteral.new([])]), parse([:tLBRACE, nil], ["}", nil]))
  end

  test "call label arguments use the same hash node as hash literals" do
    pair = AST::Pair.new(AST::Literal.new(:name), literal(1))
    keyword_arguments = AST::HashLiteral.new([pair])
    assert_equal(AST::Call.new(:foo, [keyword_arguments]), GeneratedRubyFrontend.parse("foo(name: 1)").statements.first)
    assert_equal(AST::Call.new(:foo, [AST::HashLiteral.new([pair])]),
      GeneratedRubyFrontend.parse("foo({name: 1})").statements.first)

    values = GeneratedRubyFrontend.parse("foo(0, first: 1, second: 2)").statements.first
    assert_equal(AST::Call.new(:foo, [literal(0), AST::HashLiteral.new([
      AST::Pair.new(AST::Literal.new(:first), literal(1)),
      AST::Pair.new(AST::Literal.new(:second), literal(2))
    ])]), values)

    receiver_call = GeneratedRubyFrontend.parse("object.foo(name: 1)").statements.first
    assert_equal(AST::ReceiverCall.new(AST::BareCall.new(:object), :".", :foo, [keyword_arguments]), receiver_call)
  end

  test "command blocks accept block parameters" do
    parameters = AST::BlockParameters.new(:required, [:value])
    body = [AST::LocalRead.new(:value)]
    assert_equal(AST::Program.new([AST::BlockCall.new(AST::Call.new(:each, []), parameters, body)]),
      GeneratedRubyFrontend.parse("each { |value| value }"))
    assert_equal(AST::Program.new([AST::BlockCall.new(AST::Call.new(:each, []), parameters, body)]),
      GeneratedRubyFrontend.parse("each do |value| value end"))
  end

  test "block-only parameters retain their block parameter kind" do
    tree = GeneratedRubyFrontend.parse("items.each { |&block| block.call }")
    parameters = tree.statements.first.parameters
    assert_equal(AST::BlockParameters.new(:required, [AST::Parameter.new(:block, :block, nil)]), parameters)
  end

  test "method bodies after splat arguments accept hash literals" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse('def decode(*) { foo: "decoded" } end')
    end
  end

  test "lambda blocks restore an enclosing do block" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("included do\n  value = ->(body) { body }\n  Mime[:html]\nend")
    end
  end

  test "heredoc suffixes retain literal expression context" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("value = <<~TEXT unless condition\n  body\nTEXT\n")
    end
  end

  test "singleton class endings preserve enclosing blocks" do
    source = <<~RUBY
      tests(Class.new(ActionController::Base) do
        class << self
          attr_accessor :last_parameters
        end

        def parse
        end
      end)
    RUBY
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "singleton class definitions retain receiver and body" do
    empty = GeneratedRubyFrontend.parse("class << self; end")
    assert_equal(AST::Program.new([AST::SingletonClassDef.new(AST::Self.new, [])]), empty)

    with_method = GeneratedRubyFrontend.parse("class << object; def x; end; end")
    singleton_class = with_method.statements.first
    assert_kind_of(AST::SingletonClassDef, singleton_class)
    assert_kind_of(AST::BareCall, singleton_class.receiver)
    assert_equal(:object, singleton_class.receiver.name)
    assert_kind_of(AST::Def, singleton_class.body.first)
    assert_equal(:x, singleton_class.body.first.name)
  end

  test "method chains may continue after a newline before a dot" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = result\n  .first\n  .last") }
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("value = result\n  .first\n  # keep chaining\n  .last")
    end
  end

  test "conditional endings preserve enclosing blocks" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("include(Module.new do\n  define_method(:value) do\n    if condition\n      value\n    else\n      other\n    end\n  end\nend)")
    end
  end

  test "method endings preserve enclosing blocks" do
    source = <<~RUBY
      values = Array.new(3, Class.new do
        def create; end
        def update; end
      end)
    RUBY
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "negative command arguments use a block do token" do
    assert_nothing_raised { GeneratedRubyFrontend.parse('assert_difference "x", -(value.count) do; value; end') }
  end

  test "operator method definitions do not start literals" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def %(other); end\ndef /(other); end") }
  end

  test "operator method definitions preserve binary and unary names" do
    assert_equal(:+, GeneratedRubyFrontend.parse("def +(other); end").statements.first.name)
    assert_equal(:-, GeneratedRubyFrontend.parse("def -(other); end").statements.first.name)
    assert_equal(:+@, GeneratedRubyFrontend.parse("def +@(other); end").statements.first.name)
    assert_equal(:-@, GeneratedRubyFrontend.parse("def -@(other); end").statements.first.name)
  end

  test "slash and percent symbols do not start literals" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("calculate(:/, value)\ncalculate(:%, value)") }
  end

  test "operator symbols end an alias expression" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias_method :regular_writer, :[]=\nunless condition\nend") }
  end

  test "ampersand symbols end an expression" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("name == :&\nname\n") }
  end

  test "Rails trick syntax remains parseable" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse(<<~RUBY)
        def source_location
          if line_number
            "on line"
          else
            "in "
          end + file_name
        end
      RUBY
      GeneratedRubyFrontend.parse(<<~RUBY)
        helper(Module.new do
          def render_from_helper
            from_test_case(suffix: "!")
          end
        end)
      RUBY
      GeneratedRubyFrontend.parse(<<~RUBY)
        def exec_queries
          super do |record|
            set_inverse(record)
            yield record if block_given?
          end
        end
      RUBY
      GeneratedRubyFrontend.parse(<<~RUBY)
        result
          .first
          # keep chaining
          .last
      RUBY
      GeneratedRubyFrontend.parse(<<~RUBY)
        def create_table(table_name, **options)
          if block_given?
            super { |table| yield compatible_table_definition(table) }
          else
            super
          end
        end
      RUBY
    end
  end

  test "source lexer recognizes lambda as a lambda expression" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = lambda do\n  work\nend\n") }
  end

  test "lambda bodies preserve their expressions" do
    expected = AST::Program.new([
      AST::LocalWrite.new(:value, AST::Lambda.new([], [AST::BareCall.new(:work)]))
    ])
    assert_equal(expected, GeneratedRubyFrontend.parse("value = -> { work }"))
  end

  test "lambda defaults preserve the enclosing method locals" do
    method = GeneratedRubyFrontend.parse(<<~RUBY).statements.first
      def register(block: -> { render }, **options)
        before_action -> { register(block: block) }, **options
      end
    RUBY

    options = method.body.first.arguments.last.pairs.last.value
    assert_equal(AST::LocalRead.new(:options), options)
  end

  test "lambda parameters do not leak into the enclosing method" do
    method = GeneratedRubyFrontend.parse(<<~RUBY).statements.first
      def register
        ->(value) { value }
        value
      end
    RUBY

    assert_equal(AST::BareCall.new(:value), method.body.last)
  end

  test "lambda parameters do not leak into sibling blocks" do
    method = GeneratedRubyFrontend.parse(<<~RUBY).statements.first
      def register
        ->(name) { name }
        validate { name.dup }
      end
    RUBY

    block_call = method.body.last
    assert_equal(AST::BareCall.new(:name), block_call.body.first.receiver)
  end

  test "lambda parameters do not leak out of a block" do
    program = GeneratedRubyFrontend.parse(<<~RUBY)
      register do
        ->(name) { name }
      end
      validate { name }
    RUBY

    block_call = program.statements.last
    assert_equal(AST::BareCall.new(:name), block_call.body.first)
  end

  test "method bodies may start with an array literal after arguments" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def multi(a, b, c) [a, b, c] end") }
  end

  test "singleton method definitions may parenthesize their receiver" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def (object.foo).bar(value)\n  value\nend") }
  end

  test "if, unless, elsif and else build conditional AST nodes" do
    expected = AST::Program.new([AST::If.new(literal(true), [literal(1)], [literal(2)])])
    assert_equal(expected, parse([:keyword_if, nil], [:keyword_true, nil], [:keyword_then, nil], [:tINTEGER, 1], [:keyword_else, nil], [:tINTEGER, 2], [:keyword_end, nil]))
    unless_tree = AST::Program.new([AST::If.new(AST::Unary.new(:!, literal(true)), [literal(1)], nil)])
    assert_equal(unless_tree, parse([:keyword_unless, nil], [:keyword_true, nil], [:keyword_then, nil], [:tINTEGER, 1], [:keyword_end, nil]))
    nested = AST::Program.new([AST::If.new(literal(true), [literal(1)], AST::If.new(literal(false), [literal(2)], [literal(3)]))])
    assert_equal(nested, parse([:keyword_if, nil], [:keyword_true, nil], [:keyword_then, nil], [:tINTEGER, 1], [:keyword_elsif, nil], [:keyword_false, nil], [:keyword_then, nil], [:tINTEGER, 2], [:keyword_else, nil], [:tINTEGER, 3], [:keyword_end, nil]))
  end

  test "unary operators" do
    [[:tUPLUS, :+], [:tUMINUS, :-], [:tUMINUS_NUM, :-]].each do |token, operator|
      assert_equal(AST::Program.new([AST::Unary.new(operator, literal(2))]), parse([token, nil], [:tINTEGER, 2]))
    end
  end

  test "assignment and subsequent local reference" do
    [";", "\n"].each do |separator|
      expected = AST::Program.new([AST::LocalWrite.new(:a, literal(1)), AST::Binary.new(:+, AST::LocalRead.new(:a), literal(2))])
      assert_equal(expected, parse([:tIDENTIFIER, :a], ["=", nil], [:tINTEGER, 1], [separator, nil], [:tIDENTIFIER, :a], ["+", nil], [:tINTEGER, 2]))
    end
    assert_equal(AST::Program.new([AST::LocalWrite.new(:a, AST::LocalRead.new(:a))]), parse([:tIDENTIFIER, :a], ["=", nil], [:tIDENTIFIER, :a]))
  end

  test "a reference before the assignment is a bare call" do
    expected = AST::Program.new([
      AST::Call.new(:p, [AST::BareCall.new(:value)]),
      AST::LocalWrite.new(:value, literal(1))
    ])
    assert_equal(expected, GeneratedRubyFrontend.parse("p value\nvalue = 1"))

    method = GeneratedRubyFrontend.parse("def read\n  p value\n  value = 1\nend").statements.first
    assert_equal(AST::BareCall.new(:value), method.body.first.arguments.first)

    method = GeneratedRubyFrontend.parse("def read\n  p value\n  value = 1\n  p value\nend").statements.first
    assert_equal(AST::LocalRead.new(:value), method.body.last.arguments.first)

    it_reference = GeneratedRubyFrontend.parse("p it\nit = 1")
    assert_equal(AST::BareCall.new(:it), it_reference.statements.first.arguments.first)
  end

  test "attribute assignments preserve their receiver and setter name" do
    ["self.value = 1", "object.value = 1", "object::value = 1"].each do |source|
      assignment = GeneratedRubyFrontend.parse(source).statements.first
      assert_kind_of(AST::LocalWrite, assignment, source)
      assert_kind_of(AST::Field, assignment.name, source)
      assert_equal(:value, assignment.name.name, source)
    end

    local_assignment = GeneratedRubyFrontend.parse("value = 1").statements.first
    assert_kind_of(AST::LocalWrite, local_assignment)
    assert_equal(:value, local_assignment.name)
  end

  test "attribute opassign preserves its receiver and operator" do
    assignment = GeneratedRubyFrontend.parse("self.identifiers += values").statements.first
    assert_kind_of(AST::OpAssign, assignment)
    assert_equal(:+, assignment.operator)
    assert_equal(AST::Field.new(AST::Self.new, :".", :identifiers), assignment.target)
    assert_equal(AST::BareCall.new(:values), assignment.value)
  end

  test "local opassign retains its dedicated AST node" do
    assignment = GeneratedRubyFrontend.parse("pos += 1").statements.first
    assert_equal(AST::OpAssign.new(:pos, :+, AST::Literal.new(1)), assignment)
  end

  test "index opassign retains its receiver and index arguments" do
    assignment = GeneratedRubyFrontend.parse("values[index] += 1").statements.first
    assert_kind_of(AST::OpAssign, assignment)
    assert_equal(AST::Index.new(AST::BareCall.new(:values), [AST::BareCall.new(:index)]), assignment.target)
    assert_equal(:+, assignment.operator)
    assert_equal(AST::Literal.new(1), assignment.value)
  end

  test "association entries in arrays form a trailing hash element" do
    expected = AST::ArrayLiteral.new([
      AST::Literal.new(:from),
      AST::HashLiteral.new([AST::Pair.new(AST::Literal.new(:attachments), AST::ArrayLiteral.new([]))])
    ])
    assert_equal(expected, GeneratedRubyFrontend.parse("[:from, attachments: []]").statements.first)
  end

  test "defined expression parentheses stop before following logical operators" do
    left = AST::Call.new(:defined, [AST::Variable.new(:constant, :A)])
    right = AST::Call.new(:defined, [AST::Variable.new(:constant, :B)])
    expected = AST::Binary.new(:"&&", left, right)
    assert_equal(expected, GeneratedRubyFrontend.parse("defined?(A) && defined?(B)").statements.first)

    grouped = GeneratedRubyFrontend.parse("defined?(A && B)").statements.first
    assert_equal(AST::Call.new(:defined, [AST::Binary.new(:"&&",
      AST::Variable.new(:constant, :A), AST::Variable.new(:constant, :B))]), grouped)
  end

  test "defined expression logical chains retain RubyVM left association" do
    source = "ActionController::TestCase.executor_around_each_request && defined?(Rails.application) && Rails.application"
    expected = AST::Binary.new(:"&&",
      AST::Binary.new(:"&&",
        AST::ReceiverCall.new(AST::ConstantPath.new(AST::Variable.new(:constant, :ActionController), :TestCase), :".", :executor_around_each_request, []),
        AST::Call.new(:defined, [AST::ReceiverCall.new(AST::Variable.new(:constant, :Rails), :".", :application, [])]),
      ),
      AST::ReceiverCall.new(AST::Variable.new(:constant, :Rails), :".", :application, [])
    )
    assert_equal(expected, GeneratedRubyFrontend.parse(source).statements.first)
  end

  test "bare names and parse state isolation" do
    expected = AST::Program.new([AST::BareCall.new(:a)])
    assert_equal(expected, parse([:tIDENTIFIER, "a"]))
    parse([:tIDENTIFIER, :a], ["=", nil], [:tINTEGER, 1])
    assert_equal(expected, parse([:tIDENTIFIER, :a]))
    assert_raise(GeneratedRubyFrontend::ParseError) { parse([:tIDENTIFIER, :a], ["=", nil]) }
    assert_equal(expected, parse([:tIDENTIFIER, :a]))
  end

  test "unsupported syntax reports its upstream rule" do
    inputs = []
    inputs.each do |tokens|
      error = assert_raise(GeneratedRubyFrontend::UnsupportedSyntax) { GeneratedRubyFrontend.send(:parse_tokens, tokens) }
      assert_kind_of(String, error.rule)
      assert_kind_of(Integer, error.line)
      assert_include(error.message, "upstream parse.y:")
    end
    assert_equal(AST::Program.new([literal(1)]), parse([:tINTEGER, 1]))
  end

  test "invalid token streams stop without recovery" do
    [[[:UNKNOWN, nil]], [[256, nil]], [[:tINTEGER, 1], ["+", nil]], [[:tINTEGER, 1], [:tINTEGER, 2]]].each do |tokens|
      assert_raise(GeneratedRubyFrontend::ParseError) { GeneratedRubyFrontend.send(:parse_tokens, tokens) }
    end
  end

  test "source input uses the Ruby lexer and preserves token parse results" do
    expected = AST::Program.new([
      AST::LocalWrite.new(:a, literal(1)),
      AST::Binary.new(:+, AST::LocalRead.new(:a), literal(2))
    ])
    assert_equal(expected, GeneratedRubyFrontend.parse("a = 1\na + 2", filename: "example.rb"))
    assert_equal(AST::Program.new([AST::Call.new(:f, [literal(1), literal(2)])]),
      GeneratedRubyFrontend.parse("f(1, 2)"))
    assert_equal(AST::Program.new([AST::StringLiteral.new("hello")]),
      GeneratedRubyFrontend.parse('"hello"'))
  end

  test "source lexer errors include source position" do
    error = assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse('"unterminated', filename: "broken.rb") }
    assert_include(error.message, "broken.rb:1:")
  end

  test "source lexer preserves literal kinds" do
    assert_equal(AST::XStringLiteral.new("echo"), GeneratedRubyFrontend.parse("`echo`").statements.first)
    assert_equal(AST::RegexpLiteral.new("a[b]", 0, "US-ASCII"), GeneratedRubyFrontend.parse("/a[b]/").statements.first)
    assert_equal(AST::StringLiteral.new("quiet"), GeneratedRubyFrontend.parse("%q(quiet)").statements.first)
    assert_equal(AST::ArrayLiteral.new([AST::StringLiteral.new("one"), AST::StringLiteral.new("two")]),
      GeneratedRubyFrontend.parse("%w(one two)").statements.first)
    assert_equal(AST::ArrayLiteral.new([:one, :two]),
      GeneratedRubyFrontend.parse("%i(one two)").statements.first)
    assert_equal(AST::RegexpLiteral.new("a", 0, "US-ASCII"), GeneratedRubyFrontend.parse("%r(a)").statements.first)
  end

  test "source lexer preserves interpolated symbols and xstrings" do
    assert_equal(AST::DynamicSymbol.new(["pre", AST::BareCall.new(:name), "post"]),
      GeneratedRubyFrontend.parse(%q{:"pre#{name}post"}).statements.first)
    assert_equal(AST::XStringLiteral.new(["printf ", AST::BareCall.new(:name)]),
      GeneratedRubyFrontend.parse(%q{`printf #{name}`}).statements.first)
  end

  test "source lexer preserves simple string interpolation" do
    assert_equal(AST::InterpolatedString.new([
      "hello ", AST::Binary.new(:+, literal(1), literal(2)), " world"
    ]), GeneratedRubyFrontend.parse('"hello #{1 + 2} world"').statements.first)
    assert_equal(AST::InterpolatedString.new([AST::BareCall.new(:name)]),
      GeneratedRubyFrontend.parse('"#{name}"').statements.first)
  end

  test "source lexer preserves interpolation in percent strings" do
    expected = AST::InterpolatedString.new(["hello ", AST::BareCall.new(:name)])
    assert_equal(expected, GeneratedRubyFrontend.parse('%Q(hello #{name})').statements.first)
    assert_equal(expected, GeneratedRubyFrontend.parse('%(hello #{name})').statements.first)
    regexp = GeneratedRubyFrontend.parse('%r(#{x})i').statements.first
    assert_equal([AST::BareCall.new(:x)], regexp.value)
    assert_equal(1, regexp.options)
    assert_nil(regexp.encoding)
  end

  test "source lexer handles heredoc indentation and line endings" do
    assert_equal(AST::StringLiteral.new("one\n  two\n"),
      GeneratedRubyFrontend.parse("<<~TEXT\n  one\n    two\n  TEXT\n").statements.first)
    assert_equal(AST::StringLiteral.new("  one\n"),
      GeneratedRubyFrontend.parse("<<-TEXT\n  one\n    TEXT\n").statements.first)
    assert_equal(AST::StringLiteral.new("one\ntwo\n"),
      GeneratedRubyFrontend.parse("<<TEXT\r\none\r\ntwo\r\nTEXT\r\n").statements.first)
    assert_equal(AST::XStringLiteral.new("echo\n"),
      GeneratedRubyFrontend.parse("<<`TEXT`\necho\nTEXT\n").statements.first)
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("warn(<<~MSG.squish)\n  warning\nMSG\naddress\n")
    end
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("warn <<~MSG\n  warning\nMSG\naddress\n")
    end
  end

  test "source lexer handles multiple heredocs on one line" do
    source = "value = <<FIRST, <<SECOND\nfirst\nFIRST\nsecond\nSECOND\n"
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "source lexer distinguishes shifts and command symbols" do
    assert_equal(AST::Binary.new(:<<, literal(1), literal(2)),
      GeneratedRubyFrontend.parse("1 << 2").statements.first)
    assert_equal(AST::Literal.new(:bar),
      GeneratedRubyFrontend.parse("foo = :bar").statements.first.value)
    assert_equal(AST::RangeLiteral.new(:"...", literal(1), literal(3)),
      GeneratedRubyFrontend.parse("1...3").statements.first)
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("def f(...)").each.to_a
    assert_equal(:tBDOT3, tokens[3].first)
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("def f(value, ...)").each.to_a
    assert_equal(:tBDOT3, tokens[5].first)
  end

  test "source lexer preserves UTF-8 character literals" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("?h ?あ")
    tokens = lexer.each.to_a
    assert_equal([:tCHAR, :tCHAR], tokens.first(2).map(&:first))
    assert_equal(["h", "あ"], tokens.first(2).map(&:last))
  end

  test "source lexer exposes parse-local lexical context" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f(1)", record_history: true)
    assert_equal(:expr_beg, lexer.context.lex_state)
    assert_true(lexer.context.command_start)
    lexer.each.to_a
    assert_equal(:expr_end, lexer.context.lex_state)
    assert_false(lexer.context.command_start)
    assert_equal([], lexer.context.delimiter_stack)
    assert_equal([:tIDENTIFIER, "(", :tINTEGER, ")"], lexer.context.token_history)
    assert_equal([:tIDENTIFIER, "(", :tINTEGER, ")"],
      lexer.context.state_history.map { |entry| entry.fetch(:token) })
    assert_equal(1, lexer.context.state_history[1].fetch(:delimiter_depth))
    assert_equal(0, lexer.context.state_history.last.fetch(:delimiter_depth))

    hash_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("{a: 1}", record_history: true)
    hash_lexer.each.to_a
    hash_states = hash_lexer.context.state_history
    assert_equal(1, hash_states.find { |entry| entry.fetch(:token) == :tLBRACE }.fetch(:delimiter_depth))
    assert_equal(0, hash_states.find { |entry| entry.fetch(:token) == "}" }.fetch(:delimiter_depth))

    command_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f (1)", record_history: true)
    command_lexer.each.to_a
    command_states = command_lexer.context.state_history
    assert_equal(1, command_states.find { |entry| entry.fetch(:token) == :tLPAREN_ARG }.fetch(:cmdarg_depth))
    assert_equal(0, command_states.find { |entry| entry.fetch(:token) == ")" }.fetch(:cmdarg_depth))

    block_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f do; 1; end", record_history: true)
    block_lexer.each.to_a
    block_states = block_lexer.context.state_history
    assert_equal(1, block_states.find { |entry| entry.fetch(:token) == :keyword_do }.fetch(:block_depth))
    assert_equal(0, block_states.find { |entry| entry.fetch(:token) == :keyword_end }.fetch(:block_depth))

    scope_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("def f; end", record_history: true)
    scope_lexer.each.to_a
    scope_states = scope_lexer.context.state_history
    assert_equal(1, scope_states.find { |entry| entry.fetch(:token) == :keyword_def }.fetch(:scope_depth))
    assert_equal(0, scope_states.find { |entry| entry.fetch(:token) == :keyword_end }.fetch(:scope_depth))

    brace_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f { 1 }", record_history: true)
    brace_lexer.each.to_a
    brace_states = brace_lexer.context.state_history
    assert_equal(1, brace_states.find { |entry| entry.fetch(:token) == "{" }.fetch(:block_depth))
    assert_equal(0, brace_states.find { |entry| entry.fetch(:token) == "}" }.fetch(:block_depth))

    other = GeneratedRubyFrontend.const_get(:Lexer, false).new("value", record_history: true)
    assert_equal(:expr_beg, other.context.lex_state)
    assert_true(other.context.command_start)
    other.send(:next_token)
    assert_false(other.context.command_start)
    other.each.to_a
    assert_equal(:expr_end, other.context.lex_state)
    assert_false(other.context.command_start)
  end

  test "parser feeds shift and reduce events into source context" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f(1)", record_history: true)
    GeneratedRubyFrontend.send(:parse_tokens, lexer.each, lexical_context: lexer.context)
    assert_true(lexer.context.parser_events.any? { |event| event.first == :shift })
    assert_true(lexer.context.parser_events.any? { |event| event.first == :reduce })
    assert_empty(lexer.context.parser_delimiter_stack)
    assert_empty(lexer.context.parser_cmdarg_stack)
    assert_empty(lexer.context.parser_block_stack)
    block_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f do; 1; end", record_history: true)
    GeneratedRubyFrontend.send(:parse_tokens, block_lexer.each, lexical_context: block_lexer.context)
    assert_empty(block_lexer.context.parser_block_stack)
    condition_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("while condition do; body; end", record_history: true)
    GeneratedRubyFrontend.send(:parse_tokens, condition_lexer.each, lexical_context: condition_lexer.context)
    assert_empty(condition_lexer.context.parser_condition_stack)
    scope_lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("def f; -> { 1 }; end", record_history: true)
    GeneratedRubyFrontend.send(:parse_tokens, scope_lexer.each, lexical_context: scope_lexer.context)
    assert_empty(scope_lexer.context.parser_scope_stack)
    pretokenized = GeneratedRubyFrontend.const_get(:Lexer, false).new("f(1)", record_history: true)
    tokens = pretokenized.each.to_a
    GeneratedRubyFrontend.send(:parse_tokens, tokens)
    assert_empty(pretokenized.context.parser_events)
  end

  test "parsing records no history unless asked" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("def f(a) = g { a }")
    GeneratedRubyFrontend.send(:parse_tokens, lexer.each, lexical_context: lexer.context)
    assert_empty(lexer.context.state_history)
    assert_empty(lexer.context.parser_events)
  end

  test "source lexer enters fname state for definitions and aliases" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("def value=; end", record_history: true)
    lexer.each.to_a
    def_name = lexer.context.state_history.find do |entry|
      entry.fetch(:token) == :tFID
    end
    assert_equal(:expr_fname, def_name.fetch(:lex_state))

    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("alias eql? ==", record_history: true)
    lexer.each.to_a
    alias_name = lexer.context.state_history.find do |entry|
      entry.fetch(:token) == :tFID
    end
    assert_equal(:expr_fname, alias_name.fetch(:lex_state))
  end

  test "source lexer distinguishes label and labeled states" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("f at: 1", record_history: true)
    lexer.each.to_a
    states = lexer.context.state_history
    assert_equal(:expr_label, states.find { |entry| entry.fetch(:token) == :tLABEL }.fetch(:lex_state))
    assert_equal(:expr_labeled, states.find { |entry| entry.fetch(:token) == :tINTEGER }.fetch(:lex_state))
  end

  test "source lexer treats spaced empty brackets as an array literal" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("assert_equal [], value").each.to_a
    assert_equal([:tIDENTIFIER, :tLBRACK, "]", ",", :tIDENTIFIER, 0], tokens.map(&:first))
  end

  test "source lexer treats spaced bracket arguments as array literals" do
    tree = GeneratedRubyFrontend.parse("foo [1], name: 2").statements.first
    assert_equal(AST::ArrayLiteral.new([literal(1)]), tree.arguments.first)
    assert_equal(AST::HashLiteral.new([AST::Pair.new(AST::Literal.new(:name), literal(2))]), tree.arguments.last)
  end

  test "source lexer treats predicate and bang methods as identifiers" do
    assert_equal(AST::Def.new(:stopping?, [], [literal(1)]),
      GeneratedRubyFrontend.parse("def stopping?; 1; end").statements.first)
    assert_equal(AST::Def.new(:halt!, [], [literal(1)]),
      GeneratedRubyFrontend.parse("def halt!; 1; end").statements.first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("value.match?(pattern)") }
  end

  test "source lexer handles contextual punctuation in Ruby expressions" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("f(foo?: true)").each.to_a
    assert_equal([:tIDENTIFIER, "(", :tLABEL, :keyword_true, ")", 0], tokens.map(&:first))
    assert_nothing_raised { GeneratedRubyFrontend.parse("f(foo?: true)") }

    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("list_tables[]").each.to_a
    assert_equal([:tIDENTIFIER, "[", "]", 0], tokens.map(&:first))
    assert_kind_of(AST::Index, GeneratedRubyFrontend.parse("list_tables[]").statements.first)

    assert_nothing_raised { GeneratedRubyFrontend.parse("x = if y; 'a'; else; 'b'; end + z") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("helper.({a: 1})") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("assert ?h.in?(\"hello\")") }
    assert_nothing_raised { GeneratedRubyFrontend.parse('value ?"" : "fallback"') }
  end

  test "source lexer uses regular brace blocks for calls and proc values" do
    ["foo { 1 }", "[proc { 1 }]", "foo { 1 }.first", "foo { 1 } || bar"].each do |source|
      tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(source).each.to_a
      assert_not_include(tokens.map(&:first), :tAMPER, source)
      assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
    end

    assert_nothing_raised { GeneratedRubyFrontend.parse("f(&block)") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("map(&:to_s)") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("a & b") }
  end

  test "source lexer keeps definition and block contexts for operators" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def ==(x); self.x == x; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("def []=(x); x; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("x = -> *args do; 1; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("def f; super do |x| x end; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("def f; super { |x| x }; end") }
  end

  test "source lexer distinguishes splat and block argument operators" do
    assert_equal(AST::Call.new(:f, [AST::Splat.new(AST::BareCall.new(:args))]),
      GeneratedRubyFrontend.parse("f(*args)").statements.first)
    assert_equal(AST::Call.new(:map, [AST::BlockPass.new([], AST::Literal.new(:to_s))]),
      GeneratedRubyFrontend.parse("map(&:to_s)").statements.first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("f(1, *args)") }
  end

  test "symbols can be built from variable-shaped values" do
    builder = GeneratedRubyFrontend.const_get(:Builder, false).new
    assert_equal(AST::Literal.new(:value), builder.symbol(AST::Variable.new(:local, :value)))
  end

  test "source lexer accepts argumentless command blocks" do
    assert_equal(AST::BlockCall.new(AST::Call.new(:included, []), AST::BlockParameters.new(:none, nil), [literal(1)]),
      GeneratedRubyFrontend.parse("included do\n  1\nend").statements.first)
    assert_equal(AST::BlockCall.new(AST::ReceiverCall.new(AST::BareCall.new(:foo), :".", :bar, []), AST::BlockParameters.new(:none, nil), [literal(1)]),
      GeneratedRubyFrontend.parse("foo.bar do\n  1\nend").statements.first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("foo before: :bar do |value| value end\n") }
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("items << lambda do").each.to_a
    assert_equal([:tIDENTIFIER, :tLSHFT, :tIDENTIFIER, :keyword_do], tokens[0, 4].map(&:first))
    assert_nothing_raised { GeneratedRubyFrontend.parse("items << lambda do\n  work\nend\n") }
  end

  test "source lexer recognizes shorthand percent literals in command arguments" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("assert %(value)\n").each.to_a
    assert_equal([:tIDENTIFIER, :tSTRING_BEG, :tSTRING_CONTENT, :tSTRING_END], tokens[0, 4].map(&:first))
    assert_equal(AST::StringLiteral.new("value"), GeneratedRubyFrontend.parse("assert %(value)\n").statements.first.arguments.first)
  end

  test "source lexer recognizes beginless ranges" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("f in: ..range_end\n").each.to_a
    assert_equal(:tBDOT2, tokens.map(&:first)[2])
    assert_nothing_raised { GeneratedRubyFrontend.parse("f in: ..range_end\n") }
  end

  test "source lexer keeps special global variables intact" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(%q{"pid #{$$}"\n}).each.to_a
    assert_equal([:tSTRING_BEG, :tSTRING_CONTENT, :tSTRING_DBEG, :tGVAR, :tSTRING_DEND, :tSTRING_END],
      tokens[0, 6].map(&:first))
    assert_equal(:"$$", tokens[3][1])
  end

  test "source lexer keeps the load path global intact" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("$:.unshift(\"lib\")\n").each.to_a
    assert_equal(:tGVAR, tokens.first.first)
    assert_equal(:"$:", tokens.first.last)
    assert_nothing_raised { GeneratedRubyFrontend.parse("$:.unshift(\"lib\")\n") }
  end

  test "source lexer treats keyword-shaped method names as fname tokens" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("def then(&block)\nend\n").each.to_a
    assert_equal(:tFID, tokens[1].first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("def then(&block)\nend\n") }
  end

  test "source lexer preserves newlines before terminators" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def empty\nend\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("if condition\nend\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("foo do\nend\n") }
  end

  test "source lexer preserves block newlines inside calls" do
    source = "Module.new {\n  define_method(:up) { yield(:up); super() }\n  define_method(:down) { yield(:down); super() }\n}\n"
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
    assert_nothing_raised { GeneratedRubyFrontend.parse("Module.new do\n  define_method(:up) do\n    1\n  end\n  define_method(:down) do\n    2\n  end\nend\n") }
  end

  test "source lexer keeps block newlines at their owning delimiter" do
    source = "f(-> {\n  if condition\n    first\n  else\n    second\n  end\n})\n"
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }

    nested = "f {\n  g(\n    first,\n    second\n  )\n}\n"
    assert_nothing_raised { GeneratedRubyFrontend.parse(nested) }
  end

  test "source lexer ignores newlines after operator assignments" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value ||=\n  if condition\n    fallback\n  end\n") }
  end

  test "source lexer uses ordinary do after parenthesized calls" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("each(1) do\nend").each.to_a
    assert_include(tokens.map(&:first), :keyword_do)
    assert_equal(AST::BlockCall.new(AST::Call.new(:each, [literal(1)]), AST::BlockParameters.new(:none, nil), []),
      GeneratedRubyFrontend.parse("each(1) do\nend").statements.first)
  end

  test "source lexer does not carry conditional do across statements" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("while condition\n  body\nend\nfoo do\nend\n").each.to_a
    assert_equal(:keyword_do, tokens.map(&:first)[-4])
  end

  test "source lexer balances conditional context" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("while condition do; body; end")
    tokens = lexer.each.to_a
    assert_includes(tokens.map(&:first), :keyword_do_cond)
    assert_empty(lexer.context.condition_stack)

    lexer = GeneratedRubyFrontend.const_get(:Lexer, false).new("until condition\nbody\nend")
    lexer.each.to_a
    assert_empty(lexer.context.condition_stack)
  end

  test "grammar precedence accepts block calls as parenthesized arguments" do
    tree = GeneratedRubyFrontend.parse("call(lambda do\nend)\n")
    assert_equal(AST::Call.new(:call, [AST::BlockCall.new(AST::Call.new(:lambda, []), AST::BlockParameters.new(:none, nil), [])]), tree.statements.first)

    assert_nothing_raised do
      GeneratedRubyFrontend.parse("subscribe(x, handler, lambda do\n  work\nend)\n")
    end
  end

  test "source lexer uses brace blocks after parenthesized calls" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("each(1) { |value| value }\n").each.to_a
    assert_equal("{", tokens.map(&:first)[4])
    assert_nothing_raised { GeneratedRubyFrontend.parse("each(1) { |value| value }\n") }
  end

  test "source lexer uses brace blocks after receiver method calls" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("mutex.synchronize { 1 }\n").each.to_a
    assert_equal("{", tokens.map(&:first)[3])
    assert_nothing_raised { GeneratedRubyFrontend.parse("mutex.synchronize { 1 }\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("mutex.synchronize {\n  first\n  second\n}\n") }
  end

  test "source lexer uses brace blocks after calls inside arguments" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("outer(1, inner { 2 })\n").each.to_a
    assert_equal("{", tokens.map(&:first)[5])
    assert_nothing_raised { GeneratedRubyFrontend.parse("outer(1, inner { 2 })\n") }
  end

  test "source lexer chains methods after assignment brace blocks" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("value = call { 1 }.dup\n").each.to_a
    assert_equal("{", tokens.map(&:first)[3])
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = call { 1 }.dup\n") }
  end

  test "source lexer uses regular brace blocks inside call arguments" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("outer(call { 1 })\n").each.to_a
    assert_equal("{", tokens.map(&:first)[3])
    assert_nothing_raised { GeneratedRubyFrontend.parse("outer(call { 1 })\n") }
  end

  test "source lexer starts one-line method bodies with array literals" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("def values() [1] end\n").each.to_a
    assert_equal(:tLBRACK, tokens.map(&:first)[4])
    assert_nothing_raised { GeneratedRubyFrontend.parse("def values() [1] end\n") }
  end

  test "source lexer uses regular brace blocks after ternary branches" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("touch ? callback { 1 } : fallback\n").each.to_a
    assert_equal("{", tokens.map(&:first)[3])
    assert_nothing_raised { GeneratedRubyFrontend.parse("touch ? callback { 1 } : fallback\n") }
  end

  test "source lexer preserves newlines inside command blocks" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("app = lambda { |env|\n  req = Request.new(env)\n  res = response(req)\n}\n")
    end
  end

  test "source lexer recognizes lambda bodies after lambda arguments" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("->(value) { value }\n").each.to_a
    assert_includes(tokens.map(&:first), :tLAMBEG)
    assert_nothing_raised { GeneratedRubyFrontend.parse("->(value) { value }\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("-> {\n  first\n  second\n}\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("f(&lambda { |value| value })\n") }
  end

  test "source lexer ignores newlines after logical operators" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("left &&\nright\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left ||\nright\n") }
  end

  test "source lexer recognizes modifiers after argumentless control keywords" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("return unless value\n").each.to_a
    assert_equal(:modifier_unless, tokens[1].first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("def stop\n  return unless value\nend\n") }
  end

  test "source lexer recognizes modifiers after block endings" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("foo do\nend unless value\n").each.to_a
    assert_equal(:modifier_unless, tokens[3].first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("foo do\nend unless value\n") }
  end

  test "source lexer accepts escaped newlines between expressions" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("\"left\" \\\n\"right\"\n").each.to_a
    assert_equal([:tSTRING_BEG, :tSTRING_CONTENT, :tSTRING_END, :tSTRING_BEG], tokens.map(&:first)[0, 4])
    assert_nothing_raised { GeneratedRubyFrontend.parse("\"left\" \\\n\"right\"\n") }
  end

  test "source lexer continues method chains after newlines" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value\n  .first\n  .to_s\n") }
  end

  test "source lexer ignores newlines before block parameters" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("call {\n  |value| value\n}\n") }
  end

  test "source lexer continues keyword arguments after label newlines" do
    assert_nothing_raised do
      GeneratedRubyFrontend.parse("parse(file, context:\n  build_context)\n")
    end
  end

  test "source lexer recognizes string hash labels" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("{ \"key\": value }\n") }
  end

  test "source lexer recognizes unary operator symbols" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias :-@ :deduplicate\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias_method :push, :<<\nalias_method :append, :<<\n") }
  end

  test "source lexer recognizes operator method names and top-level constants" do
    assert_equal(AST::Def.new(:[], :x, [AST::LocalRead.new(:x)]),
      GeneratedRubyFrontend.parse("def [](x); x; end").statements.first)
    assert_nothing_raised { GeneratedRubyFrontend.parse("def /(other); other; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("def &(other); other; end") }
    assert_equal(AST::AbsoluteConstant.new(:Foo), GeneratedRubyFrontend.parse("::Foo").statements.first)
  end

  test "source lexer preserves alias boundaries and symbol statement endings" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("alias foo= bar").each.to_a
    assert_equal([:keyword_alias, :tFID, :tIDENTIFIER, 0], tokens.map(&:first))
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias foo= bar") }

    source = "alias_method :eql?, :==\ndef hash; 1; end"
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(source).each.to_a
    assert_include(tokens.map(&:first), "\n")
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }

    assert_nothing_raised { GeneratedRubyFrontend.parse("undef_method :==, :!, :!=\ndef hash; 1; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias [] get") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias []= get") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias :eql? :==\n\ndef hash; 1; end") }
  end

  test "source lexer allows keyword-shaped receiver setters" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("node.case = value").each.to_a
    assert_equal([:tIDENTIFIER, ".", :tIDENTIFIER, "=", :tIDENTIFIER, 0], tokens.map(&:first))
    assert_nothing_raised { GeneratedRubyFrontend.parse("node.case = value") }
  end

  test "source lexer accepts symbols after predicate-like identifiers" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias :merge! :update\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("alias :default_options= :default\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("block_given? ? yield : @default_render.call\n") }
  end

  test "source lexer accepts interpolated symbols" do
    assert_nothing_raised { GeneratedRubyFrontend.parse(':"#{name}_settings"') }
    assert_nothing_raised { GeneratedRubyFrontend.parse("super(:/, left, right)") }
  end

  test "source lexer scans slashes inside regexp interpolation" do
    source = '/#{value.sub(/x/, "")}/'
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(source).each.to_a
    assert_equal([:tREGEXP_BEG, :tSTRING_DBEG, :tIDENTIFIER, ".", :tIDENTIFIER,
      "(", :tREGEXP_BEG, :tSTRING_CONTENT, :tREGEXP_END, ",", :tSTRING_BEG,
      :tSTRING_CONTENT, :tSTRING_END, ")", :tSTRING_DEND, :tREGEXP_END, 0], tokens.map(&:first))
    assert_kind_of(AST::RegexpLiteral, GeneratedRubyFrontend.parse(source).statements.first)
  end

  test "source lexer accepts ampersand operator symbols" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("items.reduce(:&)\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("delegate :[], :[]=, to: :paths\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left &\n  right\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left |\n  right\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left ^\n  right\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("foo *args\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("foo **options\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("first..\n  last\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left and\n  right\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left or\n  right\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("left ==\n  right\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("not\n  value\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("fn = ->\n  { 1 }\n") }
  end

  test "source lexer recognizes bitwise assignment operators" do
    %w[|= &= ^=].each do |operator|
      assert_nothing_raised { GeneratedRubyFrontend.parse("value #{operator} other\n") }
    end
  end

  test "source lexer recognizes class variables" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("@@templates = {}\n@@templates\n") }
  end

  test "source lexer recognizes punctuation global variables" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("-$`\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("$&\n") }
  end

  test "source lexer parses parenthesized yield arguments" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def each\n  yield(value, other)\nend\n") }
  end

  test "source lexer distinguishes modulo from percent literals" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = (left + right) % 3\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = %q(text)\n") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = %r{pattern}i\n") }
  end

  test "source lexer accepts percent literals as command arguments" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def f; assert_match %r{a}, value; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("def f; assert_equal %w[a b], value; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("test do; assert_equal %w[a b], value; end") }
  end

  test "source lexer keeps expression-ending keywords and globals together" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("test do; f __LINE__ + 1; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("module M; def f; yield if true; end; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("class C; def f; super if true; end; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("$?.exitstatus") }
  end

  test "source lexer distinguishes command argument delimiters and blocks" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("f ::Time, value") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("def f; assert_equal (count * 2) - 1, total; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = { xml: lambda { 1 } }") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("f(:x, proc { 1 })") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("f :x, lambda { 1 }") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("-> arg do; arg; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("test do; f only: A::B do; 1; end; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("f at: 30.days.from_now do; 1; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("travel_to Time.now + 3.seconds do; 1; end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("value = left || proc { 1 }") }
  end

  test "source lexer keeps an outer do block after a proc command raises" do
    source = 'selector.stub(:register, proc { handshake_written.wait(5); raise ArgumentError, "mode not supported" }) do; end'
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(source).each.to_a

    assert_equal :keyword_do, tokens.fetch(-4).first
    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end

  test "source lexer uses block do after nested command arguments" do
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new("travel_to Time.new(1) do; 1; end").each.to_a
    assert_includes(tokens.map(&:first), :keyword_do_block)
    assert_nothing_raised { GeneratedRubyFrontend.parse("travel_to Time.new(1) do; 1; end") }
  end

  test "source lexer binds command blocks outside receiver and binary arguments" do
    ["travel_to Time.now + 3.seconds do; 1; end", "f foo.bar do; 1; end",
      "f foo + bar do; 1; end"].each do |source|
      tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(source).each.to_a
      assert_includes(tokens.map(&:first), :keyword_do_block, source)
      tree = GeneratedRubyFrontend.parse(source).statements.first
      assert_kind_of(AST::BlockCall, tree, source)
      assert_equal(:f, tree.call.name) if source.start_with?("f ")
    end
  end

  test "source lexer binds blocks outside string receiver command arguments" do
    source = 'test "description".squish do; value; end'
    tokens = GeneratedRubyFrontend.const_get(:Lexer, false).new(source).each.to_a
    assert_includes(tokens.map(&:first), :keyword_do_block)
    tree = GeneratedRubyFrontend.parse(source).statements.first
    assert_kind_of(AST::BlockCall, tree)
    assert_equal(:test, tree.call.name)
    assert_equal(:squish, tree.call.arguments.first.name)
  end

  test "source lexer accepts blocks after parenthesized receiver calls" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("(1..n).each do; 1; end") }
  end

  test "source lexer binds blocks after comma-separated command arguments" do
    source = "ActiveSupport::Notifications.instrument \"event\", payload do; work; end"
    tree = GeneratedRubyFrontend.parse(source).statements.first
    assert_kind_of(AST::BlockCall, tree)
    assert_equal(:instrument, tree.call.name)
    assert_equal(2, tree.call.arguments.length)
    assert_equal(:payload, tree.call.arguments.last.name)
  end

  test "source lexer accepts lambda argument defaults" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("def [](x, y = nil); end") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("->(x = nil) { x }") }
  end

  test "source lexer ignores pending heredoc newlines in delimiters" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("f({a: <<~A,\nx\nA\nb: 1})") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("f unless\n  predicate") }
    assert_nothing_raised { GeneratedRubyFrontend.parse("f(\nproc { 1 }\n)\n") }
  end

  test "source lexer terminates aliases whose target is an operator" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("class C\n  alias eql? ==\n  def hash\n    1\n  end\nend\n") }
  end

  test "single quoted heredoc keeps interpolation literal" do
    assert_equal(AST::StringLiteral.new("\#{x}\n"),
      GeneratedRubyFrontend.parse("<<'TEXT'\n\#{x}\nTEXT\n").statements.first)
  end

  test "literal bodies keep the characters around escapes, delimiters and line ends" do
    {
      "\"あい\\nう\"" => "あい\nう",
      "\"a # b \#c\"" => "a # b \#c",
      "'a\"あ\\'b'" => "a\"あ'b",
      "\"a\nあ\"" => "a\nあ",
      "%q(a(あ)b)" => "a(あ)b",
      "%Q{a{あ}b}" => "a{あ}b",
      "%q|a(b|" => "a(b",
      "<<A\nあ\\tb\nc # d\nA\n" => "あ\tb\nc # d\n",
    }.each do |source, value|
      string = GeneratedRubyFrontend.parse(source).statements.first.value
      assert_equal(value, string, source)
      assert_equal(value.encoding, string.encoding, source)
    end
  end

  test "errors after multibyte text and literals keep their line and column" do
    {
      "x = \"あb\nc\"; \"d" => /:2:6: unterminated literal/,
      "# あ\n\tあ = 1; \"d" => /:2:12: unterminated literal/,
    }.each do |source, message|
      error = assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse(source) }
      assert_match(message, error.message)
    end
  end

  test "a byte order mark is not part of the source" do
    {
      "\uFEFFa = 1" => "a = 1",
      "\uFEFF__END__\n123" => "",
      "\uFEFF__END__" => "",
      "\uFEFF__END__\r\n123" => "",
      "\uFEFF" => "",
      "\uFEFF=begin\na\n=end\nb" => "b",
      "\uFEFF# coding: euc-jp\n__ENCODING__" => "# coding: euc-jp\n__ENCODING__",
      # `__END__` is an ordinary name unless it is alone on its line.
      "\uFEFF __END__\nz" => " __END__\nz",
      "\uFEFF__END__ x" => "__END__ x",
    }.each do |source, plain|
      assert_equal(GeneratedRubyFrontend.parse(plain), GeneratedRubyFrontend.parse(source), source.inspect)
    end
    assert_empty(GeneratedRubyFrontend.parse("\uFEFF__END__\n123").statements)
  end

  test "a byte order mark after the start of the source belongs to a name" do
    { "\uFEFF\uFEFFa" => :"\uFEFFa", "\n\uFEFFa" => :"\uFEFFa", "a\uFEFF" => :"a\uFEFF" }.each do |source, name|
      assert_equal([AST::BareCall.new(name)], GeneratedRubyFrontend.parse(source).statements, source.inspect)
    end
  end

  test "implicit parameters are errors with an explicit parameter list" do
    [
      "->() { it }", "->() { _1 }", "->() do it end", "->(;x) { it }", "->() { it; it = 1 }",
      "->() { x(it) + _2 }", "->() { \"\#{it}\" }", "->() { it.a { it } }",
      "proc { || it }", "proc { || _1 }", "proc { | | it }", "proc { |;x| it }", "proc do || it end",
      "a.b(1) { || it }", "super { || _1 }",
      "->(x) { it }", "-> x { it }", "->(x) { _2 }", "proc { |x| it }", "proc { |x| _1 }",
      "->(x = 1) { it }", "->(*) { it }", "proc { |x,| it }", "proc { |(x, y)| _1 }", "proc { |k:| it }",
      "proc { |&b| _1 }", "proc { |x| proc { it }; it }",
    ].each { |source| assert_implicit_parameter_error(/with an explicit parameter list/, source) }
  end

  test "implicit it and numbered parameters are errors in the same block" do
    [
      "-> { it + _1 }", "-> { _1 + it }", "proc { it + _1 }", "proc { _1 + it }", "proc do it; _2 end",
      "proc { _1; it; it = 1 }", "proc { x(it); _1 }",
    ].each { |source| assert_implicit_parameter_error(/with `(it|_[12])` in the same block/, source) }
  end

  test "numbered parameters are errors in nested blocks" do
    [
      "proc { _1; proc { _1 } }", "proc { proc { _1 }; _1 }", "-> { _1; -> { _2 } }", "-> { -> { _2 }; _1 }",
      "proc { _1; -> { _1 } }", "-> { proc { _1 }; _1 }", "proc { proc { proc { _1 } }; _1 }",
      "proc { _1; proc { proc { _1 } } }", "proc { proc { |x| proc { _1 } }; _1 }", "proc { _1.a { _1 } }",
    ].each { |source| assert_implicit_parameter_error(/with `_[12]` in an inner block/, source) }
  end

  # The compatibility samples compare the ASTs of valid code. This one starts with
  # a read of the implicit `it`, which the assignment after it does not change.
  test "an assignment to it does not change earlier reads" do
    lambda_node = GeneratedRubyFrontend.parse("-> { it; it = 1; it }").statements.first
    assert_equal([:"<it>"], lambda_node.arguments)
    assert_equal([AST::LocalRead.new(:"<it>"), AST::LocalWrite.new(:it, AST::Literal.new(1)), AST::LocalRead.new(:it)],
      lambda_node.body)
  end

  test "a block-local it is not an implicit parameter" do
    ["proc { |a;it| it }", "proc { |;it| it }", "->(;it) { it }"].each do |source|
      statement = GeneratedRubyFrontend.parse(source).statements.first
      assert_equal([AST::LocalRead.new(:it)], statement.body, source)
    end
  end

  test "implicit parameters are errors in the default values of a parameter list" do
    [
      "->(x = it) { x }", "->(x = _1) { x }", "->(x: it) { x }", "->(x = it; y) { x }", "-> x = it do x end",
      "proc { |x = _1| x }", "proc { |x = it| x }", "proc { |x: _1| x }", "proc { |a, (b, c), x = it, *d| x }",
      "proc { |x = [it.y]| x }", "proc { |x = \"\#{it}\"| x }", "proc { |x = foo(it) { it }| x }",
      "->(x = (it; it = 1)) { x }", "proc { ->(x = it) { x } }",
    ].each { |source| assert_implicit_parameter_error(/with an explicit parameter list/, source) }
  end

  test "default values can read variables, call methods and have blocks with implicit parameters" do
    {
      "it = 1; ->(x = it) { x }" => AST::LocalRead.new(:it), "it = 1; proc { |x = it| x }" => AST::LocalRead.new(:it),
      "proc { |it, x = it| x }" => AST::LocalRead.new(:it),
      "->(x = it()) { x }" => AST::Call.new(:it, []), "proc { |x = it(1)| x }" => AST::Call.new(:it, [AST::Literal.new(1)]),
      "def f(x = it); end" => AST::BareCall.new(:it), "proc { def f(x = _1); end }" => AST::BareCall.new(:_1)
    }.each do |source, value|
      assert_valid(source)
      node = GeneratedRubyFrontend.parse(source).statements.last
      node = node.body.first if source.start_with?("proc { def")
      parameters = node.is_a?(AST::BlockCall) ? node.parameters.value : Array(node.arguments)
      assert_equal(value, parameters.last.value, source)
    end
    [
      "->(x = proc { it }) { x }", "->(x = proc { _1 }) { x }", "proc { |x = -> { it }| x }", "->(x = it { 1 }) { x }",
      "->(x = proc { _1 }) { proc { _1 } }", "proc { |x = def f; it; end| x }", "->(x = (it = 1; it)) { x }",
    ].each { |source| assert_valid(source) }
  end

  test "numbered parameters cannot be assigned or declared" do
    [
      "_1 = 3", "_9 = 3", "proc { _1 = 3 }", "proc { _1; _1 = 2 }", "_1 += 1", "_1 ||= 1", "_1, a = 1, 2", "a, (b, *_1) = 1",
      "for _1 in [] do end", "begin; rescue => _1; end", "1 => _1", "1 in [*_1]", "1 in {_1:}", "1 in {**_1}",
      "/(?<_1>.)/ =~ a",
      "->(_1) { _1 }", "->(*_1) {}", "->(**_1) {}", "->(&_1) {}", "->(_1:) {}", "->(_1 = 1) {}", "->(;_1) {}",
      "proc { |_1| }", "proc { |a, _9| }", "proc { |(a, *_1)| }", "proc { |(a, (_1, b))| }", "proc { |_1: 1| }", "proc { |a; _1| }",
      "def f(_1); end", "def f(*_1) = 1", "def f((_1, a)); end", "def f _1; end", "def self.f(_1:); end",
    ].each { |source| assert_name_error(/\A`_[19]` is reserved for numbered parameters\z/, source) }

    ["_10 = 3; _10", "_0 = 3", "_ = 3", "__1 = 3", "_1a = 3", "->(_10) { _10 }", "proc { |_0| _0 }", "def f(_10); end",
      "a._1 = 3", "a&._1 += 1", "@_1 = 3", "$_1 = 3"].each { |source| assert_valid(source) }
  end

  test "parameter names cannot be repeated" do
    [
      "proc { |x, x| x }", "proc { |x, (x, y)| x }", "proc { |(x, y), x| x }", "proc { |(x, (y, x))| x }", "proc { |(x, *x)| x }",
      "proc { |x, *x| x }", "proc { |*x, x| x }", "proc { |x, x = 1| x }", "proc { |x = 1, x| x }", "proc { |x, x:| x }",
      "proc { |x:, x: 1| x }", "proc { |x, **x| x }", "proc { |x, &x| x }", "proc { |x; x| x }", "proc { |;x, x| x }",
      "x = 1; proc { |x, x| x }", "proc { |y = (x = 1), x| x }",
      "->(x, x) { x }", "->(x; x) { x }", "-> x, x { x }",
      "def f(x, x); end", "def f(x, *x); end", "def f(x:, x: 1); end", "def f((x, y), x); end", "def f x, x; end",
      "def self.f(x, &x); end", "def f(x, x) = 1", "def f(y = (x = 1), x); end",
    ].each { |source| assert_name_error(/\ADuplicated parameter name `x`\z/, source) }

    [
      "proc { |_, _| _ }", "proc { |_10, _10| _10 }", "->(_x, _x; _x) { _x }", "def f(_, _); end",
      "def f(_x, (_x, y), *_x, _x:, **_x, &_x); end",
      "x = 1; proc { |x| x }", "x = 1; proc { |;x| x }", "proc { |x| proc { |x| x } }", "proc { |x| proc { |y; x| x } }",
      "proc { |x = proc { |x| x }| x }", "proc { |x = (x = 1)| x }", "def f(x = x); end", "def f(x) x = 1; x end",
      "x = 1; def f(x); end", "def f(x = def g(x); end); end", "def f(x, ...); g(...); end",
    ].each { |source| assert_valid(source) }
  end

  def assert_valid(source)
    assert_nothing_raised(source) { RubyVMReference.parse(source) }
    assert_nothing_raised(source) { GeneratedRubyFrontend.parse(source) }
  end

  def assert_name_error(message, source)
    assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
    error = assert_raise(GeneratedRubyFrontend::ParseError, source) { GeneratedRubyFrontend.parse(source) }
    assert_match(message, error.message, source)
  end

  def assert_implicit_parameter_error(reason, source)
    assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
    error = assert_raise(GeneratedRubyFrontend::ParseError, source) { GeneratedRubyFrontend.parse(source) }
    assert_match(/\A`(it|_[12])` is not allowed /, error.message, source)
    assert_match(reason, error.message, source)
    assert_equal(:tIDENTIFIER, error.token)
  end

  test "indentation of squiggly heredocs has tab stops" do
    [
      "\ta\n  b\n", "\ta\n        b\n", "    \n   \n", "  a\n\t\n    \n", " \ta\n\t b\n", "       \ta\n   b\n",
      "\t\ta\n         b\n", "    a\n\tb\n", "  a\n \n", "\n  a\n", "a\n  b\n", "  \\ta\n    b\n", "\t\\  a\n  b\n",
      "  a\\\n    b\n", "  a\\\nTXT\n  b\n", "  \v\n    a\n", "\t\#{1}\n   a\n", "  \#{1} a\n\tb \#{2}\n",
      "    a \#{1 +\n 2} b\n  c\n", "    \#{\"x\n y\"}\n    z\n", "  \#{<<~A}\n      x\n    A\n    y\n", ""
    ].each do |body|
      assert_literal("<<~TXT\n#{body}  TXT\n")
      assert_literal("<<~'TXT'\n#{body}  TXT\n") unless body.include?("\\\n") || body.include?("A\n")
    end
    assert_equal("\ta\nb\n", literal_value("<<~TXT\n\ta\n  b\nTXT\n"))
    assert_equal("a\nb\n", literal_value("<<~TXT\n\ta\n        b\nTXT\n"))
    assert_equal("\n\n", literal_value("<<~TXT\n    \n   \nTXT\n"))
  end

  test "a line after a backslash does not end a heredoc" do
    ["<<TXT\na\\\nTXT\n", "<<~TXT\n  a\\\n  TXT\n", "<<-TXT\r\na\\\r\nTXT\r\n"].each do |source|
      assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
      assert_raise(GeneratedRubyFrontend::LexerError, source) { GeneratedRubyFrontend.parse(source) }
      assert_literal("#{source}TXT\n")
    end
    assert_literal("<<'TXT'\na\\\nTXT\n")
  end

  test "CRLF of the source is a newline in literals" do
    ["%q(a\r\nb)", "%Q(a\r\nb)", "'a\r\nb'", "\"a\r\nb\"", "\"a\#{\"b\r\nc\"}\r\n\"", "%q(a\r\nb\\\r\nc)", "'a\\\r\nb'",
      "\"a\\\r\nb\"", "%w(a\r\nb\\\r\nc)", "%W(a\r\nb\\\r\nc)", "/a\r\nb/", "/a\\\r\nb/", "%r(a\r\nb)", ":\"a\r\nb\"",
      "<<TXT\r\na\r\nTXT\r\n", "<<'TXT'\r\na\\\r\nTXT\r\n", "<<~TXT\r\n  a\r\n\tb\r\n  TXT\r\n", "<<~TXT\r\n  \r\n \r\nTXT\r\n",
      "<<~TXT\r\n  a\#{\"b\r\n c\"}\r\nTXT\r\n", "\"a\" \\\r\n\"b\"", "?\\\r\n", "?\\\n"].each { |source| assert_literal(source) }
    assert_equal("a\nb", literal_value("%q(a\r\nb)"))
    assert_equal("a\n", literal_value("<<TXT\r\na\r\nTXT\r\n"))
    assert_equal(GeneratedRubyFrontend.parse("a = 1 + \\\n 2\n"), GeneratedRubyFrontend.parse("a = 1 + \\\r\n 2\r\n"))
  end

  test "other carriage returns are kept" do
    ["\"a\rb\"", "\"a\r\r\nb\"", "\"a\\r\\nb\"", "\"a\\r\r\nb\"", "\"a\\\rb\"", "'a\\r\\n\rb'", "%q(\r)", "/a\rb/",
      "<<TXT\na\rb\r\r\nTXT\n", "<<~'TXT'\n  a\rb\r\r\nTXT\n", "<<TXT\n\\r\\n\nTXT\n"].each { |source| assert_literal(source) }
    assert_equal("\r\n", literal_value("\"\\r\\n\""))
    assert_equal("a\r\n", literal_value("<<TXT\r\na\\r\r\nTXT\r\n"))
  end

  test "Unicode escapes with braces can be empty but have no newline" do
    ["\"\\u{}\"", "\"a\\u{ }b\"", "\"\\u{ 41  42\t43 }\"", "?\\u{}", "<<~TXT\n  \\u{}\nTXT\n"].each { |source| assert_literal(source) }
    ["\"\\u{41\n42}\"", "\"\\u{\n}\"", "\"\\u{\r\n41}\"", "\"\\u{41\"", "\"\\u{,}\""].each { |source| assert_lexer_error(source) }
  end

  test "control and meta escapes are not repeated" do
    ["\\C-\\C-a", "\\c\\ca", "\\C-\\ca", "\\M-\\M-a", "\\M-\\C-\\M-a", "\\C-\\M-\\ca", "\\C-\\u0041", "\\M-\\u{41}", "\\C-\x01", "\\M-\x7F",
      "\\C-\u3042", "\\M-\\\u3042"].each { |escape| assert_lexer_error("\"#{escape}\"") }
    ["\\C-?", "\\C-\\?", "\\c\\?", "\\M-?", "\\M-\\C-?", "\\C-\\M-?", "\\C-\\M-a", "\\C-\\\n", "\\M-\\\r\n", "\\C-\n", "\\C- ", "\\M-\t",
      "\\C-\\x41", "\\M-\\101", "\\C-\\\\"].each { |escape| assert_literal("\"#{escape}\"") }
    assert_equal("\x1F", literal_value("\"\\C-\\?\""))
  end

  test "all white space can be before the end of an indented heredoc" do
    ["\r", "\v", "\f", " \r\t"].each do |space|
      ["<<-", "<<~"].each { |operator| assert_literal("#{operator}TXT\na\n#{space}TXT\n") }
      assert_lexer_error("<<TXT\na\n#{space}TXT\n")
    end
    ["<<-\" A\"\na\n  A\n", "<<-TXT\na\nTXT\r\n"].each { |source| assert_literal(source) }
    assert_lexer_error("<<TXT\na\nTXT\r")
  end

  test "only local variables can be parameters" do
    ["A", "@a", "@@a", "$a"].product(["def f(%s); end", "def f %s; end", "def f(%s = 1); end", "def f((%s, b)); end",
      "def f((*%s)); end", "proc { |%s| }", "proc { |a; %s| }", "proc { |(a, (%s, b))| }", "->(%s) { }", "-> %s { }", "->(a; %s) { }"]).each do |name, code|
      assert_name_error(/\A`#{Regexp.escape(name)}` cannot be a parameter name\z/, format(code, name))
    end
    ["def f(A:); end", "def f(A: 1); end", "def f(a?: 1); end", "proc { |a!:| }"].each do |source|
      assert_name_error(/ cannot be a parameter name\z/, source)
    end
    ["def f(if:); end", "def f(_a: 1); end", "for A in b; end", "for @a, $b in c; end"].each { |source| assert_valid(source) }
  end

  test "regexp options that name an encoding check the pattern" do
    ["/é/e", "/é/s", "/é/en", "/é/ne", "/é/ue", "%r{é}e", "/é\#{1}/s", "/é\#{1}/n", "/\#{1}é/e",
      "# encoding: binary\n/é/ne", "# encoding: binary\n/é/u"].each { |source| assert_lexer_error(source) }
    ["/é/u", "/é/nu", "/é/eu", "/a/en", "/\\xA4\\xA2/e", "/\\xff\#{1}/n", "# encoding: binary\n/é/n",
      "# encoding: binary\n%r{é}n"].each { |source| assert_valid(source) }
  end

  test "a backslash before a character that is not ASCII is dropped from a regexp" do
    ["/\\é/", "%r{\\é}", "/[\\é]+/", "/\\\\é/"].each { |source| assert_literal(source) }
  end

  test "a slash ends a regexp in a character class" do
    ["/[/]/", "/([^/]*)/"].each { |source| assert_name_error(/premature end of char-class/, source) }
    ["/[\\/]/", "%r{[/]}"].each { |source| assert_valid(source) }
  end

  test "a US-ASCII source has other bytes only in ignored text" do
    ["\"é\"", "é = 1", ":é", "%w[é]", "<<A\né\nA", "?é", "/é/", "\"a\#{\"é\"}\""].each do |code|
      assert_lexer_error("# encoding: us-ascii\n#{code}")
    end
    ["# é\n1", "=begin\né\n=end\n1", "1\n__END__\né", "\"\\xff\"", "\"\#{ # é\n1}\""].each do |code|
      assert_valid("# encoding: us-ascii\n#{code}")
    end
  end

  test "an error in a US-ASCII source has the position after ignored lines" do
    source = "# encoding: us-ascii\n=begin\né\n=end\n  \"é\""
    error = assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse(source) }
    assert_equal("(ruby):5:3: invalid multibyte char (US-ASCII)", error.message)
  end

  test "names that start with an upper or title case letter are constants" do
    ["Éx", "ǅx", "Σ", "Ａ"].each do |name|
      ["#{name} = 1; #{name}", "::#{name} = 1", "case 1; in #{name}(1) then 1; end", "x = {#{name}:}", "class #{name}; end",
        "self::#{name} ||= 1", "/(?<#{name}>x)/ =~ y; #{name}"].each do |source|
        assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
      end
      ["def f(#{name}); end", "def f(#{name}:); end", "proc { |#{name}| }"].each do |source|
        assert_name_error(/ cannot be a parameter name\z/, source)
      end
      assert_rejected("def f; #{name} = 1; end")
    end
    ["é = 1; é", "あ = 1; あ -1", "/(?<あ>x)/ =~ y; あ", "# encoding: binary\nÉ = 1; É"].each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  # The sources are given to the parser as they are, without interpolating them.
  INTERPOLATED = [
    # Assignments of every kind are known to what follows them.
    "a = 1; a -1", "a += 1; a -1", "a ||= 1; a -1", "a, b = 1; b -1", "a = b = 1; b -1", "1 => a; a -1", "for a in b do a -1 end",
    "begin; rescue => a; a -1; end", "a = 1; a [1]", "a = 1; a *b", "a = 1; a /2", "a = 1; a %(b)", "a = 1; a ? 1 : 2",
    # Parameters and scopes.
    "f { |a| a -1 }", "f { |a| a /2 }", "f { |a| }; a -1", "->(a) { a -1 }", "->(a) {}; a -1", "-> a { a *b }",
    "def m(a) = a -1", "def m(a); a -1; end", "a = 1; def m; a -1; end", "a = 1; f { a -1 }", "f { a = 1 }; a -1",
    "class A; a = 1; end; a -1", "f { it -1 }", "f { _1 -1 }",
    # Named captures of a static regexp that is the left side of `=~`.
    "/(?<あ>x)/ =~ y; あ -1", "/(?<é>x)/ =~ y; é -1", "%r{(?<foo>x)} =~ y; foo -1", "/(?'foo'x)/ =~ y; foo -1",
    "/(?<foo>x)/; foo -1", "/(?<foo>x)/ === y; foo -1", "y =~ /(?<foo>x)/; foo -1", "x + /(?<foo>x)/ =~ y; foo -1",
    "/(?<foo>x)\#{z}/ =~ y; foo -1", "/(?<foo>x)/ =~ f(foo -1)", "/(?<foo>x)/ =~ y && foo -1",
    "foo -1 if /(?<foo>x)/ =~ y", "f { /(?<foo>x)/ =~ y }; foo -1", "f { |z| /(?<foo>x)/ =~ y; foo -1 }",
    "def m; /(?<foo>x)/ =~ y; end; foo -1", "class A; %r{(?<foo>x)} =~ y; end; foo -1"
  ].freeze

  test "an interpolation knows the local variables that the parser knows" do
    INTERPOLATED.each do |code|
      [%("\#{#{code}}"), %(:"\#{#{code}}"), %(`\#{#{code}}`), %(/\#{#{code}}/), %(%Q{a\#{#{code}}b}), %(%W[a\#{#{code}}b c]),
        %(%r{\#{#{code}}}), %({"\#{#{code}}": 1}), "<<A\n\#{#{code}}\nA\n", "<<~A\n  a\#{#{code}}\n b\nA\n",
        %("\#{"\#{#{code}}"}"), %("\#{f { "\#{#{code}}" }}")].each { |source| assert_same_tree(source) }
    end
  end

  test "code after an interpolation knows the local variables that it assigns" do
    ["a = 1", "a += 1", "/(?<a>x)/ =~ y", "f { a = 1 }", '"#{a = 1}"'].each do |code|
      [%("\#{#{code}}\#{a -1}"), %("\#{#{code}}"; a -1), %(f "\#{#{code}}", (a -1)), %(%W[\#{#{code}} \#{a -1}]),
        "<<A\n\#{#{code}}\n\#{a -1}\nA\na -1\n", "<<A + (a -1)\n\#{#{code}}\nA\n", "f(<<A, <<~B)\n\#{#{code}}\nA\n  \#{a -1}\nB\n",
        %(/\#{#{code}}\#{a -1}/), %("x" "\#{#{code}}" "\#{a -1}")].each { |source| assert_same_tree(source) }
    end
  end

  # Ruby also knows these only at the end of the literal.
  test "the end of a literal applies to the text before its interpolations" do
    ["<<~A\n  \#{x}\n b\nA\n", "<<~A\n    a\#{x} b\n  \#{x}c\nA\n", "<<~A\n  \#{x}\n  \#{x}\nA\n", "<<~A\n  \#{x}\#@y\n\n b\nA\n",
      "<<~A\n\t\#{x}\n    b\nA\n", "<<~A\n  a\\\n  \#{x}\n b\nA\n", "<<~A\n  \#{<<~B}\n    c\n   \#{x}\n  B\n a\nA\n", "<<~`A`\n  \#{x}\n  b\nA\n",
      "/a\#{x}b/n", "/a\#{x}b/e", "/é\#{x}/u", "# encoding: binary\n/é\#{x}é/n", "{\"a\#{x}\": 1}", "x ? \"a\#{x}\": 1"].each { |source| assert_same_tree(source) }
    ["/é\#{x}/n", "/\#{x}é/e", "/a\#{x}/z", "\"\#{x", "\"\#{x}", "<<A\n\#{x\nA\n", "<<A\n\#{x}\n", "%w[a", "%Q{\#{x}", "/\#{x}"].each do |source|
      assert_raise(GeneratedRubyFrontend::LexerError, source) { GeneratedRubyFrontend.parse(source) }
    end
  end

  def assert_same_tree(source)
    assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
  end

  test "named captures of a match in an interpolation are local variables" do
    [
      %q("#{/(?<あ>x)/ =~ y; あ -1}"), %q("#{/(?<é>x)/ =~ y; é -1}"), %q("#{%r{(?<foo>x)} =~ y; foo -1}"),
      %q("#{/(?'foo'x)/ =~ y; foo -1}"), %q("#{%r[(?<foo>x)] =~ y; foo -1}"), %q("#{/(?<é>x)/u =~ y; é -1}"),
      %q("#{/(?<foo>x)/o =~ y; foo -1}"), %q("#{/(?x) (?<foo>x)/ =~ y; foo -1}"),
      "# encoding: binary\n\"\#{/(?<é>x)/ =~ y; é -1}\"",
      %q("#{/(?<a>x)(?<b>y)/ =~ z; a -1; b -1}"), %q("#{x && /(?<foo>x)/ =~ y; foo -1}"),
      %q("#{z = /(?<foo>x)/ =~ y; foo -1}"), %q("#{not /(?<foo>x)/ =~ y; foo -1}"), %q("#{f /(?<foo>x)/ =~ y; foo -1}"),
      %q("#{f(1, /(?<foo>x)/ =~ y, foo -1)}"), %q("#{[/(?<foo>x)/ =~ y, foo -1]}"), %q("#{(/(?<foo>x)/ =~ y); foo -1}"),
      %q("#{x { |a| /(?<foo>x)/ =~ y; foo -1 }}"), %q("#{x do |a, b = 1| /(?<foo>x)/ =~ y; foo -1 end}"),
      %q("#{/(?<foo>x)/ =~ y && foo -1}"), %q("#{/(?<foo>x)/ =~ y ? foo -1 : 0}"), %q("#{1 ? /(?<foo>x)/ =~ y : foo -1}"),
      %q("#{if /(?<foo>x)/ =~ y then foo -1 end}"), %q("#{case /(?<foo>x)/ =~ y when foo -1 then 1 end}"),
      %q("#{while /(?<foo>x)/ =~ y do foo -1 end}"), %q("#{foo -1 if /(?<foo>x)/ =~ y}"),
      %q("#{for a in /(?<foo>x)/ =~ y do foo -1 end}"), %q("#{begin; f; rescue /(?<foo>x)/ =~ y; foo -1; end}"),
      %q("#{def m() /(?<foo>x)/ =~ y; foo -1; end}"), %q("#{def self.m(a) /(?<foo>x)/ =~ y; foo -1; end}"),
      %q("#{class C < /(?<foo>x)/ =~ y; end; foo -1}"), %q("#{class A::C < /(?<foo>x)/ =~ y; end; foo -1}"),
      %q("#{class << /(?<foo>x)/ =~ y && foo -1; end}"), %q("#{class C; a < /(?<foo>x)/ =~ y; foo -1; end}"),
      %q("#{x { |a = proc { |b| b }| /(?<foo>x)/ =~ y; foo -1 }}"),
      %q("#{x do |a = proc { || 1 }| /(?<foo>x)/ =~ y; foo -1 end}"),
      # A match in a later string is not one of an earlier literal.
      %q("#{%r{(?<foo>x)}; "#{/bar/ =~ y}"; foo -1}"), %q("#{/(?<foo>x)/; %W[#{/bar/ =~ y}]; foo -1}"),
      %q("#{f /(?<foo>x)/ =~ y do foo -1 end}"), %q("#{a.f 1, /(?<foo>x)/ =~ y.z do |b| foo -1 end}"),
      %q("#{/(?<foo>x)/ =~ a.map do foo -1 end}"), %q("#{/(?<foo>x)/ =~ (g x do foo -1 end)}"),
      %q("#{/(?<foo>x)/ =~ y rescue foo -1}"), "\"\#{/(?<foo>x)/ =~\n# c\ny\nfoo -1}\"",
      # The names are assigned after the right side.
      %q("#{/(?<foo>x)/ =~ f(foo -1)}"), %q("#{/(?<foo>x)/ =~ f(y) + (foo -1)}"), %q("#{/(?<foo>x)/ =~ "#{foo -1}"}"),
      %q("#{/(?<foo>x)/ =~ (/(?<bar>y)/ =~ z; bar -1); foo -1; bar -1}"),
      # Other interpolations of the literal see the names.
      %q("#{/(?<foo>x)/ =~ y}#{foo -1}"), %q(%W[#{/(?<foo>x)/ =~ y} #{foo -1}]), "<<A\n\#{/(?<foo>x)/ =~ y}\n\#{foo -1}\nA\n",
      %q("#{"#{/(?<foo>x)/ =~ y; foo -1}"}"), %q(:"#{/(?<foo>x)/ =~ y; foo -1}"),
      # Only a static literal that is the whole left side of `=~` assigns them.
      %q("#{/(?<foo>x)/; foo -1}"), %q("#{/(?<foo>x)/ === y; foo -1}"), %q("#{y =~ /(?<foo>x)/; foo -1}"),
      %q("#{x + /(?<foo>x)/ =~ y; foo -1}"), %q("#{a | /(?<foo>x)/ =~ y; foo -1}"), %q("#{a << /(?<foo>x)/ =~ y; foo -1}"),
      %q("#{a > /(?<foo>x)/ =~ y; foo -1}"), %q("#{-/(?<foo>x)/ =~ y; foo -1}"), %q("#{/(?<foo>x)/.source =~ y; foo -1}"),
      %q("#{/(?<foo>x)#{1}/ =~ y; foo -1}"), %q("#{/(?<foo>x)#{}/ =~ y; foo -1}"),
      %q("#{/[(?<foo>x)]/ =~ y; foo -1}"), "\"\#{/\\(?<foo>x/ =~ y; foo -1}\"", %q("#{/(?<Foo>x)/ =~ y; Foo -1}")
    ].each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  test "a regexp in parentheses assigns no name" do
    r = "/(?<foo>x)/"
    ["(#{r}) =~ y", "((#{r})) =~ y", "(#{r};) =~ y", "(1; #{r}) =~ y", "begin #{r} end =~ y", "(begin #{r} end) =~ y", "f (#{r}) =~ y", "(#{r} =~ y)"].each do |match|
      names = RubyVM::AbstractSyntaxTree.parse(match).children.first
      tree = GeneratedRubyFrontend.parse("#{match}; foo -1")
      assert_instance_of(names.include?(:foo) ? AST::Binary : AST::Call, tree.statements.last, match)
    end
  end

  # RubyVM's tree of these has no captures, unlike the normalized tree of Arpaka,
  # so only the reading of the name is checked.
  test "a match of a regexp that only contains a named group assigns no name" do
    sources = [%q("#{(/(?<foo>x)/) =~ y; foo -1}"), %q("#{/(?<foo>x)#{"y"}/ =~ y; foo -1}"), %q("#{/# (?<foo>x)/x =~ y; foo -1}")]
    sources.each do |source|
      assert_valid(source)
      part = GeneratedRubyFrontend.parse(source).statements.first.parts.first
      assert_instance_of(AST::Call, part.last, source)
    end
  end

  test "identifiers that are not ASCII are read without warnings" do
    extend CapturedWarnings
    sources = ["あ -1", "é -1", "a.é -1", "_1 -1", "_9 -1", "_10 -1", "_1é -1", "# encoding: binary\né -1"]
    trees, errors = capture_warnings do
      sources.map { |source| RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source) }
    end
    assert_equal("", errors)
    assert_equal(sources.map { |source| RubyVMCompatibility.rubyvm(source) }, trees)
  end

  test "class and module names are constants" do
    ["class foo; end", "module foo; end", "class A::foo; end", "class ::é; end", "module あ; end"].each do |source|
      assert_name_error(%r{\Aclass/module name must be CONSTANT\z}, source)
    end
  end

  test "numbered parameter names are variables outside blocks too" do
    ["_1 -1", "_1 [0]", "_1 /2", "a._1 -1"].each do |source|
      assert_equal(RubyVMCompatibility.rubyvm(source), RubyVMCompatibility.arpaka(GeneratedRubyFrontend, source), source)
    end
  end

  test "operators after a dot are one token" do
    ["a.|| b", "a&.&&(1)", "a::||(1)"].each { |source| assert_rejected(source) }
    ["x.*?a", "x.+ ?a, 1", "x.<<?a", "x.a ?a", "a.-> b", "# encoding: binary\né - 1"].each { |source| assert_valid(source) }
  end

  def assert_rejected(source)
    assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
    assert_raise(GeneratedRubyFrontend::ParseError, source) { GeneratedRubyFrontend.parse(source) }
  end

  def assert_lexer_error(source)
    assert_raise(SyntaxError, source.dump) { RubyVMReference.parse(source) }
    assert_raise(GeneratedRubyFrontend::LexerError, source.dump) { GeneratedRubyFrontend.parse(source) }
  end

  FORWARDED = ["f(...)", "f(1, ...)", "super(...)", "x&.f(...)", "f(*)", "f(1, *)", "[*]", "a[*]", "yield(*)", "f(**)",
    "{**}", "f(k: 1, **)", "f(&)", "x.f(&)", "f(*, **, &)", "\"\#{f(*)}\"", "f(...) { }", "f(&) { }"].freeze
  FORWARDING_PARAMETERS = ["", "*", "**", "&", "...", "*a", "**kw", "&b", "*, **, &", "a, b = 1, ..."].freeze
  FORWARDING_SCOPES = ["%s", "proc { %s }", "->(x) { %s }", "proc { |*| %s }", "->(**) { %s }", "proc { |&| proc { %s } }",
    "proc { |*a| %s }", "def g; %s; end", "class << self; %s; end", "def g(*, **, &); %s; end"].freeze

  def self.forwarding_sources
    calls = FORWARDED.product(FORWARDING_SCOPES).map { |call, scope| format(scope, call) }
    calls + FORWARDING_PARAMETERS.product(calls).map { |parameters, call| "def m(#{parameters}); #{call}; end" }
  end

  test "arguments are forwarded only from parameters of the method" do
    valid, invalid = self.class.forwarding_sources.partition { |source| valid_ruby?(source) }
    assert_operator(valid.length, :>, 100)
    assert_empty(valid.reject { |source| accepted?(source) })
    assert_empty(invalid.select { |source| accepted?(source) })
  end

  VALUELESS = ["return", "return 1", "return *a", "(1; return)", "(a; b)", "()", "(return if a)",
    "(if a; return; else; return; end)", "(if a; return; else; 1; end)", "(unless a; return; else; return; end)",
    "(a ? return : return)", "(a and return)", "(return rescue 1)", "(return rescue return)", "(1 => c)", "(1 in c)",
    "begin; return; end", "begin; return; ensure; 1; end", "begin; 1; ensure; return; end",
    "begin; return; rescue; return; end", "begin; return; rescue; 1; end", "(case a; when 1; return; end)",
    "(case a; in 1; return; else; 1; end)"].freeze
  VALUE_USES = ["%s", "z = %s", "z += %s", "z, y = %s", "z = *%s", "f(%s)", "f %s", "f(*%s)", "f(a: %s)",
    "[%s]", "%s + 1", "1 + %s", "-%s", "!%s", "not %s", "%s.foo", "%s[0]", "%s && 1", "1 && %s", "1 or %s", "%s or 1",
    "1 if %s", "while %s; end", "case %s; when 1; end", "%s ? 1 : 2", "1 ? %s : 2", "return %s", "yield(%s)", "%s..1",
    "(1..%s)", "%s in c", "%s => c", "1 in ^(%s)", "for i in %s; end", "class << %s; end", "z = %s rescue 1",
    "z = 1 rescue %s", "x { %s }", "\"\#{%s}\"", "def g(a = %s); end"].freeze

  test "expressions without a value are rejected where Ruby needs one" do
    sources = VALUE_USES.product(VALUELESS).map { |use, value| "def m; #{format(use, value)}; end" }
    valid, invalid = sources.partition { |source| valid_ruby?(source) }
    assert_operator(valid.length, :>, 100)
    assert_operator(invalid.length, :>, 100)
    assert_empty(valid.reject { |source| accepted?(source) })
    assert_empty(invalid.select { |source| accepted?(source) })
    assert_name_error(/\Avoid value expression\z/, "def m(*); z = return *; end")
  end

  # Ruby 4.0 accepts the first four and rejects the last.
  test "expressions without a value are found as in Ruby 4.1" do
    ["(return; 1)", "(case a; when 1; return; else; return; end)", "(case a; in 1; return; else; return; end)",
      "begin; 1; rescue; return; else; return; end"].each do |value|
      error = assert_raise(GeneratedRubyFrontend::ParseError, value) { GeneratedRubyFrontend.parse("def m; z = #{value}; end") }
      assert_equal("void value expression", error.message)
    end
    assert_nothing_raised { GeneratedRubyFrontend.parse("def m; z = begin; return; rescue; 1; else; return; end; end") }
  end

  test "yield, return, break and next take no block argument" do
    ["yield(&b)", "yield &b", "yield(1, &b)", "yield(*a, k: 1, &b)", "return &b", "return 1, &b"].each do |call|
      assert_name_error(/\Aa block argument is not allowed here\z/, "def m; #{call}; end")
    end
    ["break &b", "next &b"].each do |call|
      assert_name_error(/\Aa block argument is not allowed here\z/, "while a; #{call}; end")
    end
    ["yield(1)", "yield(f(&b))", "yield f(&b)", "yield f &b", "return f(&b)", "yield [f(&b)]"].each do |call|
      assert_nothing_raised(call) { GeneratedRubyFrontend.parse("def m; #{call}; end") }
    end
  end

  test "only local variables and implicit parameters are pinned by name" do
    sources = ["%s", "x = _a = 1; %s", "proc { %s }", "proc { it; %s }", "proc { _1; %s }", "proc { |x| %s }",
      "def m(x); %s; end", "x = 1; def m; %s; end", "proc { _1; proc { %s } }"].product(
        ["1 => ^x", "1 in ^x", "1 in ^it", "1 in ^_1", "1 in ^_a", "1 in ^@x", "1 in ^(x)", "1 in [x, ^x]",
          "case 1; in {a: ^x}; end"]
      ).map { |scope, code| format(scope, code) }
    valid, invalid = sources.partition { |source| valid_ruby?(source) }
    assert_operator(invalid.length, :>, 10)
    assert_empty(valid.reject { |source| accepted?(source) })
    assert_empty(invalid.select { |source| accepted?(source) })
    assert_name_error(/\A`x` is not a local variable\z/, "1 => ^x")
  end

  test "invalid static regexps are syntax errors with a reason and a position" do
    {
      "/(/" => ["1:0", 0, 3], "/a{2,1}/" => ["1:0", 0, 8], "%r{(}i" => ["1:0", 0, 6], "/\\xff/" => ["1:0", 0, 6],
      "a = 1\nb = [2, /(/]" => ["2:8", 14, 17], "foo(/a/, /a{2,1}/i)" => ["1:9", 9, 18], "%r{a\n(}" => ["1:0", 0, 7],
      "\"\#{/(/}\"" => ["1:3", 3, 6], "/(/ =~ a" => ["1:0", 0, 3]
    }.each do |source, (position, start_offset, end_offset)|
      reason = assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }.message
      error = assert_raise(GeneratedRubyFrontend::ParseError, source) do
        GeneratedRubyFrontend.parse(source, filename: "a.rb")
      end
      assert_match(/\Aa\.rb:#{position}: (end pattern with|upper is smaller|invalid multibyte)/, error.message, source)
      assert_include(reason, error.message[/(?:end|upper|invalid) .*?(?=:)/], source)
      assert_nil(error.state)
      assert_nil(error.location)

      located = assert_raise(GeneratedRubyFrontend::ParseError, source) do
        GeneratedRubyFrontend.parse_with_locations(source, filename: "a.rb")
      end
      assert_equal(error.message, located.message)
      assert_equal([start_offset, end_offset], [located.location.start_offset, located.location.end_offset], source)
    end
    # Ruby compiles these when they are evaluated.
    ["/\#{a}(/", "/(\#{a}/", "/a{1,2}/"].each do |source|
      assert_nothing_raised(source) { GeneratedRubyFrontend.parse(source) }
    end
  end

  test "unknown regexp options are rejected" do
    {
      "/a/z" => "1:3: unknown regexp option - z", "/a/iz" => "1:4: unknown regexp option - z",
      "%r(a)xyz" => "1:6: unknown regexp options - yz", "/a/I" => "1:3: unknown regexp option - I",
      "b\n/\#{a}/mq" => "2:7: unknown regexp option - q"
    }.each do |source, message|
      assert_raise(SyntaxError, source) { RubyVMReference.parse(source) }
      error = assert_raise(GeneratedRubyFrontend::LexerError, source) { GeneratedRubyFrontend.parse(source, filename: "a.rb") }
      assert_equal("a.rb:#{message}", error.message)
    end
    options = {"imx" => 7, "o" => 0, "n" => 32, "u" => 16, "e" => 16, "s" => 16, "iimmxx" => 7, "" => 0}
    options.to_a.product(["/a/", "%r{a}"]) do |(names, value), literal|
      regexp = GeneratedRubyFrontend.parse(literal + names).statements.first
      assert_equal([value, names.include?("o")], [regexp.options, regexp.once], literal + names)
    end
    assert_nothing_raised { GeneratedRubyFrontend.parse("/a/ if b; /a/.c") }
  end

  PATTERNS = ["a", "_a", "[a, a]", "[_a, _a]", "[a, *a]", "[*, a, *a]", "[a, [b, {c: a}]]", "[a, b, *c, d]",
    "{a:, a:}", "{_a:, _a:}", "{a: 1, a: 2}", "{a: 1, \"a\": 2}", "{a: b, b:}", "{a: {a: 1}, b: {a: 2}}", "{a:, **b}",
    "{A:}", "{a?:}", "{\"a b\":}", "{\"a\":}", "{あ:}", "{É:}", "{\"\u0661\":}", "{\"\uFF11\":}", "{\"\u01C5\":}", "{\"1\":}", "{nil:}", "{\"\#{x}\": 1}", "{\"\#{x}\":}",
    "X(a, a)", "X[a:, b: a]", "1 => a", "[1 => a, a]", "1 | 2 => a", "a | 1", "1 | a", "_a | _b", "[a] | 1", "[*a] | 1",
    "[*, a, *] | 1", "{a:} | 1", "{a: 1 | b}", "{**_a} | 1", "X(a) | 1", "X(1) | X(_) | nil", "(1 => a) | 2",
    "[1 | 2, a]", "[_a, 1 | 2]", "1 | [2 | 3, a]", "{a: 1 | 2, b:}", "[a, ^(1 in a)]", "^(x) | 1",
    "[a, ^(1 in b), b]", "[a, -> { 1 in 2 | 3 }]", "^(case 2; in a; a; end) | 2"].freeze

  test "variables and keys in patterns are checked" do
    sources = ["1 => %s", "1 in %s", "case 1; in %s; end", "case 1; in %s if a; end", "case 1; in a; in %s; end",
      "a = 1; 1 => %s"].product(PATTERNS).map { |use, pattern| format(use, pattern) } +
      ["case 1; in a, a; end", "case 1; in a:, a:; end", "case 1; in a, *b, c if (1 in a); end",
        "case 1; in a if (1 in 2 | 3); end", "1 in a and 1 in a", "a = 1; case 1; in [a, ^a]; end",
        "a = 1; case 1; in ^a | 1; end"]
    valid, invalid = sources.partition { |source| valid_ruby?(source) }
    assert_operator(valid.length, :>, 100)
    assert_operator(invalid.length, :>, 100)
    assert_empty(valid.reject { |source| accepted?(source) })
    assert_empty(invalid.select { |source| accepted?(source) })
    {
      "1 => [a, a]" => "`a` is assigned twice in a pattern", "1 => {a: 1, a: 2}" => "`a` is a repeated key of a pattern",
      "1 => {A:}" => "`A` is not a valid name of a local variable",
      "1 => {\"\#{x}\":}" => "a key of a pattern cannot be interpolated",
      "case 1; in 1 | b; end" => "`b` is assigned in an alternative pattern"
    }.each { |source, message| assert_name_error(/\A#{Regexp.escape(message)}\z/, source) }
  end

  test "keys of patterns are checked in the encoding of the source" do
    keys = %w[é É あ Ａ × ١ ǅ].map { |name| "{\"#{name}\":}" }
    labels = ["{あ:}", "{É:}", "{Ａ:}", "{\"あ\":, あ: 1}", "[é, é]"]
    sources = %w[utf-8 binary].product(keys + labels).map { |encoding, pattern| "# encoding: #{encoding}\n1 => #{pattern}" }
    valid, invalid = sources.partition { |source| valid_ruby?(source) }
    assert_operator(valid.length, :>, 5)
    assert_operator(invalid.length, :>, 5)
    assert_empty(valid.reject { |source| accepted?(source) })
    assert_empty(invalid.select { |source| accepted?(source) })
  end

  # Ruby 4.1 decides the opposite for both.
  test "variables in patterns are checked as in Ruby 4.0" do
    error = assert_raise(GeneratedRubyFrontend::ParseError) { GeneratedRubyFrontend.parse("case 1; in [a, 1 | 2]; end") }
    assert_equal("an alternative pattern is not allowed after an assignment to a variable", error.message)
    assert_nothing_raised { GeneratedRubyFrontend.parse("1 => {a:, **a}") }
  end

  # The parser of Ruby accepts it, but its compiler does not.
  test "keyword rest variables in alternative patterns are rejected" do
    source = "case 1; in {**a} | 1; end"
    assert_raise(SyntaxError) { RubyVM::InstructionSequence.compile_parsey(source) }
    error = assert_raise(GeneratedRubyFrontend::ParseError) { GeneratedRubyFrontend.parse(source) }
    assert_equal("`a` is assigned in an alternative pattern", error.message)
  end

  test "errors in patterns have the location of the variable or key" do
    {"1 => [a, *a]" => [10, 11], "1 => {a: 1, a: 2}" => [12, 14], "1 in [[b], a] | 2" => [7, 8]}.each do |source, range|
      error = assert_raise(GeneratedRubyFrontend::ParseError, source) { GeneratedRubyFrontend.parse_with_locations(source) }
      assert_equal(range, [error.location.start_offset, error.location.end_offset], source)
    end
  end

  test "yield takes no block" do
    ["yield 1 do end", "yield 1 do |a| end", "yield a do end", "yield a 1 do end", "yield 1 do end.b", "a = yield 1 do end",
      "return yield 1 do end", "yield [1].each do end"].each do |call|
      assert_name_error(/\Aa block is not allowed for `yield`\z/, "def m; #{call}; end")
    end
    ["yield(1)", "yield 1", "yield", "yield(a { })", "yield a { }", "yield(a do end)", "yield (a do end)", "yield [a { }]",
      "yield(a) + b { }", "return a 1 do end", "a.yield 1 do end", "a.yield(1) { }", "a { yield 1 }"].each do |call|
      source = "def m; #{call}; end"
      assert(valid_ruby?(source), source)
      assert_nothing_raised(source) { GeneratedRubyFrontend.parse(source) }
    end
  end

  test "safe navigation is not allowed in a multiple assignment" do
    ["a&.b, c = 1, 2", "c, a&.b = 1, 2", "a&.b, = 1", "*a&.b = 1", "c, *a&.b, d = 1", "(a&.b, c), d = 1", "a&.B, c = 1, 2",
      "for a&.b, c in d do end"].each do |source|
      assert_name_error(/\A`&\.` is not allowed in a multiple assignment\z/, source)
    end
    ["a&.b = 1", "a&.b = 1, 2", "a&.b += 1", "a&.B ||= 1", "a.b, c = 1, 2", "a::b, c = 1, 2", "a&.b.c, d = 1, 2",
      "a&.b[1], c = 1, 2", "a, b = c&.d, 1", "for a&.b in c do end", "begin; rescue => a&.b; end"].each do |source|
      assert(valid_ruby?(source), source)
      assert_nothing_raised(source) { GeneratedRubyFrontend.parse(source) }
    end
  end

  test "constants are not assigned in methods" do
    scopes = ["%s", "class X; %s; end", "module X; %s; end", "class << self; %s; end", "a { %s }", "def f; %s; end",
      "def self.f; %s; end", "def f; a { %s }; end", "def f; -> { %s }; end", "def f; \"\#{%s}\"; end",
      "def f; class << self; %s; end; end", "def f; a { class << self; %s; end }; end",
      "def f; class << self; end; %s; end", "def f; class << self; def g; %s; end; end; end", "def f; def g; end; %s; end",
      "def f; end; %s", "def f(a = (%s)); end", "def f = (%s)", "def f; class << (%s); end; end"]
    assignments = ["A = 1", "A::B = 1", "::A = 1", "a::B = 1", "A ||= 1", "A += 1", "A::B ||= 1", "::A += 1", "A = a 1",
      "(A, b = 1)", "(b, *A = 1)", "(b, A::C = 1)", "(b, (::C, d) = 1)", "for A in b do end",
      "begin; rescue => A; end", "begin; rescue => A::B; end", "A", "A::B", "::A", "a::b = 1", "a.B = 1", "a.B += 1",
      "A.b = 1", "A[1] = 1", "@a = 1", "A == 1", "a(A: 1)"]
    sources = scopes.product(assignments).map { |scope, assignment| format(scope, assignment) }
    sources += ["def (A = 1).f; end", "def f; def (A = 1).g; end; end"]
    valid, invalid = sources.partition { |source| valid_ruby?(source) }
    assert_operator(valid.length, :>, 200)
    assert_operator(invalid.length, :>, 150)
    assert_empty(valid.reject { |source| accepted?(source) })
    assert_empty(invalid.select { |source| accepted?(source) })
    assert_name_error(/\Adynamic constant assignment\z/, "def f; A::B = 1; end")
  end

  test "forwarding errors name the reason" do
    {
      "f(...)" => "no `...` parameter", "def f(...); def h; g(...); end; end" => "no `...` parameter",
      "f(*)" => "no anonymous `*` parameter", "def f(**kw); g(**); end" => "no anonymous `**` parameter",
      "def f(...); g(&); end" => "no anonymous `&` parameter",
      "def f(*); proc { |*| g(*) }; end" => "anonymous `*` is also a parameter of the block",
      "->(...) { f(...) }" => "`...` is not allowed as a lambda parameter",
      "def f(...); ->(a, ...) { }; end" => "`...` is not allowed as a lambda parameter",
      "def f(*a, ...); end" => "`...` is not allowed after a rest parameter",
      "def f(a, *, b, ...); end" => "`...` is not allowed after a rest parameter",
      "def f(...); g(...) { }; end" => "both a block argument and a block are given",
      "f(&b) do end" => "both a block argument and a block are given",
      "def f(a = g(*), *); end" => "no anonymous `*` parameter"
    }.each do |source, message|
      assert_name_error(/\A#{Regexp.escape(message)}\z/, source)
    end
  end

  test "parameters that can be forwarded can be declared in all places" do
    ["def f(a, (b, *c), ...); g(...); end", "def f ...\n g(...)\nend", "def self.f ...\n g(...)\nend", "def f a, ...\n g(...)\nend",
      "def f(...) = g(...)", "def f(*, a: g(*)); end", "def f(a = b.c...2); end", "def f(a = 1...2); end",
      "def f(*) = ->(*a) { g(*) }", "f(g(&b)) { }", "f(&b).g { }"].each { |source| assert_valid(source) }
  end

  test "names of numbered parameters cannot be method names" do
    (1..9).each do |number|
      ["def _#{number}; end", "def self._#{number}; end", "def _#{number}() = 1", "def a._#{number}(b) = 1",
        "def (a)._#{number}; end"].each { |source| assert_name_error(/\A`_#{number}` is reserved for numbered parameters\z/, source) }
    end
    ["def _10; end", "def self._10; end", "def _0; end", "def _1=(a); end", "def self._1=(a); end", "def _1?; end", "def _1!; end",
      "def __1; end", "def _1a; end", "a._1", "alias _1 b", "undef _1"].each { |source| assert_valid(source) }
  end

  def valid_ruby?(source)
    RubyVMReference.parse(source)
    true
  rescue SyntaxError
    false
  end

  def accepted?(source)
    GeneratedRubyFrontend.parse(source)
    true
  rescue GeneratedRubyFrontend::ParseError
    false
  end

  # Compares with the value that Ruby's own parse.y gives, not with Prism.
  def assert_literal(source)
    expected = RubyVM::InstructionSequence.compile_parsey(source).eval
    expected = expected.source if expected.is_a?(Regexp)
    expected = expected.name if expected.is_a?(Symbol)
    assert_equal(expected, literal_value(source), source.dump)
  end

  def literal_value(source)
    evaluate_literal(GeneratedRubyFrontend.parse(source).statements.last)
  end

  def evaluate_literal(node)
    case node
    when String then node
    when Symbol then node.name
    when Array then node.map { |part| evaluate_literal(part) }.join
    when AST::ArrayLiteral then node.elements.map { |element| evaluate_literal(element) }
    when AST::InterpolatedString, AST::DynamicSymbol then evaluate_literal(node.parts)
    when AST::Binary then (evaluate_literal(node.left).to_i + evaluate_literal(node.right).to_i).to_s
    when AST::Literal then node.value.to_s
    else evaluate_literal(node.value)
    end
  end

  # A Ractor may read a constant only when its value is frozen all the way down.
  test "lexer constants can be read from a Ractor" do
    lexer = GeneratedRubyFrontend.const_get(:Lexer, false)
    lexer.constants(false).each do |name|
      assert_true(Ractor.shareable?(lexer.const_get(name, false)), name.to_s)
    end
  end
end
