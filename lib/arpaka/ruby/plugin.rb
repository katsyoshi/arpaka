# frozen_string_literal: true

module Arpaka::Ruby
  module Plugin
    def self.generate(class_name:, file: nil, source_dir: nil, ast_type: :detailed)
      Generator.new.generate(ruby_source: source_dir, parse_y: file, class_name: class_name, ast_type: ast_type)
    end

    def self.check(checks:, file: nil, source_dir: nil)
      require_relative "../grammar_checks"
      path = file || File.join(source_dir, "parse.y")
      grammar, inventory = Grammar.load_parse_y(path)
      profile = Profile.select(grammar)
      states = Lrama::Pipeline.new.compute_states(grammar)
      checks.to_h do |name|
        messages = case name
        when :conflicts
          ::Arpaka::GrammarChecks.conflicts(states, path, Profile.expected_conflicts(profile, grammar))
        when :missing_actions
          Profile.missing_actions(profile, grammar, inventory)
        when :upstream_changes
          Grammar.source_changes(profile, source_dir ? Grammar.source_paths(profile, source_dir) : { "parse.y" => path })
        when :style
          ::Arpaka::GrammarChecks.style(grammar, states)
        end
        [name, messages]
      end
    end
  end
end
