# frozen_string_literal: true

require "lrama"
require_relative "../lrama/ruby/conflicts"

module Arpaka
  # Checks that apply to every grammar. Each returns the messages of its findings.
  module GrammarChecks
    class Messages < Lrama::Logger
      attr_reader :list

      def initialize
        super(+"")
        @list = []
      end

      def warn(message)
        @list << message.chomp
      end
    end

    # The warnings of Lrama without those about shift/reduce and reduce/reduce
    # conflicts, which are a check of their own.
    class StyleWarnings < Lrama::Warnings
      def initialize(logger)
        super(logger, true)
        @conflicts = Conflicts.new(logger, false)
      end
    end
    private_constant :Messages, :StyleWarnings

    def self.conflicts(states, filename, expected)
      [Lrama::Ruby::Conflicts.message(states, filename, expected)].compact
    end

    def self.style(grammar, states)
      messages = Messages.new
      warnings = StyleWarnings.new(messages)
      warnings.warn_inline_midrules(grammar)
      warnings.warn(grammar, states)
      messages.list
    end
  end
end
