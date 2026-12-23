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
  end

  def self.load_upstream(ruby_source)
    vendor = File.expand_path(ruby_source)
    manifest = JSON.parse(File.read(File.join(__dir__, "source.json")))
    raise ::Arpaka::Error, "Unexpected upstream revision" unless manifest.fetch("revision") == REVISION
    manifest.fetch("files").each do |path, digest|
      actual = Digest::SHA256.file(File.join(vendor, path)).hexdigest
      next if actual == digest

      warn "Arpaka: Ruby source differs from the recorded profile: #{path}; " \
        "expected SHA256 #{digest}, got #{actual}."
    end
    source = preprocess(File.read(File.join(vendor, "parse.y")),
      File.join(vendor, "defs/id.def"))
    grammar = parse(source, File.join(vendor, "parse.y"))
    [grammar, inventory(grammar)]
  end

  def self.load_parse_y(parse_y)
    path = File.expand_path(parse_y)
    source = preprocess_names(File.read(path))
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

  # Ruby's id.def is Ruby code. Evaluate it in a Box so its temporary locals,
  # methods and constants cannot affect Arpaka or Lrama's process.
  def self.preprocess(source, id_def)
    box = ::Ruby::Box.new
    ids = box.eval(File.read(id_def))
    tokens = ids.fetch(:token_op).each_with_object({}) do |(_id, _op, token, id), result|
      result[token] = id if token
    end
    return source unless tokens.any?

    names = tokens.keys.map { |name| Regexp.escape(name) }.join("|")
    token_pattern = /\bRUBY_TOKEN\((#{names})\)\s*(?=\s)/
    source.lines.map do |line|
      if line.start_with?("%token")
        line.gsub(token_pattern) { tokens.fetch(Regexp.last_match(1)).to_s }
      else
        line
      end
    end.join
  rescue KeyError, TypeError, SyntaxError => error
    raise ::Arpaka::Error, "Ruby id.def preprocessing failed: #{error.message}"
  end

  def self.preprocess_names(source)
    source.gsub(/\bRUBY_TOKEN\(([A-Za-z_][A-Za-z0-9_]*)\)/, '\\1')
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
    expected_rules = signature.call(original, names).map do |rule|
      if names.key?("value_expr_command") && rule[0] == names.fetch("value_expr_command") && rule[1] == [names.fetch("command")]
        rule[0, 2] + ["tLBRACE_ARG"]
      else
        rule
      end
    end
    expected_rules << ["call_args", ["block_call"], nil]
    expected_rules << ["call_args", ["args", "','", "block_call"], "tLOWEST"]
    actual_rules = signature.call(port, {})
    unless expected_rules.sort_by(&:inspect) == actual_rules.sort_by(&:inspect)
      raise ::Arpaka::Error, "Production structure changed"
    end
    terms = lambda do |grammar|
      # Lrama numbers its internal YYUNDEF after the largest declared token.
      grammar.terms.reject(&:undef_symbol?).map { |symbol| [symbol.id.name, symbol.token_id, symbol.precedence&.type, symbol.precedence&.precedence] }.sort_by(&:inspect)
    end
    expected_terms = terms.call(original).map do |term|
      if term[0] == "keyword_do_block"
        [term[0], term[1], :left, original.precedences.map(&:precedence).max + 1]
      else
        term
      end
    end
    actual_terms = terms.call(port)
    unless expected_terms.sort_by(&:inspect) == actual_terms
      raise ::Arpaka::Error, "Tokens or precedence changed: expected=#{expected_terms.sort_by(&:inspect).inspect} actual=#{actual_terms.inspect}"
    end
  end

end
