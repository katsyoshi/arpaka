# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"
require "shellwords"
require_relative "tool/external_sources"

Rake::TestTask.new(:test) do |t|
  t.libs << "test"
  t.libs << "lib"
  # `test:compatibility` runs the comparison tool's tests in their own process.
  t.test_files = FileList["test/**/*_test.rb"].exclude("test/benchmark_compatibility_test.rb")
end

namespace :test do
  desc "Test the tool that compares generated Ruby ASTs with RubyVM"
  Rake::TestTask.new(:compatibility) do |t|
    t.libs << "test"
    t.libs << "lib"
    t.test_files = ["test/benchmark_compatibility_test.rb"]
  end

  desc "Run only the property-based tests (optional PBT_SEED and PBT_CASES)"
  Rake::TestTask.new(:property) do |t|
    t.libs << "test"
    t.libs << "lib"
    t.test_files = FileList["test/property/**/*_test.rb"]
  end

  desc "Download the pinned Ruby 3.x grammars and TRICK programs used by tests"
  task :sources do
    ExternalSources.fetch
  end
end

task test: "test:sources"

namespace :ruby do
  desc "Generate a standalone Ruby frontend (requires OUTPUT; optional RUBY_SOURCE)"
  task :generate do
    abort "Set OUTPUT to the destination Ruby file" unless ENV["OUTPUT"]
    ruby "tool/ruby/grammar.rb", "--output", ENV.fetch("OUTPUT")
  end

  desc "Verify the Ruby source profile, Action mappings and generated frontend"
  task :check do
    ruby "tool/ruby/grammar.rb", "--check"
  end
end

namespace :package do
  desc "Verify installed frontend generation and standalone execution"
  task :check do
    ruby "tool/check_package.rb"
  end
end

task default: ["ruby:check", :test, "test:compatibility", "package:check"]

namespace :benchmark do
  desc "Benchmark Ruby source and token parsing"
  task :parse do
    ruby "benchmark/parse.rb"
  end

  desc "Compare generated Ruby ASTs with RubyVM (requires CORPORA; optional REPORT and RUBY_SOURCE)"
  task :compatibility do
    arguments = Shellwords.split(ENV.fetch("CORPORA", "")).flat_map do |corpus|
      ["--corpus", corpus]
    end
    arguments += ["--report", ENV.fetch("REPORT")] if ENV["REPORT"]
    arguments += ["--ruby-source", ENV.fetch("RUBY_SOURCE")] if ENV["RUBY_SOURCE"]
    ruby "benchmark/compatibility.rb", *arguments
  end
end
