# frozen_string_literal: true

require "property/source_property_helper"

# Compares static regexp literals. The frontends compile them, and nothing is
# matched against them. Patterns are a tree of limited depth and size, so that
# shrinking removes groups and atoms.
class RegexpPropertyTest < Test::Unit::TestCase
  include SourceProperties

  # `%c` is the closing delimiter, escaped. `#` is escaped, as `#{`, `#@` and `#$`
  # are interpolations.
  LITERALS = Pbt.constant_from("a", "b", "0", " ", "é", "あ", "-", "_", "=", ":", ".", "^", "$", "{", "}",
    "\\#", "\n", "\r\n", "\\d", "\\s", "\\w", "\\b", "\\h", "\\R", "\\X", "\\.", "\\/", "\\é", "\\あ", "\\(", "\\)",
    "\\[", "\\{", "\\\\", "\\n", "\\t", "\\x41", "\\101", "\\u3042", "\\u{41 3042}", "\\p{L}", "\\P{Alpha}", "%c")
  CLASSES = Pbt.constant_from("[a-z]", "[^é]", "[あ-お]", "[[:alpha:]]", "[a&&[^b]]", "[\\]]", "[\\é]", "[^/]",
    "[(){}]", "[.*+?]")
  # Each of these is an error in most patterns.
  BROKEN = Pbt.constant_from("(", ")", "[", "]", "*", "+", "?", "{2,1}", "{100001}", "[z-a]", "[]", "[[:nope:]]",
    "\\", "(?<=a*)", "(?<a", "(?P)", "\\p{Foo}", "\\x", "\\u{}", "\\u{110000}", "\\k<zz>", "\\g<zz>", "\\9",
    "\\M-a", "\\C-", "\\c", "\\xff", "(?z)", "|", "/")
  ATOMS = Pbt.frequency([8, LITERALS], [3, CLASSES], [1, BROKEN])
  QUANTIFIERS = Pbt.frequency([12, Pbt.constant("")],
    [5, Pbt.constant_from("*", "+", "?", "*?", "++", "{2}", "{1,3}", "{,2}", "{2,}", "{,}")],
    [1, Pbt.constant_from("{2,1}", "{2,1}?", "**")])
  GROUPS = Pbt.constant_from("(", "(?:", "(?<n>", "(?<m>", "(?=", "(?!", "(?>", "(?i:", "(?x:", "(?~")

  # A term is a list of parts and a quantifier. Parts are an atom or a group of
  # terms, and `|` is between terms.
  def self.terms(depth)
    content = if depth.zero?
      ATOMS
    else
      Pbt.frequency([4, ATOMS], [1, Pbt.tuple(GROUPS, terms(depth - 1), Pbt.constant(")"))])
    end
    Pbt.array(Pbt.tuple(content, QUANTIFIERS, Pbt.frequency([10, Pbt.constant("")], [1, Pbt.constant("|")])), max: 4)
  end

  PATTERN = terms(2)
  DELIMITERS = Pbt.constant_from(*[["/", "/"], ["%r(", ")"], ["%r{", "}"], ["%r[", "]"], ["%r<", ">"], ["%r|", "|"], ["%r!", "!"],
    ["%r#", "#"], ["%r+", "+"]].map(&:freeze))
  KNOWN_OPTIONS = Pbt.array(Pbt.constant_from("i", "m", "x", "o", "n", "e", "s", "u"), max: 3)
  OPTIONS = Pbt.tuple(KNOWN_OPTIONS, Pbt.frequency([15, Pbt.constant("")], [1, Pbt.constant_from("z", "a", "g", "I", "yz")]))
  MAGIC = Pbt.frequency([12, Pbt.constant("")],
    [1, Pbt.constant_from("# encoding: us-ascii\n", "# encoding: binary\n")])
  REGEXPS = Pbt.tuple(MAGIC, DELIMITERS, PATTERN, OPTIONS)

  def self.render_pattern(node, closing)
    case node
    when Array then node.map { |child| render_pattern(child, closing) }.join
    else node.gsub("%c") { "\\#{closing}" }
    end
  end

  def self.render((magic, (opening, closing), pattern, (options, unknown)))
    "#{magic}#{opening}#{render_pattern(pattern, closing)}#{closing}#{options.join}#{unknown}"
  end

  test "static regexps have the same source, options and encoding as in Ruby" do
    assert_property("static regexps", REGEXPS, render: self.class.method(:render),
      shares: { accepted: 0.3, rejected: 0.15 }) { |source| check(source) }
  end

  # Since Ruby 4.1, a last `n` drops the encoding of an earlier `e`, `s` or `u`.
  test "Ruby 4.1 accepts n after another encoding in a binary source" do
    source = "# encoding: binary\n/é/en"
    assert_equal(RUBY_VERSION < "4.1" ? :rejected : :accepted_by_ruby_4_1, check(source))
  end

  def check(source)
    compare_values(source)
  rescue PropertyTesting::Failure => error
    raise unless error.kind == "valid code rejected" && error.actual.match?(/regexp encoding option '[esu]' differs/) &&
      source.match?(/[esu][imxonesu]*n[imxo]*\z/) && ruby_4_1_difference?(source)

    :accepted_by_ruby_4_1
  end

  # Ruby's tree of a static literal has no `o`, so it cannot be compared. An
  # interpolated literal with `o` has a node of its own.
  test "the o option is recorded and agrees with Ruby for interpolated literals" do
    literals = Pbt.tuple(Pbt.constant_from(["/", "/"], ["%r{", "}"], ["%r<", ">"]), Pbt.array(Pbt.constant_from("a", "é", "\\d", "\\é", ".")),
      Pbt.boolean, KNOWN_OPTIONS)
    render = ->(((opening, closing), atoms, interpolated, options)) do
      "#{opening}#{atoms.join}#{"\#{x}" if interpolated}#{closing}#{(options - %w[n e s]).join}"
    end
    assert_property("regexp once", literals, render: render) do |source|
      check_once(source)
    end
  end

  test "an interpolated literal with o is parsed once by each parser" do
    parses = 0
    counting = Module.new do
      [:Error, :ParseError, :LexerError].each { |name| const_set(name, GeneratedRubyFrontend.const_get(name)) }
      define_singleton_method(:parse) do |source|
        parses += 1
        GeneratedRubyFrontend.parse(source)
      end
    end
    assert_equal(:accepted, check_once("/a\#{x}/o", frontend: counting))
    assert_equal(1, parses)
  end

  def check_once(source, frontend: GeneratedRubyFrontend)
    compare_source(source, frontend: frontend) do |reference, tree|
      literal = tree.statements.last
      expected = source.match?(/[\/}>][a-z]*o[a-z]*\z/)
      once = literal.once
      unless once == expected
        raise PropertyTesting::Failure.new("wrong once", expected: expected.to_s, actual: once.to_s)
      end
      compare_trees(reference, tree) if source.include?("\#{x}")
    end
  end
end
