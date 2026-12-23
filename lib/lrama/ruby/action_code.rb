# frozen_string_literal: true

require_relative "action_scanner"

module Lrama
  module Ruby
    # Loaded only in the generator's box. Ruby strings, comments, regular
    # expressions and instance variables must not become grammar references.
    module ActionReferences
      def ruby_short_reference?(offset)
        references
        @ruby_short_references.include?(offset)
      end

      private

      def _references
        result = ActionScanner.new(s_value, filename: location.grammar_file.path,
          line: location.first_line, column: location.first_column).scan
        # The scanner counts bytes, while Lrama replaces references by character.
        column = ->(offset) { s_value.byteslice(0, offset).length }
        @ruby_short_references = result.references.select(&:short_interpolation)
          .map { |reference| column.call(reference.first_column) }
        result.references.map do |reference|
          attributes = if reference.number
            { number: reference.number, index: reference.number }
          else
            { name: reference.name }
          end
          Grammar::Reference.new(type: reference.type, **attributes,
            first_column: column.call(reference.first_column), last_column: column.call(reference.last_column))
        end
      rescue ActionScanner::Error => error
        raise Backend::Error, error.message
      end
    end

    module ActionLexer
      def lex_c_code
        return super unless @end_symbol == "}"

        reset_first_position
        result = ActionScanner.new(@scanner.rest, filename: @grammar_file.path,
          line: line, column: column).scan(action: true)
        code = @scanner.string.byteslice(@scanner.pos, result.end_offset)
        @scanner.pos += code.bytesize
        @line += code.count("\n")
        @head = @scanner.pos - code.bytesize + code.b.rindex("\n") + 1 if code.include?("\n")
        [:C_DECLARATION, Lexer::Token::UserCode.new(s_value: code, location: location)]
      rescue ActionScanner::Error => error
        raise Backend::Error, error.message
      end
    end

    # Lrama expands inline rules into C statements. Emit Ruby ones instead, with
    # ordinary references for values that are on the parser stack.
    module InlineActions
      private

      def action_prefix(_previous, _location_setup = "")
        prefix = +""
        if @binds_value
          target = @on_stack ? "yyval" : @value
          prefix << " #{target} = #{@size.zero? ? "nil" : stack_value(@index + 1)};"
        end
        prefix << "\n#{@inline_code}\n" if @inline_code
        prefix
      end

      def stack_value(position)
        "$#{position}"
      end

      def rewrite_inline_value(code, reference)
        if @inline_code && !@binds_value
          location = code.location.partial_location(reference.first_column, reference.last_column)
          raise Backend::Error, location.generate_error_message(
            "Inline rule '#{@rule.name}' must assign to $$ before its value can be read."
          )
        end
        super
      end

      def replace_references(code)
        super do |reference|
          replacement = yield reference
          if replacement && !replacement.start_with?("$") && code.ruby_short_reference?(reference.first_column)
            replacement = "{#{replacement}}"
          end
          replacement
        end
      end
    end
  end
end

Lrama::Lexer::Token::UserCode.prepend(Lrama::Ruby::ActionReferences)
Lrama::Lexer.prepend(Lrama::Ruby::ActionLexer)
Lrama::Grammar::Inline::Action.prepend(Lrama::Ruby::InlineActions)
