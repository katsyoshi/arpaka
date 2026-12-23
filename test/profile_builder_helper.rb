# frozen_string_literal: true

require "erb"

# Checks Action mappings without the matching parse.y, which is not vendored
# for older Ruby versions.
module ProfileBuilder
  TEMPLATE = File.expand_path("../lib/arpaka/ruby/runtime/detailed/builder.rb.erb", __dir__)

  def self.undefined_methods(profile)
    source = ERB.new(File.read(TEMPLATE), trim_mode: "-")
      .result_with_hash(rules: [], runtime: profile.fetch("runtime"))
    namespace = Module.new
    namespace.module_eval(source)
    called = profile.fetch("actions").values.flat_map { |_, code| code.scan(/@builder\.(\w+[?!]?)/).flatten }
    called.uniq.map(&:to_sym) - namespace.const_get(:Builder, false).public_instance_methods
  end
end
