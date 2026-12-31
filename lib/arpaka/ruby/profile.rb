# frozen_string_literal: true

require "json"

module Arpaka
  module Ruby
    module Profile
      # A development snapshot of Ruby between 4.0 and 4.1, pinned in source.json.
      CURRENT = {
        "name" => "ruby-4.1-dev",
        "recorded_rules" => "upstream_rules.json",
        "actions" => ::Arpaka::Ruby::Actions::ACTIONS,
        # Rule numbers are stable only within one parse.y revision.  Keep
        # this Ruby 4.0-specific reduction keyed by its grammar signature so
        # the shared action table cannot accidentally apply the old action to
        # a shifted rule number.
        "compatibility_actions" => {
          ["top_stmt", ["keyword_BEGIN", "begin_block"]] =>
            ["ported", "@builder.begin_block($2)"],
          ["stmt_or_begin", ["keyword_BEGIN", "$@5", "begin_block"]] =>
            ["ported", "@builder.begin_block($3)"],
          ["def_endless_method_endless_command", ["defn_head", "f_opt_paren_args", "'='", "endless_command"]] =>
            ["ported", "@builder.def_node($1, $2, @builder.body_nodes($4))"],
          ["def_endless_method_endless_command", ["defs_head", "f_opt_paren_args", "'='", "endless_command"]] =>
            ["ported", "@builder.singleton_method_node($1[0], $1[2], $2, @builder.body_nodes($4))"],
          ["def_endless_method_endless_arg", ["defn_head", "f_opt_paren_args", "'='", "endless_arg"]] =>
            ["ported", "@builder.def_node($1, $2, @builder.body_nodes($4))"],
          ["def_endless_method_endless_arg", ["defs_head", "f_opt_paren_args", "'='", "endless_arg"]] =>
            ["ported", "@builder.singleton_method_node($1[0], $1[2], $2, @builder.body_nodes($4))"],
          ["begin_block", ["block_open", "compstmt_top_stmts", "'}'"]] =>
            ["pass_through", "$2"],
          ["stmt", ["k_END", "block_open", "compstmt_stmts", "'}'"]] =>
            ["ported", "@builder.end_block($3)"],
          ["mlhs_basic", ["mlhs_head", "tSTAR", "mlhs_node", "','", "mlhs_items_mlhs_item"]] =>
            ["ported", "@builder.multiple_assign_post($1, $3, $5)"],
          ["mlhs_basic", ["mlhs_head", "tSTAR", "','", "mlhs_items_mlhs_item"]] =>
            ["ported", "@builder.multiple_assign_post($1, :NODE_SPECIAL_NO_NAME_REST, $4)"],
          ["mlhs_basic", ["tSTAR", "mlhs_node", "','", "mlhs_items_mlhs_item"]] =>
            ["ported", "@builder.multiple_assign_post([], $2, $4)"],
          ["mlhs_basic", ["tSTAR", "','", "mlhs_items_mlhs_item"]] =>
            ["ported", "@builder.multiple_assign_post([], :NODE_SPECIAL_NO_NAME_REST, $3)"],
          ["f_opt_primary_value", ["f_arg_asgn", "f_eq", "primary_value"]] =>
            ["ported", "@builder.parameter(:optional, $1, $3)"],
          ["f_opt_arg_primary_value", ["f_opt_arg_primary_value", "','", "f_opt_primary_value"]] =>
            ["ported", "@builder.parameter_list($1, $3)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_arg", "','", "f_opt_arg_primary_value", "','", "f_rest_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest(@builder.parameter_list($1, $3), $5), $6)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_arg", "','", "f_opt_arg_primary_value", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest(@builder.parameter_list($1, $3), $5, $7), $8)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_arg", "','", "f_opt_arg_primary_value", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list($1, $3, $4)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_arg", "','", "f_opt_arg_primary_value", "','", "f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list($1, $3, $5, $6)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_arg", "','", "f_rest_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3), $4)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_arg", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3, $5), $6)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_opt_arg_primary_value", "','", "f_rest_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3), $4)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_opt_arg_primary_value", "','", "f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest($1, $3, $5), $6)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_opt_arg_primary_value", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list($1, $2)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_opt_arg_primary_value", "','", "f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list($1, $3, $4)"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_rest_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "(@builder.append_block_rest([], $1) + Array($2)).freeze"],
          ["args-list_primary_value_opt_args_tail_block_args_tail_none",
            ["f_rest_arg", "','", "f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list(@builder.append_block_rest([], $1, $3), $4)"],
          ["block_param", ["f_arg", "excessed_comma"]] =>
            ["ported", "@builder.excessed_comma($1)"],
          ["block_param", ["f_arg", "opt_args_tail_block_args_tail_none"]] =>
            ["ported", "@builder.parameter_list($1, $2)"],
          ["block_param", ["tail-only-args_block_args_tail"]] =>
            ["ported", "@builder.parameter_list($1)"],
        }.freeze,
        "additional_expected_conflicts" => 0,
        "runtime" => {
          "ast_nodes" => %w[self assignment singleton_method singleton_class pattern keyword_arguments].freeze,
          "builder_methods" => %w[self assignment singleton_method singleton_class pattern keyword_arguments rescue].freeze,
          # What the check for expressions without a value looks into, besides
          # conditions and the last statement.
          "valueless" => %w[rescue case statements].freeze,
          # Ruby 4.0 rejects `in [a, 1 | 2]`. Other versions reject only
          # variables within the alternatives.
          "alternatives_after_capture" => false,
          "lexer" => {
            "source_text_tokens" => %w[tOP_ASGN tUMINUS tUPLUS].freeze,
            "leading_logical_operators" => true
          }.freeze
        }.freeze
      }.freeze

      def self.select(grammar)
        if grammar.rules.any? { |rule| rule.lhs.id.name == "f_endless_args" }
          ruby_4_1
        elsif grammar.rules.any? { |rule| rule.lhs.id.name == "value_expr_command" } &&
          grammar.rules.none? { |rule| rule.lhs.id.name == "f_empty_arg" }
          ruby_4_0
        elsif grammar.rules.any? { |rule| rule.lhs.id.name == "value_expr_command" }
          CURRENT
        elsif grammar.rules.any? { |rule| rule.lhs.id.name == "top_compstmt" &&
          rule.rhs.any? { |symbol| symbol.id.name == "option_terms" } }
          legacy
        elsif grammar.rules.any? { |rule| rule.lhs.id.name == "top_compstmt" &&
          rule.rhs.any? { |symbol| symbol.id.name == "opt_terms" } }
          legacy_3_3
        else
          raise ::Arpaka::Error, "Unsupported Ruby parse.y profile"
        end
      end

      def self.ruby_4_0
        @ruby_4_0 ||= derive("profiles/ruby_4_0.rb", "ruby-4.0")
      end

      def self.ruby_4_1
        @ruby_4_1 ||= derive("profiles/ruby_4_1.rb", "ruby-4.1")
      end

      # The releases keep most rules of the shared Actions under other numbers. Take
      # over the Actions of the rules with the same shape and add those that changed.
      def self.derive(filename, name)
        changes = load(filename, name)
        CURRENT.merge(changes, "actions" => {}.freeze, "compatibility_actions" => {}.freeze,
          "runtime" => CURRENT.fetch("runtime").merge(changes.fetch("runtime")).freeze,
          "rules" => recorded_actions(CURRENT).merge(changes.fetch("rules")).freeze).freeze
      end

      # Rule ID to a key that does not depend on rule or mid-rule action numbers.
      # The key of a mid-rule action is the part of its host rule before it.
      def self.shapes(rules)
        hosts = {}
        shapes = rules.to_h do |rule|
          shape = rule.fetch("rhs").map { |name| midrule?(name) ? "@" : name }
          rule.fetch("rhs").each_with_index do |name, index|
            hosts[name] = [rule.fetch("lhs"), shape.take(index), :midrule] if midrule?(name)
          end
          [rule.fetch("id"), [rule.fetch("lhs"), shape]]
        end
        rules.each { |rule| shapes[rule.fetch("id")] = hosts.fetch(rule.fetch("lhs")) if midrule?(rule.fetch("lhs")) }
        shapes
      end

      def self.midrule?(name)
        name.match?(/\A\$?@\d+\z/)
      end

      # The Action of each rule ID, or nil for rules without one. The IDs of the
      # profile belong to its recorded grammar and can be shifted in this one, so
      # the Actions are found by the shape of the rule.
      def self.actions(profile, inventory)
        shapes = shapes(inventory)
        actions = profile["rules"] || recorded_actions(profile)
        inventory.to_h do |rule|
          id = rule.fetch("id")
          action = profile.fetch("compatibility_actions")[[rule.fetch("lhs"), rule.fetch("rhs")]] ||
            actions[shapes.fetch(id)]
          [id, action]
        end
      end

      # Messages for the rules without an Action. Rules that are known to be
      # unsupported have one.
      def self.missing_actions(profile, grammar, inventory)
        actions = actions(profile, inventory)
        lines = inventory.to_h { |rule| [rule.fetch("id"), rule.fetch("line")] }
        grammar.rules.reject(&:initial_rule?).filter_map do |rule|
          next if actions[rule.id]

          "parse.y:#{lines.fetch(rule.id)}: no Action for the rule `#{rule.as_comment}`; " \
            "the generated frontend raises UnsupportedSyntax for it."
        end
      end

      def self.expected_conflicts(profile, grammar)
        (grammar.expect || 0) + profile.fetch("additional_expected_conflicts", 0)
      end

      # The Actions of the grammar that the profile was made for, keyed by shape.
      def self.recorded_actions(profile)
        rules = JSON.parse(File.read(File.join(__dir__, profile.fetch("recorded_rules"))))
        shapes = shapes(rules)
        rules.filter_map do |rule|
          action = profile.fetch("compatibility_actions")[[rule.fetch("lhs"), rule.fetch("rhs")]] ||
            profile.fetch("actions")[rule.fetch("id")]
          [shapes.fetch(rule.fetch("id")), action] if action
        end.to_h
      end

      def self.legacy
        @legacy ||= load("profiles/ruby_3_4.rb", "ruby-3.4")
      end

      def self.legacy_3_3
        @legacy_3_3 ||= load("profiles/ruby_3_3.rb", "ruby-3.3")
      end

      def self.load(filename, name)
        box = ::Ruby::Box.new
        profile = box.eval(File.read(File.join(__dir__, filename)))
        unless profile.is_a?(Hash) && profile["name"] == name
          raise ::Arpaka::Error, "Invalid #{name} profile"
        end
        profile.freeze
      rescue SyntaxError, TypeError => error
        raise ::Arpaka::Error, "Ruby profile loading failed: #{error.message}"
      end
    end
  end
end
