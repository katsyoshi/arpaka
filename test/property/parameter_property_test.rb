# frozen_string_literal: true

require "property/source_property_helper"

# Declares and uses parameters in nested scopes and compares whether the code is
# valid.
#
# A program is a list of scopes from the outside to the inside, so that shrinking
# can remove any of them. Names and expressions are mostly numbers, which `Renderer`
# turns into ones that fit the scopes around them. The other ones are arbitrary and
# often break a rule. Only Ruby decides which programs are valid.
class ParameterPropertyTest < Test::Unit::TestCase
  include SourceProperties

  # Pbt shrinks to earlier choices.
  FIT = Pbt.integer(min: 0, max: 100)
  NAMES = Pbt.frequency([40, Pbt.constant(nil)], [1, Pbt.constant_from("a", "b", "_", "_a", "it", "_1", "A", "@a")])
  ANYTHING = Pbt.constant_from(
    "a", "b", "it", "_1", "_2", "_9", "it()", "_1 + _2", "it = 1", "_1 = 1", "a = it", "a = 1", "g(a:)",
    "g(*)", "g(**)", "g(&)", "g(...)", "g(1, *)", "[*]", "{**}", "x[*]", "g(k: 1, **)", "g(*, **, &)", "g(1, ...)",
    "g(*a)", "g(**a)", "g(&a)", "g(*) { |a| it }", "g(&) { }", "\"\#{g(*)}\"",
    "proc { it }", "proc { _1 }", "proc { |a| a }", "->(a) { g(*) }", "proc { g(&) }", "-> { g(...) }", "proc { |*| g(*) }"
  )
  EXPRESSIONS = Pbt.frequency([12, FIT], [1, ANYTHING])

  # Parameters are [text, name, value]. `%s` is the name.
  def self.parameter(names, *texts, value: Pbt.constant(nil)) = Pbt.tuple(Pbt.constant_from(*texts), names, value)

  REQUIRED = Pbt.array(parameter(NAMES, *["%s"] * 5, "(%s, %s)", "(%s, *%s)", "(*%s)"), max: 2)
  OPTIONAL = Pbt.array(parameter(NAMES, "%s = ", value: EXPRESSIONS), max: 2)
  REST = Pbt.nilable(parameter(NAMES, "*", "*%s"))
  KEYWORDS = Pbt.array(parameter(NAMES, "%s: ", value: Pbt.nilable(EXPRESSIONS)), max: 2)
  KEYWORD_REST = Pbt.nilable(parameter(NAMES, "**", "**%s", "**", "**%s", "**nil"))
  BLOCK = Pbt.nilable(parameter(NAMES, "&", "&%s"))
  FORWARDING = parameter(NAMES, "...")
  # Parameters are declared in this order in valid code. A few lists are reversed.
  PARAMETERS = Pbt.tuple(
    Pbt.frequency([4, Pbt.tuple(REQUIRED, OPTIONAL, REST, REQUIRED, KEYWORDS, KEYWORD_REST, BLOCK)],
      [1, Pbt.tuple(REQUIRED, OPTIONAL, FORWARDING)]),
    Pbt.frequency([30, Pbt.constant(false)], [1, Pbt.constant(true)])
  )

  # `%p` are the parameters and `%b` is the body.
  METHODS = ["def m(%p); %b; end", "def self.m(%p); %b; end", "def m(%p) = (%b)"].freeze
  BLOCKS = ["proc { |%p| %b }", "->(%p) { %b }", "x.y do |%p| %b end"].freeze
  PLAIN_BLOCKS = ["proc { %b }", "-> { %b }"].freeze
  OTHERS = ["class << self; %b; end", "if x; %b; end", "[(%b)]"].freeze
  SCOPES = Pbt.array(Pbt.tuple(Pbt.constant_from(*METHODS, *METHODS, *BLOCKS, *PLAIN_BLOCKS, *OTHERS), PARAMETERS,
    Pbt.array(EXPRESSIONS, max: 1)), max: 4)
  PROGRAMS = Pbt.tuple(SCOPES, Pbt.array(EXPRESSIONS, max: 2))

  # What can be used in a scope. `anonymous` are the parameters `*`, `**`, `&`, `...`.
  Context = Data.define(:locals, :anonymous, :implicit)
  EMPTY = Context.new([].freeze, [].freeze, false)
  FORWARDS = {
    "*" => ["g(*)", "g(1, *)", "[*]", "x[*]"], "**" => ["g(**)", "{**}", "g(k: 1, **)"], "&" => ["g(&)", "x.g(&)"],
    "..." => ["g(...)", "g(1, ...)"]
  }.freeze

  class Renderer
    def self.call((scopes, body)) = new.render(scopes, body, EMPTY)

    def initialize = @names = ("aa".."zz").each

    def render(scopes, body, context)
      return body.map { |choice| expression(choice, context) }.join("; ") if scopes.empty?

      (text, parameters, before), *inner = scopes
      context = EMPTY if METHODS.include?(text) || text.start_with?("class")
      list = nil
      if text.include?("%p")
        list, context = parameters(*parameters, context)
      elsif PLAIN_BLOCKS.include?(text)
        context = context.with(implicit: true)
      end
      lines = before.map { |choice| expression(choice, context) } << render(inner, body, context)
      text.sub("%p") { list }.sub("%b") { lines.join("; ") }
    end

    def parameters(groups, reversed, context)
      # The parameters of a block hide the anonymous ones around it.
      declared = groups.compact.flat_map { |group| group.first.is_a?(Array) || group.empty? ? group : [group] }
      declared = declared.reverse if reversed
      hidden = context.anonymous
      context = context.with(implicit: false, anonymous: [])
      anonymous = []
      texts = declared.map do |text, name, value|
        names = []
        head = text.gsub("%s") { (name || @names.next).tap { |new_name| names << new_name } }
        rendered = value ? head + expression(value, context) : head.strip
        anonymous << text if FORWARDS.key?(text)
        context = context.with(locals: context.locals + names)
        rendered
      end
      [texts.join(", "), context.with(anonymous: anonymous + (hidden - anonymous))]
    end

    def expression(choice, context)
      return choice if choice.is_a?(String)

      choices = ["1"] + context.locals.last(3).flat_map { |name| [name, "g(#{name})"] } +
        context.anonymous.flat_map { |name| FORWARDS.fetch(name) }
      choices += ["it", "it", "g(it)", "_1"] if context.implicit
      choices[choice % choices.length]
    end
  end

  test "parameters and their uses are valid where they are in Ruby" do
    assert_property("parameters and forwarding", PROGRAMS, render: Renderer.method(:call),
      shares: { accepted: 0.3, rejected: 0.1 }) { |source| check(source) }
  end

  # Ruby 4.0 forgets that a block uses `it` after a block inside it. Ruby 4.1 and
  # the frontend reject `_1` there.
  test "Ruby 4.0 accepts numbered parameters after `it` and an inner block" do
    ["proc { it; proc { }; _1 }", "-> { it; -> { it }; _2 }"].each do |source|
      assert_equal(RUBY_VERSION < "4.1" ? :accepted_by_ruby_4_0 : :rejected, check(source), source)
    end
    assert_equal(:rejected, check("proc { it; _1 }"))
  end

  test "other failures with the same message are not the known difference" do
    message = "`_1` is not allowed with `it` in the same block"
    rejecting = Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      define_singleton_method(:parse) { |_| raise GeneratedRubyFrontend::ParseError.new(Struct.new(:message, :token, :state).new(message)) }
    end
    ["proc { it }", "proc { it }; proc { _1 }", "proc { _1; proc { it } }", "proc { it; def f = proc { } }",
      "proc { it; x }; proc { proc { }; _1 }"].each do |source|
      assert_raise(PropertyTesting::Failure, source) { check(source, frontend: rejecting, ruby_version: "4.0.0") }
    end
    ["proc { it; proc { }; _1 }", "-> { it; -> { }; g(_1) }"].each do |source|
      next unless RUBY_VERSION < "4.1"

      assert_equal(:accepted_by_ruby_4_0, check(source, frontend: rejecting, ruby_version: "4.0.0"))
      assert_raise(PropertyTesting::Failure) { check(source, frontend: rejecting, ruby_version: "4.1.0") }
    end
  end

  def check(source, frontend: GeneratedRubyFrontend, ruby_version: RUBY_VERSION)
    compare_source(source, frontend: frontend)
  rescue PropertyTesting::Failure => error
    raise unless ruby_version < "4.1" && error.kind == "valid code rejected" &&
      error.actual.match?(/ParseError: .*`_[1-9]` is not allowed with `it` in the same block\z/) &&
      forgotten_it?(RubyVMReference.parse(source, keep_script_lines: false))

    :accepted_by_ruby_4_0
  end

  # Whether a block reads `it`, then has a block inside it, then reads `_1` to
  # `_9`. Ruby 4.0 forgets the first read when the inner block ends.
  def forgotten_it?(node)
    return false unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)

    block = node.type == :ITER ? node.children[1] : node.type == :LAMBDA ? node.children[0] : nil
    if block
      events = []
      block_events(block.children[2], events)
      it = events.index(:it)
      inner = it && events[it..].index(:block)
      return true if inner && events[(it + inner)..].include?(:numbered)
    end
    node.children.any? { |child| forgotten_it?(child) }
  end

  # What a block does itself, in source order.
  def block_events(node, events)
    return unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)

    case node.type
    when :DVAR
      events << :it if node.children[0] == :"<it>"
      events << :numbered if node.children[0].match?(/\A_[1-9]\z/)
    when :ITER
      block_events(node.children[0], events)
      events << :block
    when :LAMBDA then events << :block
    when :DEFN, :DEFS, :CLASS, :MODULE, :SCLASS then nil
    else node.children.each { |child| block_events(child, events) }
    end
  end
end
