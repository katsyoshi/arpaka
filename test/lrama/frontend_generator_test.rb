# frozen_string_literal: true

require "test_helper"
require_relative "../../tool/external_sources"
require_relative "../generated_frontend_helper"
require "arpaka/cli"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"
require "erb"

class FrontendGeneratorTest < Test::Unit::TestCase
  include CapturedWarnings

  def recorded_grammars
    [RUBY_SOURCE, RUBY_4_0_SOURCE, RUBY_4_1_SOURCE].map { |source| File.join(source, "parse.y") } +
      %w[ruby_3_3 ruby_3_4].map { |name| ExternalSources.path(name) || omit("Run rake test:sources") }
  end

  # Adds a rule before the others of `expr` and exchanges those of `and` and `or`.
  def generate_with_exchanged_rules(path)
    lines = File.readlines(path)
    first = lines.index { |line| line.start_with?("expr") && line.include?(": command_call") }
    conjunction = (first...lines.length).find { |index| lines[index].include?("keyword_and") }
    disjunction = (conjunction...lines.length).find { |index| lines[index].include?("keyword_or") }
    following = (disjunction + 1...lines.length).find { |index| lines[index].lstrip.start_with?("|") }
    changed = lines[0..first] + ["| keyword_BEGIN keyword_END\n"] + lines[first + 1...conjunction] +
      lines[disjunction...following] + lines[conjunction...disjunction] + lines[following..]
    Dir.mktmpdir do |directory|
      changed_path = File.join(directory, "parse.y")
      File.write(changed_path, changed.join)
      capture_warnings { Arpaka.generate(parse_y: changed_path) }
    end
  end

  def generated_source
    self.class.instance_variable_get(:@source) ||
      self.class.instance_variable_set(:@source,
        Arpaka.generate(ruby_source: RUBY_SOURCE, class_name: "StandaloneRuby"))
  end

  test "one relocated file parses without gems, Box, or source files" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "frontend.rb")
      File.write(path, generated_source)
      script = <<~'RUBY'
        require File.expand_path("frontend.rb")
        abort "Box enabled" if Ruby::Box.enabled?
        abort "unexpected dependency" if defined?(Arpaka) || defined?(Lrama)
        tree = StandaloneRuby.parse("a = 1\na + 2")
        abort "wrong AST" unless tree.statements.last.left.name == :a
        abort "leaked state" unless StandaloneRuby.parse("a").statements.first.is_a?(StandaloneRuby::AST::BareCall)
        abort "token API is public" if StandaloneRuby.respond_to?(:parse_tokens)
        begin
          StandaloneRuby.parse('"unterminated', filename: "broken.rb")
          abort "missing lexer error"
        rescue StandaloneRuby::LexerError => error
          abort error.message unless error.message.include?("broken.rb:1:")
        end
      RUBY
      output, error, result = Open3.capture3(
        { "RUBY_BOX" => nil, "RUBYOPT" => nil, "RUBYLIB" => nil },
        RbConfig.ruby, "--disable-gems", "-e", script, chdir: directory)
      assert_predicate(result, :success?, output + error)
    end
  end

  test "independent generated classes coexist without Box" do
    namespace = Module.new
    namespace.module_eval(generated_source)
    namespace.module_eval(Arpaka.generate(ruby_source: RUBY_SOURCE, class_name: "OtherRuby"))
    first = namespace.const_get(:StandaloneRuby)
    second = namespace.const_get(:OtherRuby)
    assert_not_equal(first::AST::Program, second::AST::Program)
    assert_equal(2, second.parse("2").statements.first.value)
    assert_equal(1, first.parse("1").statements.first.value)
  end

  test "each Action is defined once" do
    source = File.read(File.expand_path("../../lib/arpaka/ruby/actions.rb", __dir__))
    ids = source.scan(/\b(\d+) => \["/).flatten
    assert_equal(Arpaka::Ruby::Actions::ACTIONS.length, ids.length)
    assert_equal([], ids.tally.select { |_id, count| count > 1 }.keys)
  end

  test "generated frontends load and parse without Ruby warnings" do
    sources = [{ ruby_source: RUBY_SOURCE }, { ruby_source: RUBY_4_1_SOURCE }, *%w[ruby_3_3 ruby_3_4].map do |name|
      { parse_y: ExternalSources.path(name) || omit("Run rake test:sources") }
    end]
    Dir.mktmpdir do |directory|
      sources.each do |source|
        path = File.join(directory, "frontend.rb")
        File.write(path, Arpaka.generate(**source, class_name: "WarningFrontend"))
        code = 'require ARGV.fetch(0); WarningFrontend.parse_with_locations("a, *b = 1; f { |x| /x/ }")'
        output, status = Open3.capture2e({ "RUBY_BOX" => nil, "RUBYOPT" => nil }, RbConfig.ruby, "-w", "-e", code, path)
        assert_equal(["", true], [output, status.success?], source.to_s)
      end
    end
  end

  test "namespaced generated classes define namespaces and compile returns the class" do
    class_name = "A::B::Parser"
    source = Arpaka.generate(ruby_source: RUBY_SOURCE, class_name: class_name)
    assert_include(source, "module A")
    assert_include(source, "module B")
    assert_include(source, "class Parser")

    host = Module.new
    host.module_eval(source)
    generated = host.const_get(:A).const_get(:B).const_get(:Parser)
    assert_equal("Parser", generated.name.split("::").last)
    assert_equal(42, generated.parse("42").statements.first.value)

    frontend = Arpaka.compile(ruby_source: RUBY_SOURCE, class_name: class_name)
    assert_equal(class_name, frontend.name)
    assert_equal(42, frontend.parse("42").statements.first.value)
    assert_false(Object.const_defined?(:A, false))
  end

  test "namespaced frontend preserves nested definition occurrences" do
    frontend = Arpaka.compile(ruby_source: RUBY_SOURCE,
      class_name: "DefinitionBaseline::RubyFrontend")
    ast = frontend::AST
    tree = frontend.parse(<<~RUBY)
      module Outer
        class Inner < Base
          def instance_method
            1
          end

          def self.singleton_method
            2
          end
        end

        class Inner < OtherBase
          def reopened
            3
          end
        end
      end
    RUBY

    outer = tree.statements.fetch(0)
    assert_instance_of(ast::ModuleDef, outer)
    assert_equal(:Outer, outer.name)

    first_class, reopened_class = outer.body
    assert_equal(:Inner, first_class.name)
    assert_equal(ast::Variable.new(:constant, :Base), first_class.superclass)
    assert_equal(
      [ast::Def.new(:instance_method, [], [ast::Literal.new(1)]),
       ast::SingletonMethodDef.new(ast::Self.new, :singleton_method, [], [ast::Literal.new(2)])],
      first_class.body
    )

    assert_equal(:Inner, reopened_class.name)
    assert_equal(ast::Variable.new(:constant, :OtherBase), reopened_class.superclass)
    assert_equal([ast::Def.new(:reopened, [], [ast::Literal.new(3)])], reopened_class.body)
    assert_equal("DefinitionBaseline::RubyFrontend", frontend.name)
  end

  test "generation is deterministic and preserves provenance and notices" do
    assert_equal(generated_source, Arpaka.generate(ruby_source: RUBY_SOURCE, class_name: "StandaloneRuby"))
    assert_include(generated_source, "parse.y SHA256:")
    assert_include(generated_source, "Yukihiro Matsumoto")
    assert_include(generated_source, "Redistribution and use in source and binary forms")
  end

  test "generated frontend stays within its size budget" do
    # Keep the generated frontend near half the size of the unpruned metadata output.
    assert_operator(generated_source.bytesize, :<, 225_000)
  end

  test "generated builder retains unsupported rule metadata without supported rules" do
    rules = [
      { "id" => 1, "rule" => "supported: x", "line" => 10, "status" => "ported" },
      { "id" => 7, "rule" => "unsupported: y", "line" => 20, "status" => "unsupported" }
    ]
    template = File.read(File.expand_path("../../lib/arpaka/ruby/runtime/detailed/builder.rb.erb", __dir__))
    builder_source = ERB.new(template, trim_mode: "-").result_with_hash(
      rules: rules, runtime: {})
    namespace = Module.new
    namespace.const_set(:UnsupportedSyntax, Class.new(StandardError) do
      attr_reader :rule, :line

      def initialize(rule, line)
        @rule, @line = rule, line
      end
    end)
    namespace.module_eval(builder_source)
    builder = namespace.const_get(:Builder, false).new
    error = assert_raise(namespace::UnsupportedSyntax) { builder.unsupported(7) }
    assert_equal("unsupported: y", error.rule)
    assert_equal(20, error.line)
    assert_not_include(builder_source, "supported: x")
    assert_include(builder_source, "unsupported: y")
    assert_raise(KeyError) { builder.unsupported(1) }
    assert_raise(KeyError) { builder.unsupported(-1) }
  end

  test "missing inputs and invalid class names produce generation errors" do
    invalid_names = {
      "A::b" => "component 2 must start with an uppercase letter",
      "A:::B" => "component 2 is empty",
      "A::1" => "component 2 must start with an uppercase letter",
      "A::" => "component 2 is empty",
      "::A::B" => "component 1 is empty",
      "parser" => "component 1 must start with an uppercase letter",
      "" => "component 1 is empty"
    }
    invalid_names.each do |class_name, message|
      error = assert_raise(Arpaka::Error) { Arpaka.generate(ruby_source: RUBY_SOURCE, class_name: class_name) }
      assert_include(error.message, message)
    end
    Dir.mktmpdir do |directory|
      error = assert_raise(Arpaka::Error) { Arpaka.generate(ruby_source: directory) }
      assert_include(error.message, "parse.y")
    end
  end

  test "changed upstream input is accepted when actions still match" do
    Dir.mktmpdir do |directory|
      FileUtils.cp_r(File.join(RUBY_SOURCE, "."), directory)
      File.open(File.join(directory, "parse.y"), "a") { |file| file.puts("/* changed */") }
      assert_nothing_raised { Arpaka.generate(ruby_source: directory) }
    end
  end

  test "Actions follow their rules when the grammar has other rule numbers" do
    recorded_grammars.each do |path|
      source, warnings = generate_with_exchanged_rules(path)
      namespace = Module.new
      namespace.module_eval(source)
      ast = namespace::RubyParser::AST
      operands = [ast::BareCall.new(:a), ast::BareCall.new(:b)]
      assert_equal([ast::Binary.new(:and, *operands)], namespace::RubyParser.parse("a and b").statements, path)
      assert_equal([ast::Binary.new(:or, *operands)], namespace::RubyParser.parse("a or b").statements, path)
      assert_equal([ast::Unary.new(:!, operands.first)], namespace::RubyParser.parse("not a").statements, path)
      assert_equal(1, warnings.lines.grep(/no Action for the rule `expr: .*BEGIN.*END/).length, warnings)
      error = assert_raise(namespace::RubyParser::UnsupportedSyntax) { namespace::RubyParser.parse("BEGIN END") }
      assert_match(/\Aexpr: .*BEGIN.*END/, error.rule)
    end
  end

  test "recorded grammars have an Action or a known gap for every rule" do
    recorded_grammars.each do |path|
      source, warnings = capture_warnings { Arpaka.generate(parse_y: path) }
      assert_empty(warnings, path)
      namespace = Module.new
      namespace.module_eval(source)
      ["$1 += 2", "$1 += foo 2"].each do |code|
        assert_raise(namespace::RubyParser::UnsupportedSyntax, path) { namespace::RubyParser.parse(code) }
      end
    end
  end

  test "recorded rules are those of the recorded grammars" do
    { "ruby_3_3" => "ruby-3.3", "ruby_3_4" => "ruby-3.4" }.each do |name, profile_name|
      path = ExternalSources.path(name) || omit("Run rake test:sources")
      profile = Arpaka::Ruby::Profile.send(:load, "profiles/#{name}.rb", profile_name)
      recorded = JSON.parse(File.read(File.expand_path("../../lib/arpaka/ruby/#{profile.fetch("recorded_rules")}", __dir__)))
      _, inventory = Arpaka::Ruby::Grammar.load_parse_y(path)
      assert_equal(inventory.map { |rule| rule.slice("id", "lhs", "rhs") }, recorded, name)
    end
  end

  test "removes the token IDs of CRuby from token declarations" do
    source = "%token tPOW RUBY_TOKEN(POW) \"**\"\n%token <id> tANDDOT\tRUBY_TOKEN(ANDDOT) \"&.\"\nRUBY_TOKEN(POW)\n"
    assert_equal("%token tPOW  \"**\"\n%token <id> tANDDOT\t \"&.\"\nRUBY_TOKEN(POW)\n",
      Arpaka::Ruby::Grammar.remove_token_ids(source))
  end

  test "generates the same parser from a source tree and from parse.y" do
    tree = Arpaka.generate(ruby_source: RUBY_SOURCE)
    file = Arpaka.generate(parse_y: File.join(RUBY_SOURCE, "parse.y"))
    profile = /^# Ruby source profile: .*$/
    assert_equal(tree.sub(profile, ""), file.sub(profile, ""))
  end

  test "generates from parse.y without the source tree" do
    source = Arpaka.generate(parse_y: File.join(RUBY_SOURCE, "parse.y"), class_name: "StandaloneRuby")
    assert_include(source, "class StandaloneRuby")
    assert_include(source, "Ruby source profile: parse.y only")
    assert_include(source, "Redistribution and use in source and binary forms")
  end

  test "CLI requires output and handles help" do
    out, err = StringIO.new, StringIO.new
    assert_equal(0, Arpaka::CLI.run(["--help"], out: out, err: err))
    assert_include(out.string, "--ruby-source")
    assert_equal(1, Arpaka::CLI.run(["generate", "--ruby-source", RUBY_SOURCE], out: out, err: err))
    assert_include(err.string, "--output")
  end

  test "CLI writes complete output and requires force to replace it" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "frontend.rb")
      args = ["generate", "--ruby-source", RUBY_SOURCE, "--class-name", "CliRuby", "--output", path]
      out, err = StringIO.new, StringIO.new
      assert_equal(0, Arpaka::CLI.run(args, out: out, err: err), err.string)
      assert_include(File.read(path), "class CliRuby")
      File.write(path, "existing\n")
      assert_equal(1, Arpaka::CLI.run(args, out: out, err: err))
      assert_equal("existing\n", File.read(path))
      assert_equal(0, Arpaka::CLI.run(args + ["--force"], out: out, err: err), err.string)
      assert_include(File.read(path), "class CliRuby")
      File.write(path, "keep on failure\n")
      bad = ["generate", "--ruby-source", directory, "--output", path, "--force"]
      assert_equal(1, Arpaka::CLI.run(bad, out: out, err: err))
      assert_equal("keep on failure\n", File.read(path))
    end
  end

  test "CLI writes namespaced frontend definitions" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "frontend.rb")
      out, err = StringIO.new, StringIO.new
      args = ["generate", "--ruby-source", RUBY_SOURCE, "--class-name", "A::B::Parser", "--output", path]

      assert_equal(0, Arpaka::CLI.run(args, out: out, err: err), err.string)
      source = File.read(path)
      assert_include(source, "module A")
      assert_include(source, "module B")
      assert_include(source, "class Parser")
    end
  end

  test "compile returns a source parsing frontend and isolates names" do
    frontend = Arpaka.compile(ruby_source: RUBY_SOURCE, class_name: "IsolatedRuby")
    assert_equal(42, frontend.parse("42").statements.first.value)
    assert_false(Object.const_defined?(:IsolatedRuby, false))
    assert_false(Arpaka.respond_to?(:parse))
    assert_false(Lrama::Ruby.respond_to?(:parse))
  end

  test "public API delegates to the Ruby frontend" do
    options = { parse_y: File.join(RUBY_SOURCE, "parse.y"), class_name: "DelegatedRuby" }
    assert_equal(Arpaka::Ruby.generate(**options), Arpaka.generate(**options))

    frontend = Arpaka::Ruby.compile(**options)
    assert_equal(42, frontend.parse("42").statements.first.value)
  end

  test "public CLI delegates to the Ruby frontend CLI" do
    public_out, public_err = StringIO.new, StringIO.new
    ruby_out, ruby_err = StringIO.new, StringIO.new
    assert_equal(Arpaka::Ruby::CLI.run(["--help"], out: ruby_out, err: ruby_err),
      Arpaka::CLI.run(["--help"], out: public_out, err: public_err))
    assert_equal(ruby_out.string, public_out.string)
    assert_equal(ruby_err.string, public_err.string)
  end

  test "CLI generates from parse.y" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "frontend.rb")
      out, err = StringIO.new, StringIO.new
      args = ["generate", "--parse-y", File.join(RUBY_SOURCE, "parse.y"), "--output", path]
      assert_equal(0, Arpaka::CLI.run(args, out: out, err: err), err.string)
      assert_include(File.read(path), "class RubyParser")
    end
  end
end
