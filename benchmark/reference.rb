# frozen_string_literal: true

require "digest"
require "json"
require_relative "compatibility/normalizer"

# Writes the normalized ASTs of `RubyVM::AbstractSyntaxTree` that
# `benchmark/compatibility.rb --reference-cache` reads. Run it with the Ruby whose
# grammar is checked, which can be another one than the Ruby that runs the frontend.
module Compatibility
  module Reference
    module_function

    def record(name, root, file, normalizer)
      source = File.binread(file).force_encoding(Encoding::UTF_8)
      status, tree, reason = parse(source, normalizer)
      { "type" => "reference", "corpus" => name, "path" => file.delete_prefix(root + File::SEPARATOR),
        "sha256" => Digest::SHA256.hexdigest(source), "status" => status, "elapsed_seconds" => 0.0,
        "tree" => tree, "reason" => reason }.reject { |key, value| key == "reason" && value.nil? }
    end

    def parse(source, normalizer)
      root = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
      unless root.type == :SCOPE && root.children.length == 3 && root.children[1].nil?
        raise Unsupported.new(:rubyvm, "unsupported root scope shape")
      end
      value = normalizer.rubyvm(root.children.fetch(2))
      sequence = value.is_a?(Array) && value.first == :sequence
      ["ok", sequence ? value : [:sequence, value.nil? ? [] : [value]]]
    rescue Unsupported => error
      ["unverified", nil, error.detail]
    rescue SyntaxError => error
      ["parse_failure", nil, "#{error.class}: #{error.message}"]
    rescue StandardError => error
      ["error", nil, "#{error.class}: #{error.message}"]
    end

    class InputError < StandardError; end

    # The name, directory and files of each `NAME=DIRECTORY`. Every input is
    # checked, so that a mistake in one of several is not missed.
    def inputs(corpora)
      errors = []
      found = corpora.map do |corpus|
        name, directory = corpus.split("=", 2)
        problem = if directory.nil? then "is not NAME=DIRECTORY"
        elsif name.empty? then "has an empty name"
        elsif directory.empty? then "has an empty directory"
        elsif !File.exist?(directory) then "has a directory that does not exist"
        elsif !File.directory?(directory) then "has a path that is not a directory"
        end
        unless problem
          root = File.expand_path(directory)
          # `base` keeps characters such as `[` in the directory out of the pattern.
          files = Dir.glob("**/*.rb", base: root).sort.map { |path| File.join(root, path) }.select { |file| File.file?(file) }
          problem = "has no .rb files" if files.empty?
        end
        errors << "#{corpus.inspect} #{problem}" if problem
        [name, root, files]
      end
      raise InputError, errors.join("\n") unless errors.empty?

      found
    end

    def run(corpora, output)
      checked = inputs(corpora)
      normalizer = Normalizer.new
      checked.each do |name, root, files|
        files.each do |file|
          output.puts JSON.generate(record(name, root, file, normalizer), max_nesting: false)
        end
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby benchmark/reference.rb NAME=DIRECTORY..." if ARGV.empty?

  begin
    Compatibility::Reference.run(ARGV, $stdout)
  rescue Compatibility::Reference::InputError => error
    abort error.message
  end
end
