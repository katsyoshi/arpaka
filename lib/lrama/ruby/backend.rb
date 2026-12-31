# frozen_string_literal: true

require "lrama"
require "ripper"
require_relative "parser_emitter"

module Lrama
  module Ruby
    class Backend
      class Error < StandardError; end

      def generate(source, filename:, class_name:, mode:, allow_error_rules: false)
        recognizer = mode == :recognizer
        grammar = parse(source, filename)
        validate_features!(grammar, allow_error_rules: allow_error_rules) unless recognizer

        states = Lrama::States.new(grammar, Lrama::Tracer.new($stderr))
        states.compute
        states.compute_ielr if grammar.ielr_defined?
        if states.rr_conflicts_count.positive? || states.sr_conflicts_count != (grammar.expect || 0)
          raise Error, conflict_message(states, filename, grammar.expect || 0)
        end
        context = Lrama::Context.new(states)
        tokens = token_names(grammar)
        rules = recognizer ? [] : grammar.rules.select(&:token_code)
        translated = rules.to_h { |rule| [rule, translate_action(rule)] }
        actions = translated.map { |rule, code| "    when #{rule.id + 1}\n#{code}\n" }.join
        source = ParserEmitter.new.emit(class_name: class_name, context: context, tokens: tokens,
          actions: actions, recognizer: recognizer, configuration: recognizer ? {} : configuration(grammar))
        validate_syntax!(source, translated, filename)
        source
      end

      private

      def parse(source, filename)
        grammar = Lrama::Parser.new(source, filename).parse
        unless grammar.no_stdlib
          path = Lrama::Command::STDLIB_FILE_PATH
          stdlib = Lrama::Parser.new(File.read(path), path).parse
          grammar.prepend_parameterized_rules(stdlib.parameterized_rules)
        end
        grammar.prepare
        grammar.validate!
        grammar
      rescue Racc::ParseError, RuntimeError => error
        # Lrama raises plain RuntimeErrors for invalid grammars. Subclasses are bugs.
        raise unless error.is_a?(Racc::ParseError) || error.instance_of?(RuntimeError)

        raise Error, "Invalid grammar: #{error.message}"
      end

      def configuration(grammar)
        initial_action = grammar.initial_action&.token_code
        if initial_action && !initial_action.references.empty?
          raise Error, "%initial-action cannot refer to grammar symbols"
        end
        {
          parse_param: parameter_name(grammar.parse_params, "%parse-param", reserved: %w[rule values length yyval]),
          lex_param: parameter_name(grammar.lex_params, "%lex-param"),
          hooks: {
            after_shift: grammar.after_shift&.s_value,
            before_reduce: grammar.before_reduce&.s_value,
            after_reduce: grammar.after_reduce&.s_value
          }.compact,
          initial_action: initial_action&.s_value,
          class_code: grammar.percent_codes.map(&:code).join("\n")
        }
      end

      def parameter_name(declarations, directive, reserved: [])
        return if declarations.empty?
        raise Error, "#{directive} can be declared only once" if declarations.length > 1

        name = declarations.first.strip
        if reserved.include?(name)
          raise Error, "#{directive} parameter #{name.inspect} is reserved by the Ruby action runtime"
        end
        unless /\A[a-z_][a-zA-Z_0-9]*\z/.match?(name) && Ripper.sexp("def parameter(#{name}); end")
          raise Error, "#{directive} requires a Ruby parameter name, such as { context }"
        end
        name
      end

      def translate_action(rule)
        code = rule.token_code.s_value.dup
        position = rule.position_in_original_rule_rhs || rule.rhs.length
        rule.token_code.references.reverse_each do |reference|
          replacement = if reference.type == :index
            raise Error, "$:$ is not supported" if reference.name == "$"
            "(#{reference.index - position - 1})"
          elsif reference.name == "$"
            "yyval"
          else
            "values[#{reference.index - position - 1}]"
          end
          if rule.token_code.ruby_short_reference?(reference.first_column)
            replacement = "{#{replacement}}"
          end
          code[reference.first_column...reference.last_column] = replacement
        end
        code
      end

      # Code of the grammar is copied into the parser, which is not run here.
      def validate_syntax!(source, actions, filename)
        return unless (error = syntax_error(source))

        # An action of its own shows the lines of the grammar instead of the parser.
        actions.each do |rule, code|
          line = rule.token_code.line
          reason = syntax_error("def action(values, yyval)\n#{code}\nend", filename, line - 1)
          next unless reason

          raise Error, "Invalid Ruby in the action at #{filename}:#{line} for the rule `#{rule.display_name}`:\n#{reason}"
        end
        raise Error, "Invalid generated Ruby for #{filename}: #{error}"
      end

      def syntax_error(code, filename = "(generated parser)", line = 1)
        RubyVM::InstructionSequence.compile(code, filename, filename, line)
        nil
      rescue SyntaxError => error
        error.message
      end

      def token_names(grammar)
        grammar.terms.each_with_object({}) do |term, names|
          next if term.error_symbol? || term.undef_symbol?
          names[term.id.name] = term.token_id
          if term.id.char?
            names[term.token_id.chr(Encoding::UTF_8)] = term.token_id
          end
          if term.alias_name&.start_with?('"')
            names[term.alias_name[1...-1]] = term.token_id
          end
        end
      end

      def validate_features!(grammar, allow_error_rules:)
        unsupported = []
        unsupported << "%locations" if grammar.locations
        unsupported << "%union" if grammar.union
        unsupported << "%code (expected %code ruby)" if grammar.percent_codes.any? { |section| section.name != "ruby" }
        unsupported << "prologue" unless grammar.aux.prologue.to_s.strip.empty?
        unsupported << "epilogue" unless grammar.aux.epilogue.to_s.strip.empty?
        {
          "%after-shift-error-token" => grammar.after_shift_error_token,
          "%after-pop-stack" => grammar.after_pop_stack
        }.each { |name, value| unsupported << name if value }
        unsupported << "%printer" unless grammar.printers.empty?
        unsupported << "%error-token" unless grammar.error_tokens.empty?
        unsupported << "%destructor" if grammar.symbols.any?(&:destructor)
        unsupported << "typed symbols" if grammar.symbols.any?(&:tag)
        if !allow_error_rules && grammar.rules.any? { |rule| rule.rhs.include?(grammar.error_symbol) }
          unsupported << "error recovery rules"
        end
        raise Error, "Not supported by the Ruby backend yet: #{unsupported.join(', ')}" unless unsupported.empty?
      end

      def conflict_message(states, filename, expected)
        lines = ["#{filename}: Unresolved conflicts: #{states.sr_conflicts_count} shift/reduce, " \
          "#{states.rr_conflicts_count} reduce/reduce (expected #{expected} shift/reduce, 0 reduce/reduce)"]
        states.states.each do |state|
          state.conflicts.each do |conflict|
            symbols = conflict.symbols.map(&:display_name).join(", ")
            description = if conflict.type == :shift_reduce
              "shift to state #{conflict.shift.to_state.id} or #{describe_reduction(conflict.reduce)}"
            else
              "#{describe_reduction(conflict.reduce1)} or #{describe_reduction(conflict.reduce2)}"
            end
            lines << "  State #{state.id} on #{symbols}: #{description}"
          end
        end
        lines.join("\n")
      end

      def describe_reduction(reduction)
        rule = reduction.item.rule
        "reduce rule #{rule.id} (line #{rule.lineno}: #{rule.display_name})"
      end
    end
  end
end
