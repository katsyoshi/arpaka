# frozen_string_literal: true

require "test_helper"
require "arpaka/cli"
require "fileutils"
require "stringio"
require "tmpdir"

class PluginsTest < Test::Unit::TestCase
  RUBY_TREE = File.expand_path("../../vendor/ruby", __dir__)
  CALCULATOR = File.expand_path("../../examples/calculator.y", __dir__)
  WORD_LIST = Arpaka::Plugins::Frontend.new(
    name: "words", path: File.expand_path("../fixtures/plugins/word_list.rb", __dir__),
    constant: "WordList", class_name: "WORDS", source_files: %w[words LICENSE],
    options: [Arpaka::Plugins::Option.new(name: :case_mode, flag: "--case MODE", description: "Letter case",
      values: %w[keep upper])],
    checks: [Arpaka::Plugins::Check.new(name: :duplicates, description: "Repeated words", failure: false)])

  def setup
    @directory = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@directory)
    Arpaka::Plugins.instance_variable_get(:@frontends).delete("words")
  end

  def path(name, content = nil)
    File.join(@directory, name).tap { |file| File.write(file, content) if content }
  end

  def run_cli(*args)
    out, err = StringIO.new, StringIO.new
    [Arpaka::CLI.run(args, out: out, err: err), out.string, err.string]
  end

  def assert_cli_error(pattern, *args)
    status, out, err = run_cli(*args)
    assert_equal([1, ""], [status, out])
    assert_match(pattern, err)
    assert_not_include(err, "\tfrom ")
  end

  def generated(*args)
    output = path("output.rb")
    assert_equal([0, ""], run_cli(*args, "--force", "--output", output).values_at(0, 2))
    File.read(output)
  end

  test "all ways to name a Ruby grammar generate the same frontend" do
    expected = Arpaka.generate(ruby_source: RUBY_TREE)
    assert_equal(expected, generated("ruby", "generate", "--source-dir", RUBY_TREE))
    assert_equal(expected, generated("generate", "--source-dir", RUBY_TREE))
    assert_equal(expected, generated("generate", "--source-dir=#{RUBY_TREE}"))
    assert_equal(expected, generated("generate", "--ruby-source", RUBY_TREE))

    grammar = File.join(RUBY_TREE, "parse.y")
    expected = Arpaka.generate(parse_y: grammar, class_name: "A::B", ast_type: :structured)
    options = %w[--class-name A::B --ast-type structured]
    assert_equal(expected, generated("ruby", "generate", grammar, *options))
    assert_equal(expected, generated("generate", "--parse-y", grammar, *options))
  end

  test "invalid Ruby in a grammar is not written" do
    output = path("output.rb")
    {
      "%%\nstart: %empty { $$ = 1 + };\n" => /Invalid Ruby in the action at .*bad\.y:2 for the rule `start -> .*yyval = 1 \+/m,
      "%token A\n%%\ns: A\n | A A {\n  class X; end\n };\n" => /bad\.y:4 for the rule `s -> A A`:.*bad\.y:5: syntax error/m,
      "%token A\n%code ruby {\ndef x(a b)\nend\n}\n%%\ns: A;\n" => /Invalid generated Ruby for .*bad\.y: .*def x\(a b\)/m
    }.each do |grammar, message|
      bad = path("bad.y", grammar)
      [["custom", "generate", bad], ["sample", "generate", "-y", bad]].each do |command|
        assert_cli_error(message, *command, "-o", output)
        assert_cli_error(message, *command, "-o", output, "--force")
        assert_false(File.exist?(output))

        path("output.rb", "KEPT = 1\n")
        assert_cli_error(message, *command, "-o", output, "--force")
        assert_equal("KEPT = 1\n", File.read(output))
        File.delete(output)
      end
      assert_equal(["bad.y"], Dir.children(@directory))
    end
  end

  def with_umask(mask)
    original = File.umask(mask)
    begin
      yield
    ensure
      File.umask(original)
    end
  end

  def mode(file)
    File.stat(file).mode & 0o7777
  end

  def generate_calculator(output, *options)
    status, _, err = run_cli("custom", "generate", CALCULATOR, "--output", output, *options)
    assert_equal([0, ""], [status, err])
  end

  test "a new output file follows the umask" do
    {0o022 => 0o644, 0o077 => 0o600, 0o002 => 0o664, 0o000 => 0o666}.each do |mask, expected|
      [[], ["--force"]].each do |options|
        output = path("output-#{mask}-#{options.length}.rb")
        with_umask(mask) { generate_calculator(output, *options) }
        assert_equal(expected, mode(output), "umask #{format("%03o", mask)} #{options}")
      end
    end
  end

  test "a replaced output file keeps its permissions" do
    [0o600, 0o640, 0o755, 0o400, 0o666].each do |permissions|
      output = path("output-#{permissions}.rb", "old\n")
      File.chmod(permissions, output)
      with_umask(0o077) { generate_calculator(output, "--force") }
      assert_equal(permissions, mode(output), format("%03o", permissions))
      assert_include(File.read(output), "class Parser")
    end
  end

  test "a symbolic link as the output is replaced and its target is not changed" do
    target = path("target.rb", "kept\n")
    File.chmod(0o600, target)
    output = path("output.rb")
    File.symlink(target, output)
    assert_cli_error(/Output already exists/, "custom", "generate", CALCULATOR, "--output", output)
    assert_true(File.symlink?(output))

    with_umask(0o022) { generate_calculator(output, "--force") }
    assert_false(File.symlink?(output))
    assert_equal(0o600, mode(output))
    assert_include(File.read(output), "class Parser")
    assert_equal(["kept\n", 0o600], [File.read(target), mode(target)])
  end

  test "a symbolic link without a target file is replaced by a new file" do
    directory = path("directory")
    Dir.mkdir(directory, 0o700)
    {"dangling.rb" => path("missing.rb"), "loop.rb" => path("loop.rb"), "to-directory.rb" => directory}.each do |name, target|
      output = path(name)
      File.symlink(target, output)
      with_umask(0o027) { generate_calculator(output, "--force") }
      assert_false(File.symlink?(output), name)
      assert_equal(0o640, mode(output), name)
    end
    assert_false(File.exist?(path("missing.rb")))
    assert_equal(0o700, mode(directory))
    assert_empty(Dir.children(directory))
  end

  def assert_help(usage, *args)
    status, out, err = run_cli(*args)
    assert_equal([0, ""], [status, err], args.join(" "))
    assert_match(usage, out, args.join(" "))
  end

  test "help is shown even when the source tree or other arguments are wrong" do
    missing = path("missing")
    wrong = [
      ["--source-dir", missing], ["--source-dir=#{missing}"], ["--source-dir", @directory], ["--source-dir="],
      ["--source-dir", missing, "--unknown"], ["--unknown"]
    ]
    %w[generate check].each do |command|
      general = /\AUsage: arpaka generate --ruby-source DIR/
      named = /\AUsage: arpaka ruby #{command} /
      %w[--help -h].each do |help|
        [*wrong, ["--source-dir"]].each do |args|
          assert_help(general, command, *args, help)
          assert_help(general, command, help, *args)
        end
        wrong.each { |args| assert_help(named, "ruby", command, *args, help) }
        assert_help(named, "ruby", command, "--source-dir", help)
        assert_help(named, "ruby", command, help, "--source-dir")
      end
    end
    assert_help(/\AUsage: arpaka generate --ruby-source DIR/, "generate", "--ruby-source", missing, "--help")
    assert_help(/\AUsage: arpaka custom generate /, "custom", "generate", "--output", "--help")
    assert_false(File.exist?(path("--help")))
  end

  test "help of an existing source tree is that of its frontend" do
    %w[generate check].each do |command|
      [["--source-dir", RUBY_TREE], ["--source-dir=#{RUBY_TREE}"]].each do |args|
        %w[--help -h --hel].each do |help|
          assert_help(/\AUsing the ruby frontend\nUsage: arpaka ruby #{command} /, command, *args, help)
        end
      end
    end
  end

  test "an argument after -- does not ask for help" do
    assert_cli_error(/--output/, "custom", "generate", "--", "--help")
    assert_cli_error(/name the frontend of the file/, "check", "--", "-h")
  end

  test "checking the generated code does not run it" do
    marker = path("marker")
    code = "File.write(#{marker.dump}, \"\")"
    generated("custom", "generate", path("code.y", "%token A\n%code ruby { #{code} }\n%%\ns: A { #{code} };\n"))
    assert_false(File.exist?(marker))
  end

  test "the custom frontend generates a parser from Ruby actions" do
    source = generated("custom", "generate", CALCULATOR)
    assert_equal(Lrama::Ruby.generate(File.read(CALCULATOR), filename: CALCULATOR, class_name: "Parser"), source)
    assert_include(generated("custom", "generate", CALCULATOR, "-c", "Calculator"), "class Calculator")
    assert_include(generated("sample", "generate", "-y", CALCULATOR), "class SampleParser")
  end

  test "input errors name what is expected" do
    grammar = File.join(RUBY_TREE, "parse.y")
    output = ["-o", path("output.rb")]
    assert_cli_error(/expected generate, check or a frontend \(ruby, custom\)/)
    assert_cli_error(/perl: expected generate, check or a frontend \(ruby, custom\)/, "perl", "generate", grammar, *output)
    assert_cli_error(/expected generate/, "ruby")
    assert_cli_error(/arpaka ruby\|custom generate FILE/, "generate", grammar, *output)
    assert_cli_error(/exactly one of FILE or --source-dir/, "ruby", "generate", *output)
    assert_cli_error(/exactly one of FILE or --source-dir/, "ruby", "generate", grammar, "--source-dir", RUBY_TREE, *output)
    assert_cli_error(/exactly one of --ruby-source or --parse-y/, "generate", *output)
    assert_cli_error(/missing argument: --source-dir/, "generate", "--source-dir")
    assert_cli_error(/missing argument: FILE/, "custom", "generate", *output)
    assert_cli_error(/invalid option: --source-dir/, "custom", "generate", "--source-dir", RUBY_TREE, *output)
    assert_cli_error(/invalid argument: other.y/, "custom", "generate", CALCULATOR, "other.y", *output)
    assert_cli_error(/missing argument: --output/, "custom", "generate", CALCULATOR)
    assert_cli_error(/No such file/, "custom", "generate", path("none.y"), *output)
    assert_path_not_exist(path("output.rb"))
  end

  test "errors in a grammar are reported with their position" do
    output = ["-o", path("output.rb")]
    {
      "%token A\n%%\nprogram: A undefined_thing { $$ = 1 };\n" => /bad\.y:3:11: symbol undefined_thing/,
      "%%\nprogram: \"unterminated\n" => /bad\.y:2:9: Unexpected token/,
      "%%\n: program;\n" => /bad\.y:2:0: parse error/
    }.each do |grammar, message|
      %w[ruby custom].each do |frontend|
        assert_cli_error(message, frontend, "generate", path("bad.y", grammar), *output)
      end
    end
    assert_cli_error(/Unresolved conflicts: 1 shift\/reduce/, "custom", "generate",
      path("bad.y", "%token N\n%%\ne: e '+' e | N;\n"), *output)
  end

  test "help shows the options of the frontend" do
    status, out, = run_cli("--help")
    assert_equal(0, status)
    assert_include(out, "Frontends: ruby, custom")
    [%w[ruby generate --help], %w[ruby --help]].each do |args|
      assert_include(run_cli(*args)[1], "--ast-type")
    end
    assert_not_include(run_cli("custom", "generate", "--help")[1], "--ast-type")
  end

  test "help marks the frontend commands, check and --source-dir as experimental" do
    status, out, = run_cli("--help")
    assert_equal(0, status)
    usual, experimental = out.split("Experimental commands and options", 2)
    assert_not_nil(experimental, out)
    ["generate --ruby-source DIR", "generate --parse-y FILE", "sample generate -y FILE"].each do |form|
      assert_include(usual, "arpaka #{form}")
    end
    ["FRONTEND", "check", "--source-dir"].each { |word| assert_not_include(usual, word) }
    ["FRONTEND generate FILE", "[FRONTEND] generate --source-dir DIR",
      "FRONTEND check FILE", "[FRONTEND] check --source-dir DIR"].each do |form|
      assert_include(experimental, "arpaka #{form}")
    end
    assert_include(experimental, "planned to become official in Arpaka 3.0.")
    assert_include(experimental, "They may change until then")
  end

  test "a frontend outside Arpaka is isolated and found by its source tree" do
    Arpaka::Plugins.register(WORD_LIST)
    path("words", "a\nb\n")
    assert_cli_error(/No frontend for the source tree .* ruby \(parse\.y, COPYING, BSDL\); words \(words, LICENSE\)/,
      "generate", "--source-dir", @directory, "-o", path("output.rb"))
    path("LICENSE", "")
    assert_equal("WORDS = [\"A\", \"B\"]\n", generated("generate", "--source-dir", @directory, "--case", "upper"))
    assert_equal("X = [\"a\", \"b\"]\n", generated("words", "generate", path("words"), "-c", "X"))
    assert_cli_error(/invalid argument: --case other/, "words", "generate", path("words"), "--case", "other")
    assert_false(Object.const_defined?(:WordList))
    assert_false("".respond_to?(:patched_by_word_list))

    FileUtils.cp(%w[parse.y COPYING BSDL].map { |file| File.join(RUBY_TREE, file) }, @directory)
    assert_cli_error(/Several frontends for the source tree .*: ruby, words/,
      "generate", "--source-dir", @directory, "-o", path("other.rb"))
  end

  test "failures of a frontend are errors of Arpaka and its bugs are not hidden" do
    Arpaka::Plugins.register(WORD_LIST)
    error = assert_raise(Arpaka::Error) { Arpaka::Plugins.generate("words", file: path("words", ""), class_name: "X") }
    assert_equal("No words", error.message)
    error = assert_raise(ArgumentError) { Arpaka::Plugins.generate("words", file: path("words", "bug"), class_name: "X") }
    assert_equal("a bug", error.message)
  end

  test "a frontend outside Arpaka has its own checks" do
    Arpaka::Plugins.register(WORD_LIST)
    path("words", "a\nb\na\nb\n")
    path("LICENSE", "")
    expected = "warning [--duplicates]: a is repeated\nwarning [--duplicates]: b is repeated\nErrors: 0, warnings: 2\n"
    assert_equal([0, expected, ""], run_cli("words", "check", path("words")))
    assert_equal([0, "Using the words frontend\n#{expected}", ""], run_cli("check", "--source-dir", @directory, "--duplicates"))
    assert_cli_error(/invalid option: --style/, "words", "check", path("words"), "--style")
    assert_cli_error(/\Aarpaka: No words\n\z/, "words", "check", path("words", ""))
  end

  test "frontend names are unique and differ from commands" do
    assert_raise(Arpaka::Error) { Arpaka::Plugins.register(WORD_LIST.with(name: "ruby")) }
    assert_raise(Arpaka::Error) { Arpaka::Plugins.register(WORD_LIST.with(name: "check")) }
    # The command line uses this older name of the custom frontend.
    sample = Arpaka::Plugins["custom"].with(name: "sample", class_name: "Other")
    error = assert_raise(Arpaka::Error) { Arpaka::Plugins.register(sample) }
    assert_equal("Frontend name is reserved: sample", error.message)
    assert_equal(%w[ruby custom], Arpaka::Plugins.names)
  end
end
