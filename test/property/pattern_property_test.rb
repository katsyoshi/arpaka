# frozen_string_literal: true

require "property/source_property_helper"

# Compares patterns of `case/in`, `value in pattern` and `value => pattern`.
#
# A program is data: clauses with patterns as trees of limited depth. `Renderer`
# gives each binding a new name and pins only variables that are declared or
# already bound, so that programs are valid unless the data says otherwise. A
# `break` adds one violation to a pattern. Only Ruby decides what is valid.
class PatternPropertyTest < Test::Unit::TestCase
  include SourceProperties

  FIT = Pbt.integer(min: 0, max: 100)
  # nil is a new name. Other names can collide or be special.
  NAMES = Pbt.frequency([14, Pbt.constant(nil)], [1, Pbt.constant_from("_", "_a", "a", "it")])
  VALUES = Pbt.constant_from("1", "nil", "true", "-1", "1.5", "\"s\"", ":s", "/r/", "1..2", "..1", "1..", "\"a\"..\"b\"",
    "A", "::A", "A::B", "->(x) { x }", "__LINE__", "[1]", "^(1 + 1)", "^@x", "^$x", "^@@x", "x", "^x", "^y", "1 | 2")
  LEAVES = Pbt.frequency(
    [3, Pbt.tuple(Pbt.constant(:value), VALUES)],
    [3, Pbt.tuple(Pbt.constant(:bind), NAMES)],
    [1, Pbt.tuple(Pbt.constant(:pin), FIT)],
    [1, Pbt.tuple(Pbt.constant(:pin_name), Pbt.constant_from("a", "_a", "zz", "it"))]
  )
  KEYS = Pbt.constant_from("a", "b", "c", "d", "if", "_a", "A", "\"a\"", "\"a b\"")
  # A rest is absent, anonymous or named.
  REST = Pbt.nilable(Pbt.tuple(Pbt.boolean, NAMES))
  CONSTANTS = Pbt.constant_from(nil, nil, nil, "A", "A::B", "::C")

  def self.patterns(depth)
    return LEAVES if depth.zero?

    inner = patterns(depth - 1)
    list = Pbt.array(inner, max: 3)
    Pbt.frequency(
      [5, LEAVES],
      [2, Pbt.tuple(Pbt.constant(:array), CONSTANTS, list, REST, Pbt.array(inner, max: 2))],
      [1, Pbt.tuple(Pbt.constant(:find), CONSTANTS, REST, Pbt.array(inner, min: 1, max: 2), REST)],
      [2, Pbt.tuple(Pbt.constant(:hash), CONSTANTS, Pbt.array(Pbt.tuple(KEYS, Pbt.nilable(inner)), max: 3),
        Pbt.nilable(Pbt.tuple(Pbt.constant_from(:named, :anonymous, :nil), NAMES)))],
      [2, Pbt.tuple(Pbt.constant(:or), Pbt.array(inner, min: 2, max: 3))],
      [1, Pbt.tuple(Pbt.constant(:as), inner, NAMES)]
    )
  end

  PATTERN = patterns(2)
  # One constraint that is broken, or nil.
  BREAK = Pbt.frequency([12, Pbt.constant(nil)], [1, Pbt.constant_from(:duplicate_name, :duplicate_key, :alternative_binding,
    :undeclared_pin, :pin_before_binding, :two_rests, :constant_key, :interpolated_key, :double_rest_name)])
  GUARD = Pbt.frequency([8, Pbt.constant(nil)], [1, Pbt.constant_from("if true", "unless false", "if a", "if x")])
  CLAUSE = Pbt.tuple(PATTERN, GUARD, BREAK)
  CASE = Pbt.tuple(Pbt.constant(:case), Pbt.array(CLAUSE, min: 1, max: 3), Pbt.boolean)
  SINGLE = Pbt.tuple(Pbt.constant_from(:in, :rightward), PATTERN, BREAK)
  PRELUDE = Pbt.constant_from("", "x = 1\n", "x = 1; y = 2\n", "a = 1\n", "_a = 1\n")
  SCOPES = Pbt.constant_from("%s", "def m(x)\n%s\nend", "proc { |x|\n%s\n}", "f do\n%s\nend")
  PROGRAMS = Pbt.tuple(SCOPES, PRELUDE, Pbt.one_of(CASE, SINGLE))

  class Renderer
    def self.call((scope, prelude, body)) = new(prelude).render(scope, body)

    def initialize(prelude)
      @prelude = prelude
      @declared = prelude.scan(/(\w+) =/).flatten
    end

    def render(scope, body)
      scope.sub("%s") { @prelude + statement(body) }
    end

    private

    def statement(body)
      case body.first
      when :case
        _, clauses, with_else = body
        texts = clauses.map { |pattern, guard, violation| "in #{clause(pattern, violation)}#{" #{guard}" if guard} then 1" }
        "case z\n#{texts.join("\n")}\n#{"else 2\n" if with_else}end"
      else
        kind, pattern, violation = body
        "z #{kind == :in ? "in" : "=>"} #{clause(pattern, violation)}"
      end
    end

    # Names are new in each clause, so that clauses use the same ones.
    def clause(pattern, violation)
      @names = ("aa".."zz").each
      @bound = []
      text = self.pattern(pattern, false)
      violation ? "[#{text}, #{violate(violation)}]" : text
    end

    def violate(violation)
      case violation
      when :duplicate_name then "dup, dup"
      when :duplicate_key then "{dk:, dk: 1}"
      when :alternative_binding then "1 | alt"
      when :undeclared_pin then "^missing"
      when :pin_before_binding then "^later, later"
      when :two_rests then "[*, 1, *a, *b]"
      when :constant_key then "{A:}"
      when :interpolated_key then "{\"a\#{1}\": 1}"
      when :double_rest_name then "{r:, **r}"
      end
    end

    def name(choice, alternative)
      # Ruby rejects variables in alternatives unless they start with `_`.
      name = choice || (alternative ? "_#{@names.next}" : @names.next)
      @bound << name
      name
    end

    def pattern(node, alternative)
      kind, *parts = node
      case kind
      when :value then parts.first
      when :bind then name(parts.first, alternative)
      when :pin
        usable = @declared + @bound
        usable.empty? ? "1" : "^#{usable[parts.first % usable.length]}"
      when :pin_name then "^#{parts.first}"
      when :array then array(parts, alternative)
      when :find then find(parts, alternative)
      when :hash then hash(parts, alternative)
      when :or then "(#{parts.first.map { |part| pattern(part, true) }.join(" | ")})"
      when :as then "(#{pattern(parts.first, alternative)} => #{name(parts.last, alternative)})"
      end
    end

    def rest(value, alternative)
      return unless value

      named, choice = value
      named ? "*#{name(choice, alternative)}" : "*"
    end

    def array((constant, before, rest, after), alternative)
      items = before.map { |part| pattern(part, alternative) }
      items << rest(rest, alternative) if rest
      items.concat(after.map { |part| pattern(part, alternative) }) if rest
      wrap(constant, "[", items, "]")
    end

    def find((constant, first, items, last), alternative)
      middle = [rest(first || [false, nil], alternative), *items.map { |part| pattern(part, alternative) },
        rest(last || [false, nil], alternative)]
      wrap(constant, "[", middle, "]")
    end

    def hash((constant, pairs, rest), alternative)
      used = []
      texts = pairs.filter_map do |key, value|
        next if used.include?(key)

        used << key
        if value
          "#{key}: #{pattern(value, alternative)}"
        else
          # `{a:}` binds `a`, which other parts must not reuse.
          @bound << key
          "#{key}:"
        end
      end
      if rest
        kind, choice = rest
        texts << { named: -> { "**#{name(choice, alternative)}" }, anonymous: -> { "**" }, nil: -> { "**nil" } }.fetch(kind).call
      end
      wrap(constant, "{", texts, "}")
    end

    def wrap(constant, opening, items, closing)
      return "#{constant}#{opening == "{" ? "(" : opening}#{items.join(", ")}#{opening == "{" ? ")" : closing}" if constant

      "#{opening}#{items.join(", ")}#{closing}"
    end
  end

  test "patterns are valid and have the same structure as in Ruby" do
    assert_property("patterns", PROGRAMS, render: Renderer.method(:call),
      shares: { accepted: 0.3, rejected: 0.15 }) { |source| check(source) }
  end

  # `{**a} | 1` is a syntax error only for Ruby's compiler, not for parse.y. The
  # frontends reject it too. Only code that the compiler rejects is excluded.
  test "errors of the compiler are the only difference for variables in alternatives" do
    # Ruby 4.1 rejects it while parsing, earlier versions while compiling.
    expected = RUBY_VERSION < "4.1" ? :rejected_by_compiler : :rejected
    assert_equal(expected, check("case z; in {**a} | 1 then 1; end"))
    assert_raise(PropertyTesting::Failure) do
      check("case z; in _a | 1 then 1; end", frontend: rejecting("`_a` is assigned in an alternative pattern"))
    end
  end

  # Since Ruby 4.1, alternatives can follow a variable, as in `[a, 1 | 2]`.
  test "Ruby 4.1 accepts alternatives after a variable" do
    source = "case z; in [a, 1 | 2] then 1; end"
    assert_equal(RUBY_VERSION < "4.1" ? :rejected : :accepted_by_ruby_4_1, check(source))
  end

  # Since Ruby 4.1, `**name` cannot repeat a key of the pattern.
  test "Ruby 4.1 rejects a rest with the name of a key" do
    assert_equal(RUBY_VERSION < "4.1" ? :accepted : :rejected_by_ruby_4_1, check("case z; in {r:, **r} then 1; end"))
  end

  def check(source, frontend: GeneratedRubyFrontend)
    compare_values(source, frontend: frontend)
  rescue PropertyTesting::Failure => error
    if error.kind == "invalid code accepted" && error.expected.end_with?("duplicated variable name") &&
        source.match?(/\b(\w+):[^\n]*\*\*\1\b/) && ruby_4_1_difference?(source)
      return :rejected_by_ruby_4_1
    end
    raise unless error.kind == "valid code rejected"

    if error.actual.match?(/ParseError: .*is assigned in an alternative pattern\z/) && !compiles?(source)
      :rejected_by_compiler
    elsif error.actual.match?(/ParseError: .*an alternative pattern is not allowed after an assignment to a variable\z/) &&
        ruby_4_1_difference?(source)
      :accepted_by_ruby_4_1
    else
      raise
    end
  end

  # Compiles with parse.y without running the code.
  def compiles?(source)
    RubyVM::InstructionSequence.compile_parsey(source)
    true
  rescue SyntaxError
    false
  end

  def rejecting(message)
    Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      define_singleton_method(:parse) { |_| raise GeneratedRubyFrontend::ParseError.new(Struct.new(:message, :token, :state).new(message)) }
    end
  end
end
