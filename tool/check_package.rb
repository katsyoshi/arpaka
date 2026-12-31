# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"

root = File.expand_path("..", __dir__)
isolate = ARGV.include?("--isolate")
run = lambda do |env, *command, **options|
  output, error, result = Open3.capture3(env, *command, **options)
  raise "#{command.first} failed:\n#{output}\n#{error}" unless result.success?
  output
end

# Include untracked implementation files so packaging can be checked before
# staging a commit. The isolated checkout exercises the real git-based gemspec.
files = run.call({}, "git", "ls-files", "--cached", "--others", "--exclude-standard", "-z", chdir: root).split("\0")
Dir.mktmpdir("arpaka-package-") do |directory|
  checkout = File.join(directory, "source")
  install = File.join(directory, "installed")
  FileUtils.mkdir_p([checkout, install])
  files.each do |file|
    source = File.join(root, file)
    next unless File.file?(source)
    target = File.join(checkout, file)
    FileUtils.mkdir_p(File.dirname(target))
    FileUtils.cp(source, target)
  end
  run.call({}, "git", "init", "-q", chdir: checkout)
  run.call({}, "git", "add", ".", chdir: checkout)
  env = { "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil,
    "BUNDLE_BIN_PATH" => nil, "RUBY_BOX" => "1" }
  run.call(env, RbConfig.ruby, "-S", "gem", "build", "arpaka.gemspec", chdir: checkout)
  gem_file = Dir.glob(File.join(checkout, "*.gem")).fetch(0)
  run.call(env, RbConfig.ruby, "-S", "gem", "install", "--local", "--ignore-dependencies",
    "--no-document", "--install-dir", install, gem_file, chdir: directory)
  env["GEM_HOME"] = install
  env["GEM_PATH"] = ([install] + Gem.path).join(File::PATH_SEPARATOR)
  generated = File.join(directory, "frontend.rb")
  run.call(env, RbConfig.ruby, File.join(install, "bin/arpaka"), "generate",
    "--ruby-source", File.join(root, "vendor/ruby"), "--output", generated,
    "--class-name", "PackagedRuby", chdir: directory)
  script = <<~'RUBY'
    require "arpaka"
    require "rubygems/package"
    spec = Gem.loaded_specs.fetch("arpaka")
    files = Gem::Package.new(ARGV.fetch(0)).contents
    forbidden = files.select { |file| file.start_with?("vendor/", "tool/", "test/", "benchmark/", ".local/") || %w[plan.md DESIGN.md AGENTS.md].include?(file) }
    abort "Development files packaged: #{forbidden.inspect}" unless forbidden.empty?
    abort "Ruby grammar packaged" if files.any? { |file| file.end_with?("/parse.y", "/rules.json") }
    %w[exe/arpaka lib/arpaka/ruby/COPYING lib/arpaka/ruby/BSDL
       lib/arpaka/cli.rb lib/arpaka/plugins.rb lib/arpaka/plugins/custom.rb
       lib/arpaka/grammar_checks.rb lib/lrama/ruby/conflicts.rb
       lib/arpaka/ruby/plugin.rb lib/arpaka/ruby/cli.rb
       lib/arpaka/ruby/actions.rb lib/arpaka/ruby/upstream_rules.json
       lib/arpaka/ruby/source.json lib/arpaka/ruby/profile.rb
       lib/arpaka/ruby/profiles/ruby_3_3.rb
       lib/arpaka/ruby/profiles/ruby_3_3_rules.json
       lib/arpaka/ruby/profiles/ruby_3_4.rb
       lib/arpaka/ruby/profiles/ruby_3_4_rules.json
       lib/arpaka/ruby/profiles/ruby_4_0.rb
       lib/arpaka/ruby/profiles/ruby_4_1.rb
       lib/arpaka/ruby/runtime/lexer.rb.erb
       lib/arpaka/ruby/runtime/structured.rb.erb].each do |file|
      unless files.include?(file) && File.file?(File.join(spec.full_gem_path, file))
        abort "Missing generation support: #{file}"
      end
    end
    puts "Installed gem: external Ruby frontend generation OK"
  RUBY
  puts run.call(env, RbConfig.ruby, "-e", script, gem_file, chdir: install)
  script = <<~'RUBY'
    require ARGV.fetch(0)
    abort "unexpected dependencies" if defined?(Arpaka) || defined?(Lrama)
    tree = PackagedRuby.parse("a = 1")
    node = tree.statements.fetch(0)
    abort "Wrong packaged AST" unless node.name == :a && node.value.value == 1
    puts "Generated frontend: standalone AST parse OK"
  RUBY
  env["RUBY_BOX"] = nil
  command = [RbConfig.ruby, "--disable-gems", "-e", script, generated]
  if isolate
    # Linux verification: all persistent files read-only, source checkouts hidden,
    # and no network namespace connectivity. No writable /tmp is provided.
    command = ["bwrap", "--unshare-net", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc",
      "--tmpfs", root, "--tmpfs", checkout, "--chdir", install, *command]
  end
  puts run.call(env, *command, chdir: install)
  structured = File.join(directory, "structured_frontend.rb")
  env["RUBY_BOX"] = "1"
  run.call(env, RbConfig.ruby, File.join(install, "bin/arpaka"), "generate",
    "--ruby-source", File.join(root, "vendor/ruby"), "--output", structured,
    "--class-name", "PackagedStructured", "--ast-type", "structured", chdir: directory)
  script = <<~'RUBY'
    require ARGV.fetch(0)
    abort "unexpected dependencies" if defined?(Arpaka) || defined?(Lrama)
    tree = PackagedStructured.parse("class Example; def run; end; end", filename: "package.rb")
    abort "Wrong packaged structured AST" unless tree.filename == "package.rb" &&
      tree.class.name == "PackagedStructured::AST::Source" &&
      tree.children.first.class.name == "PackagedStructured::AST::Class" &&
      tree.children.first.children.first.class.name == "PackagedStructured::AST::Method" &&
      tree.children.first.name == :Example && tree.children.first.children.first.name == :run
    puts "Generated frontend: standalone structured AST parse OK"
  RUBY
  env["RUBY_BOX"] = nil
  puts run.call(env, RbConfig.ruby, "--disable-gems", "-e", script, structured, chdir: install)
end
