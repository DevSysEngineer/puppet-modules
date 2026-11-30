# frozen_string_literal: true

require 'project_lint/repeated_identifier'
require 'project_lint/section_layout'
require 'project_lint/token_helpers'

module ProjectLint
  # Native checks and their local analyses.
  module Checks
    # Extract repeated names using the original AST and the live native lint tokens.
    module RepeatedHardcodedIdentifier
      include SectionLayout
      include TokenHelpers

      # Keep original byte ranges when two identifiers share a string. Interpolation expressions stay verbatim.
      class LiteralEdit
        attr_reader :first, :last

        def initialize(node, first)
          @node = node
          @first = first
          @original = node.locator.extract_text(node.offset, node.length)
          @expected = @original
          @last = closing_token(first)
          @edits = []
        end

        def closing_token(first)
          current = first
          size = 0
          while current
            size += current.to_manifest.bytesize
            return current if size == @original.bytesize
            break if size > @original.bytesize

            current = current.next_token
          end
          nil
        end

        def validate!(live)
          return if live == @expected || simple_quote_change?(live)

          raise PuppetLint::NoFix
        end

        def simple_quote_change?(live)
          @edits.empty? && first.equal?(last) && %i[STRING SSTRING].include?(first.type) &&
            @node.is_a?(Ast::M::LiteralString) && first.value == @node.value && !live.match?(/[\\$\n]/)
        end

        def plan(matches, name)
          raise PuppetLint::NoFix if @original.match?(/[\\\r\n]/)

          edits = @edits + matches.map { |match| edit_range(match, name) }
          source = render(edits.sort_by(&:first))
          replacement = PuppetLint::Lexer.new.tokenise(source)
          raise PuppetLint::NoFix unless replacement.map(&:to_manifest).join == source

          [edits, source, replacement]
        end

        def edit_range(match, name)
          node = match.segment.node
          start = node.offset - @node.offset
          start += 1 if start.zero? && quoted?
          raise PuppetLint::NoFix unless @original.byteslice(start, node.value.bytesize) == node.value

          [start + match.start, start + match.finish, name]
        end

        def quoted?
          @original.start_with?("'", '"')
        end

        def render(edits)
          start = quoted? ? 1 : 0
          finish = @original.bytesize - start
          return "$#{edits.first.last}" if whole_value?(edits, start, finish)

          result = +'"'
          edits.each do |left, right, name|
            result << unchanged(start, left) << "${#{name}}"
            start = right
          end
          result << unchanged(start, finish) << '"'
        end

        def whole_value?(edits, start, finish)
          edits.one? && edits.first.take(2) == [start, finish]
        end

        def unchanged(start, finish)
          text = @original.byteslice(start...finish)
          @original.start_with?("'") ? text.gsub(/["$]/) { |char| "\\#{char}" } : text
        end

        def accept(edits, source, replacement)
          @edits = edits
          @expected = source
          @first = replacement.first
          @last = replacement.last
        end
      end

      # Identify existing names and templates that observe the caller's variable scope.
      module Names
        DYNAMIC_READS = %w[getvar defined template inline_template epp inline_epp].freeze
        BUILTINS = %w[name title facts trusted server_facts environment].freeze

        def collect_names
          @names = Hash.new { |hash, scope| hash[scope] = [] }.compare_by_identity
          @enclosing = {}.compare_by_identity
          @qualified = []
          @dynamic = {}.compare_by_identity
          ast.nodes.each { |node, parents| record_names(node, parents) }
        end

        def record_names(node, parents)
          owners = parents.select { |parent| parent.equal?(ast.program) || RepeatedIdentifier.scope?(parent) }
          @enclosing[node] = owners.last if node.is_a?(Ast::M::LambdaExpression)
          owners.each { |owner| @dynamic[owner] = true } if dynamic_read?(node)
          reserve_name(variable_name(node), owners)
        end

        def dynamic_read?(node)
          DYNAMIC_READS.include?(RepeatedIdentifier.call_name(node))
        end

        def variable_name(node)
          case node
          when Ast::M::Parameter then node.name
          when Ast::M::VariableExpression then node.expr.value.to_s
          end
        end

        def reserve_name(name, owners)
          return unless name

          @qualified << name.split('::').last if name.include?('::')
          owners.each { |owner| @names[owner] << name }
        end

        def free_name(group)
          base = group.variable_name
          reserved = visible_names(group.scope) + @qualified + BUILTINS + newly_introduced_names
          return base unless reserved.include?(base)

          suffix = 2
          suffix += 1 while reserved.include?("#{base}_#{suffix}")
          "#{base}_#{suffix}"
        end

        def visible_names(scope)
          outer = @enclosing[scope]
          outer ? @names[scope] + visible_names(outer) : @names[scope]
        end

        def newly_introduced_names
          tokens.filter_map do |piece|
            piece.value if %i[VARIABLE UNENC_VARIABLE].include?(piece.type) && !@known_pieces.key?(piece)
          end
        end
      end

      # Anchor the declaration to a live statement and leave leading comments with their original owner.
      module Placement
        def insert_declaration(group, name, plans)
          scope = group.scope
          raise PuppetLint::NoFix if @dynamic[scope] || (scope.is_a?(Ast::M::HostClassDefinition) && scope.parent_class)

          anchor = insertion_anchor(group.first_statement)
          validate_order(anchor, plans)
          declaration = declaration_tokens(anchor, name, group.value)
          insert_at(anchor, declaration)
          @names[scope] << name
        end

        def insertion_anchor(statement)
          nodes = [statement] + ast.descendants(statement)
          start = nodes.select { |node| node.length.positive? }.min_by(&:offset)
          raise PuppetLint::NoFix unless start

          anchor = @positions[[start.line, start.pos]]
          raise PuppetLint::NoFix unless anchor && tokens.include?(anchor)

          leading_comment(anchor) || anchor
        end

        def leading_comment(anchor)
          line = @comments[[anchor.line, anchor.column]]
          return unless line

          comment = @positions[[line, manifest_lines[line - 1].index(/\S/) + 1]]
          raise PuppetLint::NoFix unless comment && !comment.value.match?(/lint:|SPDX-|Copyright|^\s*@/i)

          comment
        end

        def declaration_tokens(anchor, name, value)
          indent = line_prefix(anchor)
          raise PuppetLint::NoFix unless indent.match?(/\A[ \t]*\z/) && !ignored_span?(anchor, anchor)

          newline = manifest_lines[anchor.line - 1].end_with?("\r") ? "\r\n" : "\n"
          PuppetLint::Lexer.new.tokenise("$#{name} = '#{value}'#{newline}#{newline}#{indent}")
        end

        def insert_at(anchor, declaration)
          index = tokens.index(anchor)
          declaration.each_with_index do |piece, offset|
            add_token(index + offset, piece)
            @known_pieces[piece] = true
          end
        end

        def validate_order(anchor, plans)
          index = tokens.index(anchor)
          raise PuppetLint::NoFix unless index && plans.all? { |edit, _plan| index <= tokens.index(edit.first) }
        end
      end

      include Names
      include Placement

      def check
        @analysis = RepeatedIdentifier.new(ast)
        @groups = @analysis.groups
        return if @groups.empty?

        @groups.each_with_index { |group, index| report(group, index) }
        prepare_fixes if PuppetLint.configuration.fix
      end

      def report(group, index)
        first = group.matches.first.segment.node
        message = "Hardcoded identifier '#{group.value}' is used multiple times within the same scope. " \
                  'Consider using a variable.'
        notify(:warning, message: message, line: first.line, column: first.pos, edit: index)
      end

      def prepare_fixes
        @positions = token_positions
        @comments = section_starts
        @strings = {}.compare_by_identity
        @known_pieces = {}.compare_by_identity
        tokens.each { |piece| @known_pieces[piece] = true }
        collect_names
      end

      def literal(part)
        @strings[part.string] ||= LiteralEdit.new(part.string, @positions[[part.string.line, part.string.pos]])
      end

      def validate_literal(edit)
        raise PuppetLint::NoFix unless edit.first && edit.last && !ignored_span?(edit.first, edit.last)

        edit.validate!(token_span(edit.first, edit.last).map(&:to_manifest).join)
      end

      def fix(problem)
        group = @groups.fetch(problem[:edit])
        extract(group)
      rescue PuppetLint::NoFix
        raise unless resolved_by_another_fix?(group)
      end

      # An earlier native fix can replace an entire resource-title list, including our original anchors.
      def resolved_by_another_fix?(group)
        live = tokens.map(&:to_manifest).join
        return false if live == manifest_lines.join("\n")

        if @reviewed_source != live
          @remaining_names = RepeatedIdentifier.new(Ast.new(live)).groups.map(&:value)
          @reviewed_source = live
        end
        !@remaining_names.include?(group.value)
      rescue Puppet::ParseError
        false
      end

      def extract(group)
        binding = @analysis.binding(group)
        name = binding ? binding.binding_name : free_name(group)
        uses = group.matches.reject { |match| match.segment.equal?(binding) }
        plans = replacements(uses, name)
        binding ? validate_binding(binding, plans) : insert_declaration(group, name, plans)
        plans.each { |edit, plan| apply_replacement(edit, plan) }
      end

      def replacements(uses, name)
        uses.group_by { |match| literal(match.segment) }.map do |edit, matches|
          validate_literal(edit)
          [edit, edit.plan(matches, name)]
        end
      end

      def apply_replacement(edit, plan)
        replace_tokens(edit.first, edit.last, plan.last)
        plan.last.each { |piece| @known_pieces[piece] = true }
        edit.accept(*plan)
      end

      def validate_binding(binding, plans)
        edit = literal(binding)
        validate_literal(edit)
        equals = edit.first.prev_code_token
        variable = equals&.prev_code_token
        raise PuppetLint::NoFix unless equals&.type == :EQUALS && variable&.type == :VARIABLE &&
                                       variable.value == binding.binding_name

        validate_order(edit.last, plans)
      end
    end

    PuppetLint.new_check(:project_repeated_hardcoded_identifier) { include RepeatedHardcodedIdentifier }
  end
end
