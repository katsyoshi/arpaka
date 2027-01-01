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

    def run(corpora, output)
      normalizer = Normalizer.new
      corpora.each do |corpus|
        name, directory = corpus.split("=", 2)
        root = File.expand_path(directory)
        Dir[File.join(root, "**", "*.rb")].sort.each do |file|
          next unless File.file?(file)

          output.puts JSON.generate(record(name, root, file, normalizer), max_nesting: false)
        end
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby benchmark/reference.rb NAME=DIRECTORY..." if ARGV.empty? || ARGV.any? { |corpus| !corpus.include?("=") }

  Compatibility::Reference.run(ARGV, $stdout)
end
