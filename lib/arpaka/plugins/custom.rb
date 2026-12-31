# frozen_string_literal: true

module Arpaka
  module Plugins
    # Generates a parser from a grammar whose actions are written in Ruby.
    module Custom
      def self.generate(file:, class_name:)
        Lrama::Ruby.generate(File.read(file), filename: file, class_name: class_name)
      end

      def self.check(file:, checks:)
        require_relative "../grammar_checks"
        require_relative "../../lrama/ruby/backend"
        require_relative "../../lrama/ruby/action_code"
        begin
          grammar = Lrama::Ruby::Backend.new.load(File.read(file), filename: file)
        rescue Lrama::Ruby::Backend::Error => error
          raise Error, error.message
        end
        states = Lrama::Pipeline.new.compute_states(grammar)
        checks.to_h do |name|
          messages = case name
          when :conflicts then GrammarChecks.conflicts(states, file, grammar.expect || 0)
          when :style then GrammarChecks.style(grammar, states)
          end
          [name, messages]
        end
      end
    end
  end
end
