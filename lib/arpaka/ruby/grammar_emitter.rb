# frozen_string_literal: true

require "json"
require_relative "actions"
require_relative "profile"

module Arpaka::Ruby
  class GrammarEmitter
    def initialize(grammar:, inventory:, names:)
      @grammar = grammar
      @inventory = inventory
      @names = names
    end

    def emit
      name = ->(symbol) { symbol.term ? symbol.id.name : @names.fetch(symbol.id.name) }
      profile = ::Arpaka::Ruby::Profile.select(@grammar)
      expected_conflicts = (@grammar.expect || 0) + profile.fetch("additional_expected_conflicts", 0)
      revision = profile.fetch("source_revision", ::Arpaka::Ruby::Grammar::REVISION)
      lines = ["/* Generated from ruby/ruby #{revision}. See Arpaka Action mappings. */",
        "%no-stdlib", "%expect #{expected_conflicts}"]
      lines << "%define lr.type ielr" if @grammar.ielr_defined?
      @grammar.terms.each do |symbol|
        next if symbol.error_symbol? || symbol.undef_symbol?
        declaration = "%token #{name.call(symbol)} #{symbol.token_id}"
        declaration += " #{symbol.alias_name}" if symbol.alias_name
        lines << declaration
      end
      @grammar.precedences.group_by(&:precedence).sort.each do |_level, group|
        lines << "%#{group.first.type} #{group.map { |precedence| precedence.symbol.name }.join(' ')}"
      end
      lines << "%start #{name.call(@grammar.rules.first.rhs.first)}"
      lines << "%%"
      actions = ::Arpaka::Ruby::Profile.actions(profile, @inventory)
      metadata = @inventory.to_h { |rule| [rule.fetch("id"), rule] }
      rules = @grammar.rules.reject(&:initial_rule?)
      warn_missing_actions(rules.reject { |rule| actions[rule.id] }, metadata)
      rules.each do |rule|
        rhs = rule.rhs.empty? ? "%empty" : rule.rhs.map(&name).join(" ")
        precedence = rule.precedence_sym ? " %prec #{name.call(rule.precedence_sym)}" : ""
        classification, expression = actions[rule.id]
        # The ID in the Action belongs to the recorded grammar.
        expression = "@builder.unsupported(#{rule.id})" if classification.nil? || classification == "unsupported"
        lines << "/* upstream parse.y:#{metadata.fetch(rule.id).fetch('line')}: #{rule.as_comment} */"
        lines << "#{name.call(rule.lhs)}: #{rhs}#{precedence} { $$ = #{expression} };"
      end
      source = lines.join("\n") + "\n"
      compact = rules.map do |rule|
        { id: rule.id, rule: rule.as_comment,
          line: metadata.fetch(rule.id).fetch("line"),
          status: actions[rule.id]&.first || "unsupported" }
      end
      { "parse.y" => source, "rules.json" => JSON.pretty_generate(compact) + "\n",
        "runtime" => profile.fetch("runtime", {}),
        "source_profile" => profile.fetch("source_tag", revision) }
    end

    private

    def warn_missing_actions(rules, metadata)
      rules.each do |rule|
        warn "Arpaka: parse.y:#{metadata.fetch(rule.id).fetch("line")}: no Action for the rule " \
          "`#{rule.as_comment}`; the generated frontend raises UnsupportedSyntax for it."
      end
    end
  end
end
