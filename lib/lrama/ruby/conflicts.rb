# frozen_string_literal: true

module Lrama
  module Ruby
    # Describes shift/reduce and reduce/reduce conflicts. Loaded where Lrama is.
    module Conflicts
      # Returns nil if the grammar has exactly the expected shift/reduce conflicts
      # and no reduce/reduce conflicts.
      def self.message(states, filename, expected)
        return if states.rr_conflicts_count.zero? && states.sr_conflicts_count == expected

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

      def self.describe_reduction(reduction)
        rule = reduction.item.rule
        "reduce rule #{rule.id} (line #{rule.lineno}: #{rule.display_name})"
      end
      private_class_method :describe_reduction
    end
  end
end
