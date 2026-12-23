# frozen_string_literal: true

require "json"
require "fileutils"
require "tmpdir"

require_relative "test_helper"
require_relative "generated_frontend_helper"
require_relative "../benchmark/compatibility"

class BenchmarkCompatibilityTest < Test::Unit::TestCase
  def test_source_encoding_comment_applies_to_string_literals
    source = "# encoding: US-ASCII\n[\"abstract_unit\", \"\\xFC\"]"
    normalizer = Compatibility::Normalizer.new
    expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
    actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

    assert_equal(expected, actual)
  end

  def test_normalizes_empty_string_and_utf8_symbol_metadata
    normalizer = Compatibility::Normalizer.new

    empty = "<<TEXT\nTEXT\n"
    expected_empty = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(empty).children.fetch(2))
    actual_empty = normalizer.arpaka(GeneratedRubyFrontend.parse(empty)).fetch(1).fetch(0)
    assert_equal expected_empty, actual_empty

    source = "$🚀 = 0"
    expected_symbol = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
    actual_symbol = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
    assert_equal expected_symbol, actual_symbol
  end

  def test_preserves_command_call_unary_plus_precedence
    normalizer = Compatibility::Normalizer.new
    source = "srand +big && $counter >> 1"
    expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
    actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
    assert_equal expected, actual
  end

  def test_compatibility_runner_normalizes_crlf_input
    normalizer = Compatibility::Normalizer.new
    source = "<<TEXT\r\none\r\ntwo\r\nTEXT\r\n"
    expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
    normalized_source = source.gsub("\r\n", "\n")
    actual = normalizer.arpaka(GeneratedRubyFrontend.parse(normalized_source)).fetch(1).fetch(0)

    assert_equal expected, actual
  end

  def test_begin_block_with_multiple_statements_matches_rubyvm
    normalizer = Compatibility::Normalizer.new
    sources = [
      <<~RUBY,
        BEGIN {
          def first
            1
          end
          def second
            2
          end
        }
        first
      RUBY
      "first\nBEGIN { 2 }"
    ]
    sources.each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source))

      assert_equal expected, actual, source
    end
  end

  def test_multiple_assignment_preserves_anonymous_rest
    normalizer = Compatibility::Normalizer.new
    ["first, * = values", "first, *, last = values", "* = values", "*, last = values"].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_legacy_octal_integer_literals
    normalizer = Compatibility::Normalizer.new
    ["0132", "0_132", "-077", "[0, 00, 0123, 123, 0.125, 0e2]"].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
    assert_raise(GeneratedRubyFrontend::LexerError) { GeneratedRubyFrontend.parse("019") }
  end

  def test_anonymous_rest_forwarding_preserves_positional_arguments
    normalizer = Compatibility::Normalizer.new
    ["def f(*); g(*); end", "def f(*, **); g(*, **); end", "def f(*); g(1, *); end"].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_destructured_method_parameters_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    source = "def f((first, second)); first; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_destructured_singleton_method_parameters_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    source = "def self.f((first, second)); first; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_destructured_singleton_method_parameters_resolve_outer_locals_in_blocks
    normalizer = Compatibility::Normalizer.new
    source = "def self.f((first, second)); values.each { |value| second&.include?(value) }; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_multiple_assignment_preserves_named_rest_and_post_targets
    normalizer = Compatibility::Normalizer.new
    ["first, *rest = values", "first, *rest, last = values", "*rest = values", "*rest, last = values"].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_block_destructured_rest_targets_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    source = "values.each { |(key, value), memo| memo }"
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
  end

  def test_regexp_character_classes_preserve_interpolation
    normalizer = Compatibility::Normalizer.new
    ['/a[#{value}]b/', '/[#{separator}] */n', '/[#{head}]#{tail}/', '/[\#{literal}]/'].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_interpolated_regexp_decodes_slash_delimiter_escapes
    normalizer = Compatibility::Normalizer.new
    [' /a\/#{value}/', '/#{value}\/tail/', '/[\/]#{value}/', '/\\\\\/#{value}/'].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
    regexp = GeneratedRubyFrontend.parse('/a\/#{value}/').statements.first
    assert_equal "a/", regexp.value.first
  end

  def test_interpolated_regexp_supports_shorthand_references
    normalizer = Compatibility::Normalizer.new
    source = %q{/^#$`\K(\S)/x}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
  end

  def test_repeated_defined_queries_preserve_logical_associativity
    normalizer = Compatibility::Normalizer.new
    [
      "defined?(@a) && @a && defined?(@b) && @b && check",
      "defined?(@a) || @a || defined?(@b) || @b || check",
      "defined?(@a) && (@a && defined?(@b))",
      "defined?(@a && @b) && check",
      "token != false && defined?(protect_against_forgery?) && protect_against_forgery? && (token || !defined?(embed_authenticity_token?) || embed_authenticity_token?)"
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_line_numbers_inside_interpolation
    normalizer = Compatibility::Normalizer.new
    ['"#{__LINE__}"', '/#{__LINE__}/', '%W[#{__LINE__}]', '"#{"#{__LINE__}"}"', "\"text\n\#{\n__LINE__}\""].each do |expression|
      source = "\n\n" + expression
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_static_string_interpolations_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    [
      '"foo#{"bar"}"',
      '"#{"foo"}"',
      '"prefix#{"middle"}suffix"'
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_normalizes_cached_static_interpolation_tags
    normalizer = Compatibility::Normalizer.new
    payload = [:bytes, "68656c6c6f", "UTF-8"]

    assert_equal [:string, payload],
      normalizer.normalize_cached_tree([:interpolated, [[:text, payload]]])
    assert_equal ["string", payload],
      normalizer.normalize_cached_tree(["interpolated", [["text", payload]]])
    assert_equal [:interpolated, [[:text, payload], [:interpolation, [:local_read, [:symbol, [:bytes, "76616c7565", "US-ASCII"]]]]]],
      normalizer.normalize_cached_tree([:interpolated, [[:text, payload], [:interpolation, [:local_read, [:symbol, [:bytes, "76616c7565", "US-ASCII"]]]]]])
  end

  def test_dynamic_string_interpolations_remain_interpolated
    normalizer = Compatibility::Normalizer.new
    [
      '"foo#{value}"',
      '"#{value}bar"'
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_static_array_splats_followed_by_arguments_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    [
      "system(*%w[bundle exec], plugin_path, *args, out: output)",
      "system(*%w[bundle install], out: output)"
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_static_array_splats_in_array_literals_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    [
      "VALUES = [head, *%w[first second]].freeze",
      "VALUES = [*heads, *%w[first second]].freeze"
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal expected, actual, source
    end
  end

  def test_no_space_splat_arguments_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    ['"Ruby".unpack *"ao"', '$ruby.object_id.coerce +2018', '->x { x +1 }'].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
    source = 's = ""; s *""'
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)), source

    source = 's = 1; ->x { x +1; s +3 }'
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)), source
  end

  def test_numbered_parameters_in_lambdas_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    ["-> { _1 }", "-> { _1 + _2 }"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal rubyvm, arpaka, source
    end
  end

  def test_lambdas_capture_outer_local_reads
    normalizer = Compatibility::Normalizer.new
    source = "i = 1; f = [[i]]; -> { f[0] }"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source))
  end

  def test_lambdas_resolve_implicit_it_reads
    normalizer = Compatibility::Normalizer.new
    source = "CONTEXT = -> { it }"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_singleton_class_bodies_do_not_capture_outer_block_locals
    normalizer = Compatibility::Normalizer.new
    source = "values.each { |singleton_class| class << singleton_class; singleton_class.send(:value); end }"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_empty_parenthesized_expression_is_nil
    normalizer = Compatibility::Normalizer.new
    source = "value = ()"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_receiver_case_equality_keeps_outer_ternary
    normalizer = Compatibility::Normalizer.new
    source = "String.===(value = 1) ? value : nil"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_unwraps_single_command_expression_arguments
    normalizer = Compatibility::Normalizer.new
    source = "defined? x = (abort exit exit!)"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_flattens_sequence_nodes_in_conditional_bodies
    normalizer = Compatibility::Normalizer.new
    source = "if condition; first; second; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_parenthesized_sequence_in_conditional_bodies
    normalizer = Compatibility::Normalizer.new
    ["(first; second) if condition", "begin first; second; end if condition"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
  end

  def test_for_targets_are_local_in_the_containing_postfix_if
    normalizer = Compatibility::Normalizer.new
    source = <<~RUBY
      begin
        for you, program in values
          use you
        end
        ultimate program
      end if you != program
    RUBY
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_for_targets_do_not_leak_into_a_sibling_unless_branch
    normalizer = Compatibility::Normalizer.new
    source = <<~RUBY
      begin
        a program unless for you, program in values
          use you
        end
      end if you != program
    RUBY
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_named_implicit_block_parameter_matches_rubyvm
    normalizer = Compatibility::Normalizer.new
    ["values.map { it }", "values.map { @it[+it] }", "it { it(it) { it } }"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal rubyvm, arpaka, source
    end
  end

  def test_top_level_local_reads_before_assignment_remain_bare_calls
    normalizer = Compatibility::Normalizer.new
    source = "*It = *it; it, it = it"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
    rubyvm = normalizer.rubyvm(tree.children.fetch(2))
    arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source))

    assert_equal rubyvm, arpaka
  end

  def test_program_name_is_a_global_variable_not_a_regexp_capture
    normalizer = Compatibility::Normalizer.new
    ["$0", "$0 = 'program'", "[$0, $1, $10]"].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_do_block_binds_to_command_outside_parenthesized_argument
    normalizer = Compatibility::Normalizer.new
    [
      "instrument :retry, options.slice(:error, :wait) do; work; end",
      "Rails.stub :root, Pathname.getwd() do; work; end",
      "test 'example' do; Rails.stub :root, Pathname.getwd do; work; end; end",
      "test 'example' do; Rails.stub :root, Pathname.getwd() do; work; end; end",
      "test 'example' do; outer inner() { work }; end",
      "items.each do; rows.sort_by { |i, _| i }.each do |row|; work; end; end",
      "outer(inner() do; work; end)",
      "outer inner() { work }"
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal expected, actual, source
    end
  end

  def test_normalizes_legacy_block_call_shape
    block_call = lambda do |members, values|
      klass = Class.new do
        define_singleton_method(:name) { "AST::BlockCall" }
        define_method(:members) { members }
        values.each { |name, value| define_method(name) { value } }
      end
      klass.new
    end
    parameters = Class.new do
      define_singleton_method(:name) { "AST::BlockParameters" }
      define_method(:members) { [:kind, :value] }
      define_method(:kind) { :none }
      define_method(:value) { nil }
    end.new

    normalizer = Compatibility::Normalizer.new
    legacy = block_call.call([:call, :body], call: nil, body: [])
    current = block_call.call([:call, :parameters, :body], call: nil, parameters: parameters, body: [])

    assert_equal normalizer.arpaka(current), normalizer.arpaka(legacy)
  end

  def test_splat_tail_keeps_positional_and_keyword_arguments_together
    normalizer = Compatibility::Normalizer.new
    source = "tag_string(name, *args, options, escape: escape)"
    expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source).children.fetch(2))
    actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

    assert_equal expected, actual
  end

  def test_normalizes_control_without_optional_value_field
    node = Class.new do
      define_singleton_method(:name) { "AST::Control" }
      define_method(:members) { [:kind] }
      define_method(:kind) { :break }
    end.new

    assert_equal [:control, [:symbol, [:bytes, "627265616b", "US-ASCII"]], nil],
      Compatibility::Normalizer.new.arpaka(node)
  end

  def test_normalizes_control_with_value_field
    node = Class.new do
      define_singleton_method(:name) { "AST::Control" }
      define_method(:members) { [:kind, :value] }
      define_method(:kind) { :return }
      define_method(:value) { nil }
    end.new

    assert_equal [:control, [:symbol, [:bytes, "72657475726e", "US-ASCII"]], nil],
      Compatibility::Normalizer.new.arpaka(node)
  end

  def test_preserves_block_and_method_argument_shapes
    normalizer = Compatibility::Normalizer.new
    [
      "def f(*args, **keywords, &block); end",
      "def f(required:, optional: 1); end",
      "items.each { |first, *rest, last| [first, rest, last] }",
      "items.each { |first:, **keywords, &block| [first, keywords, block] }"
    ].each do |source|
      rubyvm = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false).children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal rubyvm, arpaka, source
    end
  end

  def test_preserves_parenthesized_block_rest_parameters
    normalizer = Compatibility::Normalizer.new
    source = "request.cookies_rotations.signed.each do |(*secrets)|; options = secrets.extract_options!; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
    expected = normalizer.rubyvm(tree.children.fetch(2))
    actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

    assert_equal expected, actual
  end

  def test_preserves_super_call_forms
    normalizer = Compatibility::Normalizer.new
    [
      "def f; super; end",
      "def f; super(); end",
      "def f; super(1, *args, **keywords, &block); end",
      "def f; super { |value| value }; end"
    ].each do |source|
      rubyvm = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false).children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1)
      assert_equal [rubyvm], arpaka, source
    end
  end

  def test_does_not_normalize_a_call_to_a_symbol_literal
    runner = compatibility_runner
    call = [:call, nil, false, [:symbol, [:bytes, "6d6574686f64", "US-ASCII"]], []]
    symbol = [:symbol, [:bytes, "6d6574686f64", "US-ASCII"]]

    assert_equal [:mismatch, nil], runner.__send__(:compare_trees, call, symbol)
    assert_equal [:mismatch, nil], runner.__send__(:compare_trees, symbol, call)
  end

  def test_normalizes_legacy_regexp_literal_shape
    node = Class.new do
      define_singleton_method(:name) { "AST::RegexpLiteral" }
      define_method(:members) { [:value] }
      define_method(:value) { "foo" }
    end.new

    assert_equal [:regexp, "666f6f", 0, "UTF-8"],
      Compatibility::Normalizer.new.arpaka(node)
  end

  def test_normalizes_static_regexp_escapes_like_rubyvm
    normalizer = Compatibility::Normalizer.new
    ["%r{\\/}", "%r(foo\\/bar)"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
  end

  def test_preserves_binary_precedence_after_defined_expression
    normalizer = Compatibility::Normalizer.new
    source = "!defined?(value) || fallback"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_double_negated_defined_expression_precedence
    normalizer = Compatibility::Normalizer.new
    source = "!!defined?(value) && fallback"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_unless_defined_logical_condition
    normalizer = Compatibility::Normalizer.new
    source = "unless defined?(ActiveRecord) && defined?(FixtureSet); setup; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_singleton_method_required_arguments
    normalizer = Compatibility::Normalizer.new
    ["def self.===(other); other; end", "def self.f(a, b); [a, b]; end"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal rubyvm, arpaka, source
    end
  end

  def test_preserves_repeated_regexp_escape_backslashes
    normalizer = Compatibility::Normalizer.new
    source = "%r{\\\\/}"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_static_dregx_as_a_static_regexp
    normalizer = Compatibility::Normalizer.new
    node = RubyVM::AbstractSyntaxTree.parse("/#{'x'}\\//", keep_script_lines: false).children.fetch(2)

    assert_equal [:regexp, "782f", 0, "US-ASCII"], normalizer.rubyvm(node)
  end

  def test_normalizes_static_dregx_text_parts_like_arpaka
    normalizer = Compatibility::Normalizer.new
    source = %q{AUTH_SCHEME_REGEX = /^([0-9A-Za-z!\#$%&'*+\-.^_`|~]+)\s+/}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_splat_case_patterns
    normalizer = Compatibility::Normalizer.new
    source = "case name; when *Relation::MULTI_VALUE_METHODS; value; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_unwraps_single_statement_begin_expression_in_binary_operands
    normalizer = Compatibility::Normalizer.new
    source = "value = fallback || begin result if ready; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_nested_destructured_block_targets_match_rubyvm
    normalizer = Compatibility::Normalizer.new
    source = "values.each_with_object([[], {}]).with_index { |(c, (s, b)), i| [c, s, b, i] }"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_single_destructured_block_parameter
    normalizer = Compatibility::Normalizer.new
    source = "rows.map { |(value)| type.deserialize(value) }"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_unary_minus_exponent_precedence
    normalizer = Compatibility::Normalizer.new
    ["-2 ** 63", "(-2) ** 63", "-(2 ** 63)"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
  end

  def test_attaches_argument_receiver_blocks_to_the_outer_call
    normalizer = Compatibility::Normalizer.new
    source = 'tmp_yaml ["empty", "yml"], { "_fixture" => { "class_name" => "Foo" } }.to_yaml do |t| t end'
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_groups_arguments_after_dynamic_splats_like_rubyvm
    normalizer = Compatibility::Normalizer.new
    source = 'draw self.class.ffmpeg_path, *Shellwords.split(input), "-i", file.path, *Shellwords.split(output), "-", &block'
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_flattens_begin_statements_inside_block_bodies
    normalizer = Compatibility::Normalizer.new
    source = "fork do\n  before\n  begin\n    inside\n    after\n  end\n  finish\nend"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_hyphenated_global_variables
    normalizer = Compatibility::Normalizer.new
    source = "$-I.each do |path| path end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_hyphenated_global_variable_writes
    normalizer = Compatibility::Normalizer.new
    source = "$-v = $-w = false"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  # Each pattern runs at the top level, in a method and in a block, where
  # RubyVM represents captures and pinned locals with different nodes.
  def test_patterns_agree_with_rubyvm
    patterns = <<~'PATTERNS'.lines(chomp: true)
      [a, b, c]
      [a, b, c, d]
      [a, *, b]
      [a, *]
      [a, ]
      [a]
      [*r, b, c]
      [a, *r, b, c]
      [*, b, c, *]
      [*x, b, *y]
      a, b
      a, b, c
      a,
      a, *r
      *r, a
      *, a, *
      A
      A::B
      A::B::C
      ::A
      ::A::B
      A()
      A[]
      A(b)
      A[b, c, d]
      A(b, *c, d)
      A(*, b, *c)
      A::B[*, b, *]
      A::B::C(k:)
      ::A(b)
      (1 | 2)
      (A => n)
      A | B | nil
      A(b) => n
      [A => n, *]
      {}
      {k:}
      {k: 1, l:}
      {k:, **r}
      {k:, **nil}
      {**nil}
      {**r}
      {**}
      {"k": 1}
      {"k":}
      k: 1
      k:, l: A(m)
      {k: {l: [m, *n]}}
      %w[a b]
      %i[a b]
      %W[a b]
      %I[a b]
      "s"
      "s#{1}"
      :s
      /r/
      1..
      ..1
      1...2
      "a".."b"
      nil
      self
      true
      -1
      -> (v) { v }
      ^o
      ^@o
      ^$o
      ^(o + 1)
      [^o, ^o]
      x if x > 1
      [x, y] unless x == y
      {x:} if x
    PATTERNS
    patterns.each do |pattern|
      [
        "o = 0; case z; in #{pattern} then [x, n, r]; end",
        "def m(o); case z; in #{pattern} then 1; else 2; end; end",
        "o = 0; foo { |i| case z; in #{pattern} then [n, r]; end }"
      ].each { |source| assert_rubyvm_agreement(source) }
    end
  end

  def test_pattern_tests_and_pattern_assertions_agree_with_rubyvm
    ["a in b", "a => b", "a in [b, *c]", "a => A[b:]", "p(1) if a in {b:}"].each do |source|
      assert_rubyvm_agreement(source)
    end
  end

  def test_normalizes_pattern_match_expressions_as_boolean_cases
    normalizer = Compatibility::Normalizer.new
    source = "value in Integer"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_shorthand_instance_variable_interpolation_in_regexps
    normalizer = Compatibility::Normalizer.new
    source = %q{/\A#{file}:#@line\z/}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_shorthand_backreference_interpolation
    normalizer = Compatibility::Normalizer.new
    source = %q{"wrap_#$1"}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_shorthand_program_name_interpolation
    normalizer = Compatibility::Normalizer.new
    source = %q{"Usage: #$0"}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_shorthand_global_interpolation_in_strings
    normalizer = Compatibility::Normalizer.new
    source = %q{"prefix #$o.#$/"}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_special_global_interpolation_in_strings
    normalizer = Compatibility::Normalizer.new
    source = %q{?0?"\\\\#$&$|":""}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_dynamic_symbols_merge_static_string_parts
    normalizer = Compatibility::Normalizer.new
    source = %q{:"#{?c}h#{value}"}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_multiline_interpolation_preserves_statement_sequence
    normalizer = Compatibility::Normalizer.new
    source = %q{"#{ p
      s}"}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_end_data_marker_stops_frontend_parsing
    normalizer = Compatibility::Normalizer.new
    source = "puts 1\n__END__\nputs 2\n"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_shorthand_instance_interpolation_in_strings
    normalizer = Compatibility::Normalizer.new
    source = %q{"#@tmp/foo"}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_attaches_do_blocks_to_the_outer_call_but_keeps_brace_blocks_as_arguments
    normalizer = Compatibility::Normalizer.new
    [
      "def f\n" \
        "  yaml1 = \"leaky\"\n" \
        "  yaml2 = \"curious\"\n" \
        "  tmp_yaml [\"leaky\", \"yml\"], yaml1 do |t1|\n" \
        "  tmp_yaml [\"curious\", \"yml\"], yaml2 do |t2|\n" \
        "    t2\n" \
        "  end\n" \
        "  end\n" \
        "end",
      "def f\n" \
        "  items.each do\n" \
        "    assert_no_difference object.num do\n" \
        "      work\n" \
        "    end\n" \
        "  end\n" \
        "end",
      "def f\n" \
        "  items.each do\n" \
        "    assert_no_changes object.num do\n" \
        "      work\n" \
        "    end\n" \
        "  end\n" \
        "end",
      "def f\n" \
        "  wrapper do\n" \
        "    travel_to 5.minutes.ago do\n" \
        "      work\n" \
        "    end\n" \
        "  end\n" \
        "end",
      "instance.change_table Astronaut.table_name do |table| table end",
      "pubsub.subscribe(broadcasting, handler, lambda do; work; end)",
      "Sneakers.const_set(worker_klass, Class.new(JobWrapper) do; from_queue q; end)",
      "AuditLog.create(3.times.map do; work; end)",
      "instrument :preview, key: blob.key do; capture; end",
      "def f\n" \
        "  patterns.each do |pattern|\n" \
        "    assert_raise Error, pattern.inspect do\n" \
        "      work\n" \
        "    end\n" \
        "  end\n" \
        "end",
      'outer inner() { work }'
    ].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
  end

  def test_normalizes_static_interpolated_strings_as_strings
    normalizer = Compatibility::Normalizer.new
    source = '"hello"'
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
    node = Class.new do
      define_singleton_method(:name) { "AST::InterpolatedString" }
      define_method(:members) { [:parts] }
      define_method(:parts) { ["hello"] }
    end.new

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(node)
    assert_equal [:string, [:bytes, "68656c6c6f", "UTF-8"]],
      normalizer.rubyvm(tree.children.fetch(2))
  end

  def test_normalizes_legacy_splat_array_value_as_an_array
    node = Class.new do
      define_singleton_method(:name) { "AST::Splat" }
      define_method(:members) { [:value] }
      define_method(:value) { [Class.new do
        define_singleton_method(:name) { "AST::Literal" }
        define_method(:members) { [:value] }
        define_method(:value) { 1 }
      end.new] }
    end.new

    assert_equal [:splat, [:array, [[:integer, 1]]]],
      Compatibility::Normalizer.new.arpaka(node)
  end

  def test_normalizes_case_and_rescue_shapes_as_a_single_ast_family
    normalizer = Compatibility::Normalizer.new
    [
      "case value; when Hash; 1; else 2; end",
      "raise FirstError rescue raise SecondError",
      "begin; raise FirstError; rescue SecondError; 1; end"
    ].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
      assert_equal rubyvm, arpaka, source
    end
  end

  def test_preserves_explicit_nil_case_when_bodies
    normalizer = Compatibility::Normalizer.new
    [
      "def f; case options; when FalseClass; nil; end; end",
      "def f; result = case options; when FalseClass; nil; end; end"
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal expected, actual, source
    end
  end

  def test_preserves_explicit_nil_case_when_bodies_in_lambdas
    normalizer = Compatibility::Normalizer.new
    [
      "-> { case options; when FalseClass; nil; end }",
      "foo do; case options; when FalseClass; nil; end; end"
    ].each do |source|
      expected = normalizer.rubyvm(RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false).children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal expected, actual, source
    end
  end

  def test_does_not_normalize_bare_rescue_as_a_rescue_modifier
    normalizer = Compatibility::Normalizer.new
    [
      "def f; raise FirstError rescue raise SecondError; end",
      "def f\n  raise FirstError\nrescue\n  raise SecondError\nend"
    ].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal rubyvm, arpaka, source
    end
  end

  def test_normalizes_multiline_bare_rescue_shape_as_rubyvm_modifier
    normalizer = Compatibility::Normalizer.new
    source = "begin i=STDIN.read_nonblock(1000);;rescue\nIO::WaitReadable;i=nil;end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_multiline_ternary_rescue_as_a_full_rescue
    normalizer = Compatibility::Normalizer.new
    source = "values.map { |value| (((time = Time.iso8601(value)) > Time.now) ? time.to_i:\n$')rescue nil }"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_attaches_gsub_block_after_character_multiplication
    normalizer = Compatibility::Normalizer.new
    source = %q{?.. *(b.size).gsub(/./) { b }.rstrip}
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_parses_receiver_operator_method_with_adjacent_argument
    normalizer = Compatibility::Normalizer.new
    source = "l=[]; def l.-a; a; end; def l.+a; a; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source))
  end

  def test_normalizes_receiver_minus_call_before_unary_minus
    normalizer = Compatibility::Normalizer.new
    source = "Description from Ky.\n----------\nWhat"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_long_unary_chains_before_date_like_binary_expressions
    normalizer = Compatibility::Normalizer.new
    source = "Description from Ky.\n----------\nWhat\n\nDemo\n----------\n\n    2020-03-25"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source))
  end

  def test_preserves_unary_float_after_a_conditional_separator
    normalizer = Compatibility::Normalizer.new
    source = "How to Get Demo Started if not for path in ENV\n-\n1.1\nnext __LINE__\nend"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_normalizes_terminal_nil_in_rescue_body_conditionals
    normalizer = Compatibility::Normalizer.new
    source = "def f; if object; object; elsif condition; nil; else; value; end; rescue NameError; nil; end"
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

    assert_equal normalizer.rubyvm(tree.children.fetch(2)),
      normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)
  end

  def test_preserves_terminal_nil_for_methods_with_arguments
    normalizer = Compatibility::Normalizer.new
    [
      "def f(argument); nil; end",
      "def method_missing(...)\n  nil\nend",
      "def f(*)\n  nil\nend"
    ].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
  end

  def test_normalizes_nil_ternary_branches_as_empty_bodies
    normalizer = Compatibility::Normalizer.new
    [
      "def f(argument); condition ? value : nil; end",
      "def f(argument); condition ? nil : value; end",
      "def f(argument); @value = condition ? value : nil; end",
      "values.map { |value| condition ? nil : value }"
    ].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)

      assert_equal normalizer.rubyvm(tree.children.fetch(2)),
        normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0), source
    end
  end

  def test_normalizes_qualified_declaration_names_like_arpaka
    tree = RubyVM::AbstractSyntaxTree.parse("class ActionCable::Loader; end", keep_script_lines: false)
    normalized = Compatibility::Normalizer.new.rubyvm(tree.children.fetch(2))

    assert_equal :constant, normalized.fetch(1).fetch(0)
    assert_equal [:symbol, [:bytes, "4c6f61646572", "US-ASCII"]], normalized.fetch(1).fetch(1)
  end

  def test_normalizes_qualified_expression_names_like_arpaka
    normalizer = Compatibility::Normalizer.new
    ["Zeitwerk::Loader", "Zeitwerk::Loader.eager_load_all", "ActionCable::Server::Base"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      normalized = normalizer.rubyvm(tree.children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal normalized, actual, source
    end
  end

  def test_normalizes_shorthand_pattern_bindings_inside_blocks
    normalizer = Compatibility::Normalizer.new
    [
      "assert_pattern { @params => { person: }; person }",
      "assert_pattern { @params => { person: { age:, **rest } }; [age, rest] }"
    ].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      expected = normalizer.rubyvm(tree.children.fetch(2))
      actual = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal expected, actual, source
    end
  end

  def test_compares_final_constant_of_qualified_path_with_constant
    runner = compatibility_runner
    constant = [:constant, [:symbol, [:bytes, "42617365", "US-ASCII"]]]
    qualified = [:constant_path,
      [:constant, [:symbol, [:bytes, "416374696f6e4361626c65", "US-ASCII"]]],
      constant.fetch(1)]

    assert_equal [:match, nil], runner.__send__(:compare_trees, constant, qualified)
    assert_equal [:match, nil], runner.__send__(:compare_trees, qualified, constant)
  end

  def test_compares_constant_path_after_json_boundary
    runner = compatibility_runner
    rubyvm = [:constant, [:symbol, [:bytes, "4c6f61646572", "US-ASCII"]]]
    arpaka = ["constant_path", ["constant", ["symbol", ["bytes", "416374696f6e4361626c65", "US-ASCII"]]],
      ["symbol", ["bytes", "4c6f61646572", "US-ASCII"]]]

    assert_equal [:match, nil], runner.__send__(:compare_trees, rubyvm, arpaka)
    assert_equal [:match, nil], runner.__send__(:compare_trees, arpaka, rubyvm)
  end

  def test_compares_nested_qualified_paths_by_their_receivers
    runner = compatibility_runner
    base = [:constant, [:symbol, [:bytes, "416374696f6e4361626c65", "US-ASCII"]]]
    server = [:constant_path, base, [:symbol, [:bytes, "536572766572", "US-ASCII"]]]
    nested = [:constant_path, server, [:symbol, [:bytes, "42617365", "US-ASCII"]]]
    other = [:constant_path, base, [:symbol, [:bytes, "4f74686572", "US-ASCII"]]]

    assert_equal [:mismatch, nil], runner.__send__(:compare_trees, nested, other)
  end

  def test_preserves_qualified_constant_write_receivers
    normalizer = Compatibility::Normalizer.new
    ["A::B = 1", "A::B::C = 1", "::A::B = 1"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal arpaka, rubyvm, source
    end
  end

  def test_preserves_operator_assignment_variable_kinds
    normalizer = Compatibility::Normalizer.new
    ["@value += 1", "@@value += 1", "$value += 1", "Value += 1",
      "@value ||= 1", "@@value ||= 1", "$value ||= 1", "Value ||= 1"].each do |source|
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      rubyvm = normalizer.rubyvm(tree.children.fetch(2))
      arpaka = normalizer.arpaka(GeneratedRubyFrontend.parse(source)).fetch(1).fetch(0)

      assert_equal rubyvm, arpaka, source
    end
  end

  def test_does_not_flatten_nested_qualified_path_to_constant
    runner = compatibility_runner
    base = [:constant, [:symbol, [:bytes, "416374696f6e4361626c65", "US-ASCII"]]]
    nested = [:constant_path,
      [:constant_path, base, [:symbol, [:bytes, "536572766572", "US-ASCII"]]],
      [:symbol, [:bytes, "42617365", "US-ASCII"]]]
    constant = [:constant, [:symbol, [:bytes, "42617365", "US-ASCII"]]]

    assert_equal [:mismatch, nil], runner.__send__(:compare_trees, nested, constant)
    assert_equal [:mismatch, nil], runner.__send__(:compare_trees, constant, nested)
  end

  def test_accepts_rubyvm_single_pair_hash_for_a_bare_keyword_argument
    runner = compatibility_runner
    pair = [:pair, [:symbol, [:bytes, "6e616d65", "US-ASCII"]], [:integer, 1]]
    hash = [:hash, [pair]]

    assert_equal [:accepted_mismatch, "$"],
      runner.__send__(:compare_trees,
        [:call, nil, false, [:symbol, [:bytes, "666f6f", "US-ASCII"]], [hash]],
        [:call, nil, false, [:symbol, [:bytes, "666f6f", "US-ASCII"]], [pair]])
  end

  def test_accepts_rubyvm_terminal_nil_body_variant
    runner = compatibility_runner

    assert_equal [:accepted_mismatch, "$"],
      runner.__send__(:compare_trees, [], [[:literal, nil]])
  end

  def test_does_not_treat_an_explicit_hash_literal_as_a_pair_argument
    runner = compatibility_runner
    pair = [:pair, [:symbol, [:bytes, "6e616d65", "US-ASCII"]], [:integer, 1]]
    hash = [:hash, [pair]]

    assert_equal [:mismatch, nil], runner.__send__(:compare_trees, hash, pair)
  end

  def assert_rubyvm_agreement(source)
    tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
    expected = Compatibility::Normalizer.new.rubyvm(tree.children.fetch(2))
    expected = [:sequence, [expected]] unless expected.first == :sequence
    actual = Compatibility::Normalizer.new.arpaka(GeneratedRubyFrontend.parse(source))
    assert_equal(expected, actual, source)
  end

  def compatibility_runner
    Compatibility::Runner.new(ruby_source: nil, corpora: [["test", __FILE__]], frontend: __FILE__)
  end

  def omit_ractor_test
    omit "Ractor compatibility tests are opt-in; set ARPAKA_RUN_RACTOR_TESTS=1" unless
      ENV["ARPAKA_RUN_RACTOR_TESTS"] == "1"
  end

  def test_ractor_checks_fixture_with_pre_generated_frontend
    omit_ractor_test
    ruby_source = File.expand_path("../vendor/ruby", __dir__)
    Dir.mktmpdir("compatibility-test-") do |directory|
      frontend = File.join(directory, "frontend.rb")
      reference = File.join(directory, "reference.jsonl")
      source_files = %w[basic_match.rb splat.rb].map do |name|
        File.expand_path("../benchmark/fixtures/#{name}", __dir__)
      end
      corpus = File.join(directory, "corpus")
      FileUtils.mkdir_p(corpus)
      source_files.each { |path| FileUtils.cp(path, corpus) }

      File.write(frontend, Arpaka.generate(
        ruby_source: ruby_source, class_name: "CompatibilityFrontend"))
      records = source_files.map do |source_file|
        source = File.binread(source_file).force_encoding(Encoding::UTF_8)
        tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
        normalized = Compatibility::Normalizer.new.rubyvm(tree.children.fetch(2))
        normalized = [:sequence, normalized.nil? ? [] : [normalized]] unless normalized.is_a?(Array) && normalized.first == :sequence
        {
          "type" => "reference", "corpus" => "fixture", "path" => File.basename(source_file),
          "sha256" => Digest::SHA256.hexdigest(source), "status" => "ok",
          "elapsed_seconds" => 0.0, "tree" => normalized
        }
      end
      File.write(reference, records.map { |record| JSON.generate(record) }.join("\n") + "\n")

      results, = Compatibility::Runner.new(
        ruby_source: ruby_source,
        corpora: [["fixture", corpus]],
        frontend: frontend,
        reference_cache: reference,
        parallel: :ractor,
        threads: 2
      ).run

      assert_equal source_files.length, results.length
      results.each do |result|
        assert_not_include %w[parse_failure timeout error], result.fetch("status")
        assert_equal "ok", result.fetch("outcomes").fetch("arpaka").fetch("status")
      end
    end
  end

  def test_thread_checks_namespaced_pre_generated_frontend
    ruby_source = File.expand_path("../vendor/ruby", __dir__)
    Dir.mktmpdir("compatibility-test-") do |directory|
      frontend = File.join(directory, "frontend.rb")
      reference = File.join(directory, "reference.jsonl")
      source_file = File.expand_path("../benchmark/fixtures/basic_match.rb", __dir__)
      corpus = File.join(directory, "corpus")
      FileUtils.mkdir_p(corpus)
      FileUtils.cp(source_file, File.join(corpus, "basic_match.rb"))

      class_name = "A::B::Parser"
      File.write(frontend, Arpaka.generate(ruby_source: ruby_source, class_name: class_name))
      source = File.binread(source_file).force_encoding(Encoding::UTF_8)
      tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      normalized = Compatibility::Normalizer.new.rubyvm(tree.children.fetch(2))
      normalized = [:sequence, normalized.nil? ? [] : [normalized]] unless normalized.is_a?(Array) && normalized.first == :sequence
      File.write(reference, JSON.generate(
        "type" => "reference", "corpus" => "fixture", "path" => "basic_match.rb",
        "sha256" => Digest::SHA256.hexdigest(source), "status" => "ok",
        "elapsed_seconds" => 0.0, "tree" => normalized) + "\n")

      results, = Compatibility::Runner.new(
        ruby_source: ruby_source,
        corpora: [["fixture", corpus]],
        frontend: frontend,
        frontend_class: class_name,
        reference_cache: reference,
        parallel: :thread,
        threads: 2
      ).run

      assert_equal ["match"], results.map { |result| result.fetch("status") }
      assert_equal "ok", results.first.fetch("outcomes").fetch("arpaka").fetch("status")
    end
  end

  def test_ractor_frontend_class_resolution_matches_thread_frontend
    omit_ractor_test
    ruby_source = File.expand_path("../vendor/ruby", __dir__)
    source = <<~RUBY
      class ActionCable::Loader
        def initialize(path = "")
          @path = path + "日本語"
        end

        def load
          ActionCable::Server::Base.new(@path)
        end
      end
    RUBY
    Dir.mktmpdir("compatibility-test-") do |directory|
      frontend = File.join(directory, "frontend.rb")
      file = File.join(directory, "loader.rb")
      reference = File.join(directory, "reference.jsonl")
      corpus = File.join(directory, "corpus")
      FileUtils.mkdir_p(corpus)
      File.write(frontend, Arpaka.generate(
        ruby_source: ruby_source, class_name: "CompatibilityFrontend"))
      File.write(file, source)
      FileUtils.cp(file, File.join(corpus, "loader.rb"))
      normalized = Compatibility::Normalizer.new.rubyvm(
        RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false).children.fetch(2))
      normalized = [:sequence, normalized.nil? ? [] : [normalized]] unless normalized.is_a?(Array) && normalized.first == :sequence
      File.write(reference, JSON.generate(
        "type" => "reference", "corpus" => "fixture", "path" => "loader.rb",
        "sha256" => Digest::SHA256.hexdigest(source), "status" => "ok", "tree" => normalized) + "\n")

      results = %i[thread ractor].map do |parallel|
        Compatibility::Runner.new(
          ruby_source: ruby_source, corpora: [["fixture", corpus]], frontend: frontend,
          reference_cache: reference, parallel: parallel, threads: 1).run.first
      end

      assert_equal results.fetch(0).map { |result| result.fetch("status") },
        results.fetch(1).map { |result| result.fetch("status") }
      assert_equal results.fetch(0).first.fetch("outcomes").fetch("arpaka").fetch("status"),
        results.fetch(1).first.fetch("outcomes").fetch("arpaka").fetch("status")
      assert_equal results.fetch(0).first.fetch("difference", nil), results.fetch(1).first.fetch("difference", nil)
    end
  end
end
