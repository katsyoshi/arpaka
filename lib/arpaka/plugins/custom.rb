# frozen_string_literal: true

module Arpaka
  module Plugins
    # Generates a parser from a grammar whose actions are written in Ruby.
    module Custom
      def self.generate(file:, class_name:)
        Lrama::Ruby.generate(File.read(file), filename: file, class_name: class_name)
      end
    end
  end
end
