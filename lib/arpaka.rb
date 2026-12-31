# frozen_string_literal: true

require_relative "lrama/ruby"

module Arpaka
  class Error < Lrama::Ruby::Error; end

  require_relative "arpaka/ruby"
  require_relative "arpaka/plugins"

  def self.generate(ruby_source: nil, parse_y: nil, class_name: "RubyParser", ast_type: :detailed)
    Ruby.generate(ruby_source: ruby_source, parse_y: parse_y, class_name: class_name, ast_type: ast_type)
  end

  def self.compile(ruby_source: nil, parse_y: nil, class_name: "RubyParser", ast_type: :detailed)
    Ruby.compile(ruby_source: ruby_source, parse_y: parse_y, class_name: class_name, ast_type: ast_type)
  end
end
