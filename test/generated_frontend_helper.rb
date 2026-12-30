# frozen_string_literal: true

require "test_helper"

RUBY_SOURCE = File.expand_path("../vendor/ruby", __dir__)
RUBY_4_0_SOURCE = File.expand_path("../vendor/ruby-4.0", __dir__)
RUBY_4_1_SOURCE = File.expand_path("../vendor/ruby-4.1", __dir__)
GeneratedRubyFrontend = Arpaka.compile(ruby_source: RUBY_SOURCE,
  class_name: "TestRubyFrontend")
