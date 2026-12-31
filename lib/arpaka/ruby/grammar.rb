# frozen_string_literal: true

require "lrama"
require "json"
require "digest"
require_relative "grammar_emitter"

module Arpaka::Ruby::Grammar
  REVISION = "37d60dd3241d5fdb10ca43f36077f5d556ae1b8d"
  def self.parse(source, filename)
    grammar = Lrama::Parser.new(source, filename).parse
    unless grammar.no_stdlib
      stdlib = Lrama::Command::STDLIB_FILE_PATH
      grammar.prepend_parameterized_rules(Lrama::Parser.new(File.read(stdlib), stdlib).parse.parameterized_rules)
    end
    grammar.prepare
    grammar.validate!
    grammar
  rescue Racc::ParseError, RuntimeError => error
    # Lrama raises plain RuntimeErrors for invalid grammars. Subclasses are bugs.
    raise unless error.is_a?(Racc::ParseError) || error.instance_of?(RuntimeError)

    raise ::Arpaka::Error, "Invalid grammar: #{error.message}"
  end

  def self.load_upstream(ruby_source)
    vendor = File.expand_path(ruby_source)
    source = remove_token_ids(File.read(File.join(vendor, "parse.y")))
    grammar = parse(source, File.join(vendor, "parse.y"))
    profile = ::Arpaka::Ruby::Profile.select(grammar)
    source_changes(profile, source_paths(profile, vendor)).each { |message| warn "Arpaka: #{message}" }
    [grammar, inventory(grammar)]
  end

  def self.source_paths(profile, directory)
    recorded_files(profile).to_h { |name, _| [name, File.join(directory, name)] }
  end

  # Messages for the files, given by name, that differ from the recorded ones.
  def self.source_changes(profile, paths)
    recorded = recorded_files(profile)
    paths.filter_map do |name, path|
      actual = Digest::SHA256.file(path).hexdigest
      next if actual == recorded.fetch(name)

      "Ruby source differs from the recorded profile: #{name}; expected SHA256 #{recorded.fetch(name)}, got #{actual}."
    end
  end

  def self.recorded_files(profile)
    manifest = JSON.parse(File.read(File.join(__dir__, "source.json")))
    raise ::Arpaka::Error, "Unexpected upstream revision" unless manifest.fetch("revision") == REVISION

    profile.fetch("source_files", manifest.fetch("files"))
  end

  def self.load_parse_y(parse_y)
    path = File.expand_path(parse_y)
    source = remove_token_ids(File.read(path))
    grammar = parse(source, path)
    [grammar, inventory(grammar)]
  end

  def self.inventory(grammar)
    inventory = grammar.rules.reject(&:initial_rule?).map do |rule|
      { "id" => rule.id, "lhs" => rule.lhs.id.name,
        "rhs" => rule.rhs.map { |symbol| symbol.id.name },
        "line" => rule.token_code&.location&.first_line || rule.lineno,
        "code" => rule.token_code&.s_value,
        "midrule_position" => rule.position_in_original_rule_rhs,
        "precedence" => rule.precedence_sym&.id&.name }
    end
    inventory
  end

  # `RUBY_TOKEN(NAME)` is the ID that CRuby shares between a token and a method
  # name. The Ruby lexer passes tokens by name, so Lrama can number them.
  def self.remove_token_ids(source)
    source.lines.map do |line|
      line.start_with?("%token") ? line.gsub(/\bRUBY_TOKEN\(\w+\)/, "") : line
    end.join
  end

  def self.symbol_names(grammar)
    used = grammar.terms.map { |symbol| symbol.id.name }
    grammar.nterms.to_h do |symbol|
      original = symbol.id.name
      candidate = if original.match?(/\A\$?@\d+\z/)
        "midrule_#{original.delete('$@')}"
      else
        original.gsub("'\\n'", "newline").gsub(/[^a-zA-Z0-9_]/, "_")
      end
      candidate = "rule_#{candidate}" unless candidate.match?(/\A[a-zA-Z_]/)
      candidate += "_#{symbol.number}" if used.include?(candidate)
      raise ::Arpaka::Error, "Symbol name collision: #{candidate}" if used.include?(candidate)
      used << candidate
      [original, candidate]
    end
  end

  def self.artifacts(ruby_source: nil, parse_y: nil)
    grammar, inventory = if ruby_source
      load_upstream(ruby_source)
    else
      load_parse_y(parse_y)
    end
    names = symbol_names(grammar)
    artifacts = ::Arpaka::Ruby::GrammarEmitter.new(grammar: grammar, inventory: inventory, names: names).emit
    source = artifacts.fetch("parse.y")
    verify_structure(grammar, source, names)
    artifacts
  end

  def self.verify_structure(original, source, names)
    # C-lexer inspection only: @builder is a Ruby ivar, not a yacc location.
    port = parse(source.gsub("@builder.", "builder_"), "generated Ruby grammar")
    signature = lambda do |grammar, rename|
      grammar.rules.reject(&:initial_rule?).map do |rule|
        name = ->(symbol) { rename.fetch(symbol.id.name, symbol.id.name) }
        [name.call(rule.lhs), rule.rhs.map(&name), rule.precedence_sym && name.call(rule.precedence_sym)]
      end.sort_by(&:inspect)
    end
    expected_rules = signature.call(original, names)
    actual_rules = signature.call(port, {})
    unless expected_rules.sort_by(&:inspect) == actual_rules.sort_by(&:inspect)
      raise ::Arpaka::Error, "Production structure changed"
    end
    terms = lambda do |grammar|
      # Lrama numbers its internal YYUNDEF after the largest declared token.
      grammar.terms.reject(&:undef_symbol?).map { |symbol| [symbol.id.name, symbol.token_id, symbol.precedence&.type, symbol.precedence&.precedence] }.sort_by(&:inspect)
    end
    expected_terms = terms.call(original)
    actual_terms = terms.call(port)
    unless expected_terms.sort_by(&:inspect) == actual_terms
      raise ::Arpaka::Error, "Tokens or precedence changed: expected=#{expected_terms.sort_by(&:inspect).inspect} actual=#{actual_terms.inspect}"
    end
  end

end
