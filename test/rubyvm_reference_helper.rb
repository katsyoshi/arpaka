# frozen_string_literal: true

# Parses sample sources with RubyVM without its warnings about them, such as
# unused variables, which would hide warnings about Arpaka itself.
module RubyVMReference
  # RubyVM reads $VERBOSE of the root box, not of the box that calls it.
  VERBOSE_BINDING = Ruby::Box.enabled? ? Ruby::Box.root.eval("binding") : binding

  module_function

  # Whether the running Ruby is older than the release that fixed one of its bugs.
  def ruby_before?(version)
    Gem::Version.new(RUBY_VERSION) < Gem::Version.new(version)
  end

  def parse(source, **options)
    verbose = VERBOSE_BINDING.eval("$VERBOSE")
    VERBOSE_BINDING.eval("$VERBOSE = nil")
    RubyVM::AbstractSyntaxTree.parse(source, **options)
  ensure
    VERBOSE_BINDING.eval("$VERBOSE = #{verbose.inspect}")
  end

  # RubyVM represents keyword arguments as HASH, like hash literals.
  def keyword_arguments_as_hash(tree)
    return tree unless tree.is_a?(Array)

    tree = tree.map { |item| keyword_arguments_as_hash(item) }
    tree.first == :keyword_arguments ? [:hash, *tree.drop(1)] : tree
  end
end
