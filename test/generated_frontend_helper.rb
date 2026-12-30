# frozen_string_literal: true

require "test_helper"
require "tempfile"

RUBY_SOURCE = File.expand_path("../vendor/ruby", __dir__)
RUBY_4_0_SOURCE = File.expand_path("../vendor/ruby-4.0", __dir__)
RUBY_4_1_SOURCE = File.expand_path("../vendor/ruby-4.1", __dir__)
GeneratedRubyFrontend = Arpaka.compile(ruby_source: RUBY_SOURCE,
  class_name: "TestRubyFrontend")

module CapturedWarnings
  # Ruby Box gives each box its own $stderr, and `warn` does not write to it.
  def capture_warnings
    Tempfile.create do |file|
      original = STDERR.dup
      STDERR.reopen(file)
      begin
        result = yield
      ensure
        STDERR.reopen(original)
        original.close
      end
      [result, File.read(file.path)]
    end
  end
end
