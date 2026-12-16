# frozen_string_literal: true

require 'project_lint/section_layout'
require 'project_lint/token_helpers'
require 'project_lint/variable_prefix'

module ProjectLint
  # Native project lint checks.
  module Checks
    # Change only variable tokens, after verifying every occurrence of the binding.
    module VariablePrefix
      include SectionLayout
      include TokenHelpers

      def check
        @edits = []
        ProjectLint::VariablePrefix.new(ast).each do |candidate, uses, reason|
          report(candidate, uses, reason)
        end
      end

      def report(candidate, uses, reason)
        message = "Variable $#{candidate.name} repeats its scope prefix"
        message += reason ? " [review] #{reason}" : ", use $#{candidate.target}"
        if PuppetLint.configuration.fix && !reason
          edit = @edits.size
          @edits << rename_tokens(uses, candidate)
        end
        notify(:warning, message: message, line: candidate.node.line, column: candidate.node.pos, edit: edit)
      end

      VARIABLE_TYPES = %i[VARIABLE UNENC_VARIABLE].freeze

      def rename_tokens(uses, candidate)
        @positions ||= token_positions
        @names_by_token ||= variable_names
        uses.map do |node|
          original = node.expr.value
          piece = @positions[[node.line, node.pos]]
          [piece, original, original.delete_suffix(candidate.name) + candidate.target]
        end
      end

      def variable_names
        tokens.filter_map { |piece| [piece, piece.value] if VARIABLE_TYPES.include?(piece.type) }.to_h
      end

      def fix(problem)
        raise PuppetLint::NoFix unless problem[:edit]

        changes = @edits.fetch(problem[:edit])
        raise PuppetLint::NoFix unless safe_changes?(changes)

        changes.each do |piece, _original, replacement|
          piece.raw = "$#{replacement}" if piece.raw
          piece.value = replacement
          @names_by_token[piece] = replacement
        end
      end

      def safe_changes?(changes)
        !changes.empty? && changes.all? { |piece, original, _| editable?(piece, original) } &&
          !new_reference?(*changes.first.drop(1))
      end

      def editable?(piece, original)
        piece && tokens.include?(piece) && VARIABLE_TYPES.include?(piece.type) &&
          piece.value == original && [nil, "$#{original}"].include?(piece.raw) && !ignored_span?(piece, piece)
      end

      # Another fix can introduce a read or occupy the destination after check ran.
      def new_reference?(original, replacement)
        names = [original, replacement].map { |name| name.split('::').last }
        tokens.any? do |piece|
          VARIABLE_TYPES.include?(piece.type) && @names_by_token[piece] != piece.value &&
            names.include?(piece.value.split('::').last)
        end
      end
    end
    PuppetLint.new_check(:project_variable_prefix) { include VariablePrefix }
  end
end
