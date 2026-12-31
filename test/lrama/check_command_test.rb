# frozen_string_literal: true

require "test_helper"
require_relative "../../tool/external_sources"
require_relative "../generated_frontend_helper"
require "arpaka/cli"
require "fileutils"
require "stringio"
require "tmpdir"

class CheckCommandTest < Test::Unit::TestCase
  include CapturedWarnings

  CALCULATOR = File.expand_path("../../examples/calculator.y", __dir__)
  SHIFT_REDUCE = "%token N\n%%\ne: e '+' e | N;\n"

  def setup
    @directory = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def path(name, content)
    File.join(@directory, name).tap { |file| File.write(file, content) }
  end

  def run_cli(*args)
    out, err = StringIO.new, StringIO.new
    [Arpaka::CLI.run(args, out: out, err: err), out.string, err.string]
  end

  def changed_ruby_grammar
    source = File.read(File.join(RUBY_4_1_SOURCE, "parse.y"))
    changed = source.sub(/^expr\t+: command_call/) { "#{it}\n| keyword_BEGIN keyword_END" }
    assert_not_equal(source, changed)
    changed
  end

  test "recorded Ruby grammars have no findings except style" do
    options = %w[--conflicts --missing-actions --upstream-changes]
    [RUBY_SOURCE, RUBY_4_0_SOURCE, RUBY_4_1_SOURCE].each do |source|
      assert_equal([0, "Errors: 0, warnings: 0\n", ""], run_cli("ruby", "check", File.join(source, "parse.y"), *options), source)
      assert_equal([0, "Using the ruby frontend\nErrors: 0, warnings: 0\n", ""],
        run_cli("check", "--source-dir", source, *options), source)
    end
    %w[ruby_3_3 ruby_3_4].each do |name|
      parse_y = ExternalSources.path(name) || omit("Run rake test:sources")
      assert_equal([0, "Errors: 0, warnings: 0\n", ""], run_cli("ruby", "check", parse_y, *options), name)
    end
  end

  test "all checks run without an option" do
    status, out, err = run_cli("ruby", "check", path("parse.y", changed_ruby_grammar))
    assert_equal([1, ""], [status, err])
    assert_match(/^error \[--missing-actions\]: parse\.y:\d+: no Action for the rule `expr: .*BEGIN.*END/, out)
    assert_match(/^warning \[--upstream-changes\]: Ruby source differs from the recorded profile: parse\.y; expected SHA256 7b99f/, out)
    assert_match(/^warning \[--style\]: .*empty rule for none without %empty/, out)
    assert_not_include(out, "--conflicts")
    assert_match(/^Errors: 1, warnings: [1-9]\d+\n\z/, out)
  end

  test "only the chosen checks run and warnings do not fail" do
    grammar = path("parse.y", changed_ruby_grammar)
    status, out, = run_cli("ruby", "check", grammar, "--upstream-changes")
    assert_equal([0, 2], [status, out.lines.length])
    assert_equal("Errors: 0, warnings: 1\n", out.lines.last)
    assert_equal([0, "Errors: 0, warnings: 0\n", ""], run_cli("ruby", "check", grammar, "--conflicts"))
  end

  test "changed files of a source tree are reported" do
    %w[parse.y COPYING BSDL].each { |file| FileUtils.cp(File.join(RUBY_4_0_SOURCE, file), @directory) }
    path("BSDL", "changed")
    status, out, = run_cli("check", "--source-dir", @directory, "--upstream-changes")
    assert_equal(0, status)
    assert_equal(["BSDL"], out.scan(/recorded profile: (\S+);/).flatten)
  end

  test "generation compares source trees of Ruby 3.3 and 3.4 with their own release" do
    %w[ruby_3_3 ruby_3_4].each do |name|
      FileUtils.cp(ExternalSources.path(name) || omit("Run rake test:sources"), File.join(@directory, "parse.y"))
      %w[COPYING BSDL].each { |file| path(file, "license") }
      assert_empty(capture_warnings { Arpaka.generate(ruby_source: @directory) }.last, name)
    end
  end

  test "shift/reduce conflicts are errors unless they are expected" do
    status, out, = run_cli("custom", "check", path("calc.y", SHIFT_REDUCE))
    assert_equal(1, status)
    assert_match(/\Aerror \[--conflicts\]: .*calc\.y: Unresolved conflicts: 1 shift\/reduce, 0 reduce\/reduce/, out)
    assert_match(/^  State \d+ on '\+': shift to state/, out)
    assert_equal("Errors: 1, warnings: 0\n", out.lines.last)

    assert_equal([0, "Errors: 0, warnings: 0\n", ""], run_cli("custom", "check", path("calc.y", "%expect 1\n#{SHIFT_REDUCE}")))
    assert_equal(1, run_cli("custom", "check", path("calc.y", "%expect 2\n#{SHIFT_REDUCE}")).first)
    assert_equal([0, "Errors: 0, warnings: 0\n", ""], run_cli("custom", "check", CALCULATOR))
  end

  test "reduce/reduce conflicts are always errors" do
    status, out, = run_cli("custom", "check", path("rr.y", "%token N\n%%\ns: a | b;\na: N;\nb: N;\n"), "--conflicts")
    assert_equal(1, status)
    assert_match(/0 shift\/reduce, 1 reduce\/reduce/, out)
  end

  test "style warnings leave out shift/reduce conflicts" do
    status, out, = run_cli("custom", "check", path("calc.y", "%token M\n%left M\n#{SHIFT_REDUCE}f: ;\n"), "--style")
    assert_equal(0, status)
    assert_match(/^warning \[--style\]: .*calc\.y:\d+:\d+: empty rule for f without %empty/, out)
    assert_match(/^warning \[--style\]: Precedence M /, out)
    assert_equal("Errors: 0, warnings: 2\n", out.lines.last)
  end

  test "grammars that cannot be generated fail with every check" do
    {
      "%%\ns: missing;\n" => /symbol missing/, "%%\n: s;\n" => /parse error/,
      "%union { int i; }\n%token N\n%%\ns: N;\n" => /Not supported by the Ruby backend yet: %union/,
      "%token N\n%%\ns: N { $$ = $:$ };\n" => /\$:\$ is not supported/,
      "%token N\n%%\ns: N { $$ = ) };\n" => /Mismatched closing/,
      "%token N\n%%\ns: N { $$ = 1 + };\n" => /Invalid Ruby in the action at .*bad\.y:3 for the rule `s -> N`/,
      "%token N\n%code ruby { def x(a b) end }\n%%\ns: N;\n" => /Invalid generated Ruby for .*bad\.y/,
      "%token N\n%%\ne: e '+' e | N { 1 + };\n" => /Invalid Ruby in the action/
    }.each do |grammar, message|
      status, out, err = run_cli("custom", "check", path("bad.y", grammar), "--style")
      assert_equal([1, ""], [status, out], grammar)
      assert_match(/\Aarpaka: /, err)
      assert_match(message, err)
      assert_not_include(err, "\tfrom ")
    end
  end

  test "options depend on the frontend" do
    help = run_cli("ruby", "check", "--help")[1]
    %w[--source-dir --conflicts --missing-actions --upstream-changes --style].each { |option| assert_include(help, option) }
    help = run_cli("custom", "check", "--help")[1]
    %w[--source-dir --missing-actions --upstream-changes].each { |option| assert_not_include(help, option) }

    {
      ["check"] => /missing argument: --source-dir/, ["check", CALCULATOR] => /arpaka ruby\|custom check FILE/,
      ["custom", "check"] => /missing argument: FILE/, ["ruby", "check"] => /exactly one of FILE or --source-dir/,
      ["custom", "check", CALCULATOR, "--missing-actions"] => /invalid option: --missing-actions/,
      ["custom", "check", CALCULATOR, "-o", "x"] => /invalid option: -o/,
      ["custom", "check", CALCULATOR, "x"] => /invalid argument: x/, ["sample", "check", CALCULATOR] => /expected generate/
    }.each do |args, message|
      status, out, err = run_cli(*args)
      assert_equal([1, ""], [status, out], args.inspect)
      assert_match(message, err)
    end
  end
end
