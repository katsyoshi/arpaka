# frozen_string_literal: true

# Parses sample sources with RubyVM without its warnings about them, such as
# unused variables, which would hide warnings about Arpaka itself.
module RubyVMReference
  # RubyVM reads $VERBOSE of the root box, not of the box that calls it.
  VERBOSE_BINDING = Ruby::Box.enabled? ? Ruby::Box.root.eval("binding") : binding

  module_function

  def parse(source, **options)
    verbose = VERBOSE_BINDING.eval("$VERBOSE")
    VERBOSE_BINDING.eval("$VERBOSE = nil")
    RubyVM::AbstractSyntaxTree.parse(source, **options)
  ensure
    VERBOSE_BINDING.eval("$VERBOSE = #{verbose.inspect}")
  end
end
