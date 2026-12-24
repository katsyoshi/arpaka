# frozen_string_literal: true

require "test_helper"
require_relative "../../tool/external_sources"
require_relative "../generated_frontend_helper"

class Trick22Test < Test::Unit::TestCase
  TRICK_ROOT = ExternalSources.path("trick22")

  test "parses every trick22 Ruby file" do
    omit("Run rake test:sources") unless TRICK_ROOT

    files = Dir[File.join(TRICK_ROOT, "**", "*.rb")].sort

    assert_equal(12, files.length)
    files.each do |path|
      assert_nothing_raised("#{path}: generated frontend parses this file") do
        GeneratedRubyFrontend.parse(File.read(path), filename: path)
      end
    end
  end

  test "parses the tompng entry with command regexp arguments" do
    omit("Run rake test:sources") unless TRICK_ROOT

    source = File.read(File.join(TRICK_ROOT, "04-tompng", "entry.rb"))
    assert_nothing_raised { GeneratedRubyFrontend.parse(source, filename: "04-tompng/entry.rb") }
  end

  test "does not treat an operator method call as a heredoc" do
    assert_nothing_raised { GeneratedRubyFrontend.parse("receiver.<<value\n") }
  end

  test "keeps receiver operators and local variable indexing in nested ternaries" do
    source = <<~'RUBY'
      r=[]
      h=""
      r["/ "] ? s.<<(h) : r ["/g"] ? (h[/:.+l/] = ?: "image/gif") : other
      (1..2).map { _1. /(383r) }
    RUBY

    assert_nothing_raised { GeneratedRubyFrontend.parse(source) }
  end
end
