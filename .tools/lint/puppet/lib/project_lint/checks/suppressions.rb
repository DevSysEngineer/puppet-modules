# frozen_string_literal: true

require 'project_lint/rules'

# Project-owned Puppet lint rules.
module ProjectLint
  # Native checks and their local analyses.
  module Checks
    # Restrict real lint controls while allowing ordinary prose mentioning directives.
    module Suppressions
      def check
        allowed = Rules.load.suppressions_allowed
        tokens.each do |token|
          next unless %i[COMMENT MLCOMMENT SLASH_COMMENT].include?(token.type)
          next unless token.value.strip.match?(/\Alint:(?:ignore|endignore)\b/)
          next if permitted_controls?(token.value, allowed)

          notify(:error, message: "Only targeted #{allowed.join(' and ')} suppressions are allowed; " \
                                  'fix other lint violations', line: token.line, column: token.column)
        end
      end

      def permitted_controls?(value, allowed)
        controls = value.strip.split.take_while { |word| word.start_with?('lint:') }
        controls == ['lint:endignore'] || (controls.any? && controls.all? do |control|
          allowed.include?(control.delete_prefix('lint:ignore:'))
        end)
      end
    end
    PuppetLint.new_check(:project_suppressions) { include Suppressions }
  end
end
