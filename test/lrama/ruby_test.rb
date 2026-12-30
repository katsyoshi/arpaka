# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "tmpdir"
require "lrama/ruby/table_codec"
require "lrama/ruby/parser_emitter"

class Lrama::RubyTest < Test::Unit::TestCase
  CALCULATOR = File.read(File.expand_path("../../examples/calculator.y", __dir__))

  test "VERSION" do
    assert(::Lrama::Ruby.const_defined?(:VERSION))
  end

  test "parser table codec round trips signed integers" do
    values = [0, -1, 1, -127, 127, -128, 128, -(1 << 63), 1 << 63, -(1 << 200), 1 << 200]
    encoded = Lrama::Ruby::TableCodec.encode(values)
    compressed = Lrama::Ruby::TableCodec.compress(values)
    assert_equal(encoded, Zlib::Inflate.inflate(compressed.unpack1("m0")))
    assert_equal(values, Lrama::Ruby::TableCodec.decode(compressed))
    assert_predicate(Lrama::Ruby::TableCodec.decode(compressed), :frozen?)
  end

  test "table generation is deterministic, compressed where useful, and frozen" do
    source = Lrama::Ruby.generate(CALCULATOR, class_name: "CompressedCalculator")
    assert_equal(source, Lrama::Ruby.generate(CALCULATOR, class_name: "CompressedCalculator"))
    assert_operator(source.scan(/= __decode_table/).length, :>, 0)
    parser = compile(CALCULATOR, class_name: "CompressedCalculator")
    %i[YYTRANSLATE YYPACT YYDEFACT YYPGOTO YYDEFGOTO YYTABLE YYCHECK YYR1 YYR2].each do |name|
      assert_predicate(parser.const_get(name), :frozen?)
    end

    small = Lrama::Ruby.generate("%%\nstart: %empty;", class_name: "SmallParser")
    assert_equal(small, Lrama::Ruby.generate("%%\nstart: %empty;", class_name: "SmallParser"))

    names = %i[yytranslate yypact yydefact yypgoto yydefgoto yytable yycheck yyr1 yyr2]
    context_class = Struct.new(*names, :yyfinal, :yyntokens, :yypact_ninf, :yytable_ninf)
    context = context_class.new(*Array.new(names.length) { [0] }, 0, 1, -1, -1)
    literal = Lrama::Ruby::ParserEmitter.new.emit(class_name: "LiteralParser", context:, tokens: {},
      actions: "", recognizer: false)
    assert_not_include(literal, "require \"zlib\"")
    assert_not_include(literal, "__decode_table")
    assert_include(literal, "YYTRANSLATE = [0].freeze")
  end

  test "generated parser methods precede table definitions" do
    source = Lrama::Ruby.generate("%token NUMBER\n%%\nstart: NUMBER;", class_name: "LayoutParser")
    assert_operator(source.index("  def parse(tokens)"), :<, source.index("  TOKENS ="))
    assert_operator(source.index("  def reduce(rule, values, length)"), :<, source.index("  YYTRANSLATE ="))

    parser = compile("%token NUMBER\n%%\nstart: NUMBER;", class_name: "LayoutParser")
    assert_equal(7, parser.new.parse([[:NUMBER, 7]]))
    assert_equal(parser::YYFINAL, parser.const_get(:YYFINAL))
  end

  test "arithmetic precedence, associativity and parentheses" do
    parser = compile(CALCULATOR).new
    assert_equal(14, parser.parse([[:NUMBER, 2], ["+", nil], [:NUMBER, 3], ["*", nil], [:NUMBER, 4]]))
    assert_equal(3, parser.parse([[:NUMBER, 8], ["-", nil], [:NUMBER, 3], ["-", nil], [:NUMBER, 2]]))
    assert_equal(20, parser.parse([["(", nil], [:NUMBER, 2], ["+", nil], [:NUMBER, 3], [")", nil], ["*", nil], [:NUMBER, 4]]))
  end

  test "generated parsers expose lookahead and reduction traces" do
    parser = compile("%token NUMBER\n%%\nstart: NUMBER;").new
    assert_equal(7, parser.parse([[:NUMBER, 7]]))
    assert_equal(:read, parser.parse_trace.first.first)
    assert_equal(:shift, parser.parse_trace[1].first)
    assert_include(parser.parse_trace.map(&:first), :reduce)
    assert_equal(7, parser.parse([[:NUMBER, 7]]))
    assert_not_equal(parser.parse_trace.object_id, nil)
    assert_nil(parser.lookahead_token)
    assert_nil(parser.lookahead_value)
    assert_nil(parser.lookahead_state)
    parser.record_trace = false
    assert_equal(7, parser.parse([[:NUMBER, 7]]))
    assert_nil(parser.parse_trace)
  end

  test "generated reductions omit per-rule comments" do
    grammar = "%token NUMBER\n%%\nstart: NUMBER { $$ = $1 };"
    source = Lrama::Ruby.generate(grammar, class_name: "CommentFreeParser")
    assert_include(source, "when 2\n")
    assert_not_match(/when \d+ #/, source)

    parser = Lrama::Ruby.compile(grammar, class_name: "CommentFreeParser").new
    assert_equal(7, parser.parse([[:NUMBER, 7]]))
  end

  test "numeric token IDs, aliases, and explicit EOF" do
    parser = compile('%token NUMBER 300 "number"' + "\n%%\nstart: NUMBER;").new
    assert_equal(false, parser.parse([[300, false], [0, nil]]))
    assert_equal(42, parser.parse([["number", 42]]))
  end

  test "empty productions and default semantic actions" do
    assert_nil(compile("%%\nstart: %empty;").new.parse([]))
    assert_equal([], compile("%%\nstart: %empty { $$ = [] }; ").new.parse([]))
  end

  test "named and midrule references" do
    grammar = <<~'YACC'
      %token NUMBER
      %%
      start: NUMBER[left] { $$ = $left * 2 } NUMBER[right] { $start = $2 + $right };
    YACC
    assert_equal(10, compile(grammar).new.parse([[:NUMBER, 3], [:NUMBER, 4]]))
  end

  test "Ruby strings, comments, regexps, hashes and instance variables" do
    grammar = <<~'YACC'
      %token NUMBER
      %%
      start: NUMBER {
        # Ignore } and $missing here.
        @offset = 2
        text = "日本語 $missing }"
        pattern = /[}]/
        $$ = { value: $1 + @offset, text: text, matched: pattern.match?("}") }
      };
    YACC
    assert_equal({ value: 5, text: "日本語 $missing }", matched: true }, compile(grammar).new.parse([[:NUMBER, 3]]))
  end

  test "Ruby blocks, interpolation, and escaped quotes" do
    grammar = <<~'YACC'
      %token NUMBER
      %%
      start: NUMBER { $$ = [1, 2].map { |n| n * $1 }; @text = "quote: \" }"; $$ = "#{$$} #$1" };
    YACC
    assert_equal("[3, 6] 3", compile(grammar).new.parse([[:NUMBER, 3]]))
  end

  test "standard parameterized rules" do
    grammar = "%token NUMBER\n%%\nstart: delimited('(', NUMBER, ')');"
    assert_equal(7, compile(grammar).new.parse([["(", nil], [:NUMBER, 7], [")", nil]]))
  end

  test "heredoc and multiline literal whitespace is preserved" do
    grammar = <<~'YACC'
      %%
      start: %empty {
        text = <<TEXT
      literal } $missing
      TEXT
        $$ = text + "one
      two"
      };
    YACC
    assert_equal("literal } $missing\none\ntwo", compile(grammar).new.parse([]))
  end

  test "IELR grammar generation" do
    grammar = <<~'YACC'
      %define lr.type ielr
      %%
      start: 'a' first 'd' | 'b' first 'e' | 'a' second 'e' | 'b' second 'd';
      first: 'c';
      second: 'c';
    YACC
    parser = compile(grammar).new
    %w[acd bce ace bcd].each do |input|
      assert_equal(input[0], parser.parse(input.chars.map { |char| [char, char] }))
    end
  end

  test "references around an interpolated heredoc use source order" do
    grammar = <<~'YACC'
      %token NUMBER
      %%
      start: NUMBER {
        $$ = [<<TEXT, $1]
      value: #{$1}
      TEXT
      };
    YACC
    assert_equal(["value: 3\n", 3], compile(grammar).new.parse([[:NUMBER, 3]]))
  end

  test "right associativity and explicit precedence" do
    grammar = <<~'YACC'
      %token NUMBER
      %right '^'
      %precedence NEGATE
      %%
      expr: NUMBER | expr '^' expr { $$ = $1 ** $3 } | '-' expr %prec NEGATE { $$ = -$2 };
    YACC
    parser = compile(grammar).new
    assert_equal(512, parser.parse([[:NUMBER, 2], ["^", nil], [:NUMBER, 3], ["^", nil], [:NUMBER, 2]]))
    assert_equal(4, parser.parse([["-", nil], [:NUMBER, 2], ["^", nil], [:NUMBER, 2]]))
  end

  test "unexpected input and premature EOF raise parse errors" do
    parser_class = compile(CALCULATOR)
    parser = parser_class.new
    [[], [["?", nil]], [[:NUMBER, 1], ["+", nil]], [[:NUMBER, 1], [:NUMBER, 2]], [[-1, nil]]].each do |tokens|
      assert_raise(parser_class::ParseError) { parser.parse(tokens) }
    end
    error = assert_raise(parser_class::ParseError) { parser.parse([[:UNKNOWN, 1]]) }
    assert_equal(:UNKNOWN, error.token)
  end

  test "nonassociative conflicts are syntax errors" do
    grammar = "%token NUMBER\n%nonassoc '<'\n%%\nexpr: NUMBER | expr '<' expr { $$ = $1 < $3 };"
    parser_class = compile(grammar)
    assert_equal(true, parser_class.new.parse([[:NUMBER, 1], ["<", nil], [:NUMBER, 2]]))
    assert_raise(parser_class::ParseError) do
      parser_class.new.parse([[:NUMBER, 1], ["<", nil], [:NUMBER, 2], ["<", nil], [:NUMBER, 3]])
    end
  end

  test "bracketed references and stack indexes work in midrule and final actions" do
    grammar = <<~'YACC'
      %token ITEM
      %%
      start[out]: ITEM[part-one] { $$ = [$[part-one], $:[part-one]] }[mid]
        ITEM[last] { $[out] = [$mid, $[last], $:mid, $:3] };
    YACC
    assert_equal([[3, -1], 8, -2, -1], compile(grammar).new.parse([[:ITEM, 3], [:ITEM, 8]]))
  end

  test "Ruby parser hooks receive the parse parameter and the lexer receives its own parameter" do
    grammar = <<~'YACC'
      %token ITEM
      %parse-param { events }
      %lex-param { input }
      %initial-action { events << :initial }
      %after-shift shifted
      %before-reduce reducing
      %after-reduce reduced
      %code ruby {
        def shifted(events)
          events << [:shifted, lookahead_token]
        end
        def reducing(length, events)
          events << [:reducing, length]
        end
        def reduced(length, events)
          events << [:reduced, length]
        end
      }
      %%
      start: ITEM { events << :action; $$ = $1 };
    YACC
    parser = compile(grammar).new
    events = []
    lexer = ->(value) { events << :lex; [[:ITEM, value]] }
    assert_equal(42, parser.parse(lexer, events, 42))
    assert_equal([:initial, :lex, [:shifted, :ITEM], [:reducing, 1], :action, [:reduced, 1]], events.take(6))
    assert_raise(ArgumentError) { parser.parse(lexer, events) }
  end

  test "lexer and actions can share a single parameter" do
    grammar = <<~'YACC'
      %token ITEM
      %parse-param { context }
      %lex-param { context }
      %%
      start: ITEM { $$ = context.fetch(:value) + $1 };
    YACC
    parser = compile(grammar).new
    lexer = ->(context) { [[:ITEM, context.fetch(:value)]] }
    assert_equal(6, parser.parse(lexer, { value: 3 }))
    assert_equal(14, parser.parse(lexer, { value: 7 }))
  end

  test "inline rules evaluate their Ruby actions in place" do
    parser = compile(<<~'Y')
      %token NUM
      %left '+'
      %left '*'
      %rule %inline sign: '+' { $$ = :add } | '-' { $$ = :sub };
      %rule %inline twice(X): X { $$ = $1 * 2 };
      %%
      start: '(' twice(NUM) sign[op] NUM ')' { $$ = [$2, $op, "あ#$op#$4"] }
           | '[' NUM sign { $$ = [$2, $3] } NUM ']' { $$ = [$4, $3, $5] }
           ;
    Y
    assert_equal([2, :add, "あadd2"], parser.new.parse([["'('", nil], ["NUM", 1], ["'+'", nil], ["NUM", 2], ["')'", nil]]))
    assert_equal([[1, :sub], :sub, 2], parser.new.parse([["'['", nil], ["NUM", 1], ["'-'", nil], ["NUM", 2], ["']'", nil]]))
  end

  test "an inline action must assign the value that is read" do
    error = assert_raise(Lrama::Ruby::Error) do
      Lrama::Ruby.generate("%token NUM\n%rule %inline op: '+' { :add };\n%%\nstart: NUM op NUM { $$ = $2 };\n")
    end
    assert_match(/Inline rule 'op' must assign to \$\$/, error.message)
  end

  test "parser parameters can be declared only once" do
    error = assert_raise(Lrama::Ruby::Error) do
      Lrama::Ruby.generate("%parse-param { a }\n%parse-param { b }\n%token NUM\n%%\nstart: NUM;\n")
    end
    assert_match(/%parse-param can be declared only once/, error.message)
  end

  test "token and action exceptions are propagated" do
    parser = compile("%token NUMBER\n%%\nstart: NUMBER { raise 'action failure' };").new
    assert_equal("action failure", assert_raise(RuntimeError) { parser.parse([[:NUMBER, 1]]) }.message)
    input = Enumerator.new { raise "lexer failure" }
    assert_equal("lexer failure", assert_raise(RuntimeError) { parser.parse(input) }.message)
    assert_raise(ArgumentError) { parser.parse([:NUMBER]) }
  end

  test "unsupported features and invalid actions fail at generation" do
    ["%locations\n%%\nstart: %empty;", "%%\nstart: error;", "%%\nstart: %empty { $$ = };",
     "%union { int value; }\n%%\nstart: %empty;", "%%\nstart: %empty { $$ = $0 };"].each do |grammar|
      assert_raise(Lrama::Ruby::Error) { compile(grammar) }
    end
    assert_raise(Lrama::Ruby::Error) { Lrama::Ruby.generate(CALCULATOR, class_name: "Bad; code") }
  end

  test "unresolved conflicts require an explicit expectation" do
    grammar = "%token NUMBER\n%%\nexpr: NUMBER | expr '+' expr;"
    error = assert_raise(Lrama::Ruby::Error) { compile(grammar) }
    assert_match(/State \d+ on '\+': shift to state \d+ or reduce rule \d+ \(line 3: expr -> expr '\+' expr\)/,
      error.message)
    assert_equal(1, compile("%expect 1\n" + grammar).new.parse([[:NUMBER, 1]]))
  end

  test "reduce reduce diagnostics identify both rules" do
    grammar = "%%\nstart: a | b;\na: %empty;\nb: %empty;"
    error = assert_raise(Lrama::Ruby::Error) { compile(grammar) }
    assert_match(/State \d+ on .*: reduce rule \d+ \(line 3: a -> ε\) or reduce rule \d+ \(line 4: b -> ε\)/,
      error.message)
  end

  test "generating and compiling do not change the main box" do
    lexer_method = Lrama::Lexer.instance_method(:lex_c_code)
    reference_method = Lrama::Lexer::Token::UserCode.instance_method(:references)
    first = compile("%%\nstart: %empty { $$ = 1 };", class_name: "IsolatedParser")
    second = compile("%%\nstart: %empty { $$ = 2 };", class_name: "IsolatedParser")
    assert_equal(1, first.new.parse([]))
    assert_equal(2, second.new.parse([]))
    assert_false(Object.const_defined?(:IsolatedParser))
    assert_equal(lexer_method, Lrama::Lexer.instance_method(:lex_c_code))
    assert_equal(reference_method, Lrama::Lexer::Token::UserCode.instance_method(:references))
    assert_false(Lrama::Lexer.ancestors.any? { |ancestor| ancestor.name == "Lrama::Ruby::ActionLexer" })
  end

  test "generated file runs without gems or Ruby Box" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "calculator.rb")
      File.write(path, Lrama::Ruby.generate(CALCULATOR, class_name: "Calculator"))
      stdout, stderr, status = Open3.capture3({ "RUBY_BOX" => nil }, RbConfig.ruby,
        "--disable-gems", "-r", path, "-e", 'p Calculator.new.parse([[:NUMBER, 42]])')
      assert_predicate(status, :success?, stderr)
      assert_equal("42\n", stdout)
    end
  end

  test "generation explains when Ruby Box is disabled" do
    _stdout, stderr, status = Open3.capture3({ "RUBY_BOX" => nil }, RbConfig.ruby,
      "-Ilib", "-rlrama/ruby", "-e", 'Lrama::Ruby.generate("%%\nstart: %empty;")')
    assert_false(status.success?)
    assert_include(stderr, "Start Ruby with RUBY_BOX=1")
  end

  test "recognizer accepts C actions and omits C support code" do
    grammar = <<~'YACC'
      %{
      #include "parser.h"
      %}
      %locations
      %union { int value; }
      %token <value> NUMBER
      %type <value> start
      %parse-param {struct parser *p}
      %lex-param {struct parser *p}
      %initial-action { initialize(p); }
      %destructor { release($$); } <value>
      %%
      start: NUMBER { if (p->ctxt.in_def) { warn(p); } /* C action */ $$ = $1; }
           | '(' { enter(p); } NUMBER ')' { $$ = $3; }
           | error { recover(p); }
           ;
      %%
      void helper(void) { abort(); }
    YACC
    code = Lrama::Ruby.generate(grammar, mode: :recognizer)
    assert_not_include(code, "initialize(p)")
    assert_not_include(code, "p->ctxt")
    assert_not_include(code, "void helper")
    parser_class = compile(grammar, mode: :recognizer)
    assert_equal(true, parser_class.new.parse([[:NUMBER, 5]]))
    assert_equal(true, parser_class.new.parse([["(", nil], [:NUMBER, 5], [")", nil]]))
    assert_raise(parser_class::ParseError) { parser_class.new.parse([]) }
    assert_raise(parser_class::ParseError) { parser_class.new.parse([[:UNKNOWN, nil]]) }
    assert_raise(Lrama::Ruby::Error) { compile("%locations\n%%\nstart: %empty;") }
  end

  test "recognizer mode does not leak into later Ruby action generation" do
    generator = Lrama::Ruby::Generator.new
    c_grammar = "%%\nstart: %empty { call_c_function(); };"
    ruby_grammar = '%%' + "\nstart: %empty { $$ = /}/.match?(\"}\") };"
    generator.generate(c_grammar, mode: :recognizer)
    code = generator.generate(ruby_grammar)
    box = Ruby::Box.new
    box.eval(code)
    assert_equal(true, box.const_get(:Parser).new.parse([]))
    generator.generate(c_grammar, mode: :recognizer)
    assert_raise(Lrama::Ruby::Error) { generator.generate(c_grammar, mode: :unknown) }
  end

  test "recognizer still rejects unresolved conflicts" do
    grammar = "%token NUMBER\n%%\nexpr: NUMBER | expr '+' expr;"
    assert_raise(Lrama::Ruby::Error) { compile(grammar, mode: :recognizer) }
  end

  test "token IDs out of range are unknown tokens" do
    parser_class = compile("%token NUM 300\n%%\ns: NUM { $$ = $1 };", class_name: "Demo")
    assert_equal(7, parser_class.new.parse([[300, 7]]))
    assert_equal(7, parser_class.new.parse([[300, 7], [0, nil]]))
    [-(2**100), -1, 299, 301, 302, 303, 9999, 2**31, 2**63, 2**100].each do |id|
      error = assert_raise(parser_class::ParseError, id.to_s) { parser_class.new.parse([[id, 1]]) }
      assert_equal(id, error.token)
      assert_raise(parser_class::ParseError, id.to_s) { parser_class.new.parse([[300, 7], [id, 1]]) }
    end
  end

  test "error productions can be retained without enabling recovery" do
    grammar = "%token NUMBER\n%%\nstart: NUMBER { $$ = $1 } | error { raise 'recovery ran' };"
    assert_raise(Lrama::Ruby::Error) { compile(grammar) }
    parser_class = compile(grammar, allow_error_rules: true)
    assert_equal(42, parser_class.new.parse([[:NUMBER, 42]]))
    [[], [[:UNKNOWN, nil]], [[256, nil]], [[:error, nil]]].each do |tokens|
      assert_raise(parser_class::ParseError) { parser_class.new.parse(tokens) }
    end
    recognizer = compile(grammar, mode: :recognizer)
    assert_raise(recognizer::ParseError) { recognizer.new.parse([[256, nil]]) }
  end

  private

  def compile(grammar, **options)
    Lrama::Ruby.compile(grammar, **options)
  end
end
