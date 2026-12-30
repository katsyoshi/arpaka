# frozen_string_literal: true

module Arpaka::Ruby
  module Plugin
    def self.generate(class_name:, file: nil, source_dir: nil, ast_type: :detailed)
      Generator.new.generate(ruby_source: source_dir, parse_y: file, class_name: class_name, ast_type: ast_type)
    end
  end
end
