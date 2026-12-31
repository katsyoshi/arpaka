# frozen_string_literal: true

module Arpaka
  # Internal API: it can change in any release.
  #
  # A frontend generates parsers for one kind of grammar. Its declaration below is
  # plain data, so that Arpaka can choose a frontend and show its options without
  # loading it. The implementation is loaded into a new Ruby Box for each call and
  # responds to two methods. Both take either `file` or `source_dir`:
  #
  # - `generate` also takes `class_name` and the options of the frontend, and returns
  #   the generated source.
  # - `check` also takes `checks`, a list of check names, and returns a Hash from
  #   these names to the messages of their findings.
  #
  # Expected failures, such as an invalid grammar, are Lrama::Ruby::Error.
  module Plugins
    # `flag` and `values` are arguments of OptionParser#on.
    Option = Data.define(:name, :flag, :description, :values)

    # Findings of a check with `failure` make the command fail. Others are warnings.
    Check = Data.define(:name, :description, :failure) do
      def flag = "--#{name.to_s.tr("_", "-")}"
    end

    CONFLICTS = Check.new(name: :conflicts, failure: true,
      description: "Unexpected shift/reduce and reduce/reduce conflicts")
    STYLE = Check.new(name: :style, failure: false, description: "Warnings of Lrama, such as unused precedence")

    # A directory is a source tree of the frontend if it has all `source_files`. A
    # frontend without `source_files` accepts only a grammar file.
    Frontend = Data.define(:name, :path, :constant, :class_name, :source_files, :options, :checks)

    # Frontend names share their position on the command line with commands. `sample`
    # is the older name of the custom frontend, which is kept until Arpaka 3.0.
    RESERVED_NAMES = %w[generate check help plugin version sample].freeze

    @frontends = {}

    class << self
      def register(frontend)
        name = frontend.name
        raise Error, "Frontend name is reserved: #{name}" if RESERVED_NAMES.include?(name)
        raise Error, "Frontend is already registered: #{name}" if @frontends.key?(name)

        @frontends[name] = frontend
      end

      def [](name)
        @frontends[name]
      end

      def names
        @frontends.keys
      end

      # The frontend for the source tree of a language.
      def detect(directory)
        raise Error, "Not a directory: #{directory}" unless File.directory?(directory)

        candidates = @frontends.values.reject { |frontend| frontend.source_files.empty? }
        found = candidates.select do |frontend|
          frontend.source_files.all? { |file| File.file?(File.join(directory, file)) }
        end
        return found.first if found.one?

        if found.empty?
          supported = candidates.map { |frontend| "#{frontend.name} (#{frontend.source_files.join(", ")})" }
          raise Error, "No frontend for the source tree #{directory}. Supported: #{supported.join("; ")}"
        end
        raise Error, "Several frontends for the source tree #{directory}: #{found.map(&:name).join(", ")}"
      end

      def generate(name, **arguments)
        call(name, :generate, "generation", **arguments)
      end

      def check(name, **arguments)
        call(name, :check, "checks", **arguments)
      end

      private

      def call(name, method, purpose, **arguments)
        frontend = @frontends.fetch(name)
        unless ::Ruby::Box.enabled?
          raise Error, "Ruby Box is required for #{purpose}. Start Ruby with RUBY_BOX=1."
        end

        box = ::Ruby::Box.new
        # A new box does not inherit Bundler's activated load paths.
        box.load_path.replace($LOAD_PATH)
        box.require(File.expand_path("../arpaka.rb", __dir__))
        box.require(frontend.path)
        implementation = frontend.constant.split("::").reduce(box) { |scope, constant| scope.const_get(constant) }
        begin
          implementation.public_send(method, **arguments)
        rescue box::Lrama::Ruby::Error => error
          # Classes of the box are unknown to the caller.
          raise Error, error.message
        end
      end
    end

    register(Frontend.new(
      name: "ruby",
      path: File.expand_path("ruby/plugin.rb", __dir__),
      constant: "Arpaka::Ruby::Plugin",
      class_name: "RubyParser",
      source_files: %w[parse.y COPYING BSDL],
      options: [
        Option.new(name: :ast_type, flag: "--ast-type TYPE", description: "AST output type (default: detailed)",
          values: %w[detailed structured])
      ],
      checks: [
        CONFLICTS,
        Check.new(name: :missing_actions, failure: true, description: "Rules without an Action"),
        Check.new(name: :upstream_changes, failure: false, description: "Differences from the Ruby source recorded in Arpaka"),
        STYLE
      ]
    ))
    register(Frontend.new(
      name: "custom",
      path: File.expand_path("plugins/custom.rb", __dir__),
      constant: "Arpaka::Plugins::Custom",
      class_name: "Parser",
      source_files: [],
      options: [],
      checks: [CONFLICTS, STYLE]
    ))
  end
end
