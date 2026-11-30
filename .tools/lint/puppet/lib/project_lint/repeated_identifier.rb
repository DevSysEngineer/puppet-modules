# frozen_string_literal: true

require 'project_lint/resource_values'

module ProjectLint
  # Analyze names in literal data, keeping Puppet scopes and interpolation expressions distinct.
  class RepeatedIdentifier
    M = Ast::M
    IDENTIFIER = /[a-zA-Z][a-zA-Z0-9]*(?:[-_][a-zA-Z0-9]+)*/.freeze
    WHOLE = /\A#{IDENTIFIER}\z/.freeze
    GENERIC = %w[true false undef simple native yes no on off none default present absent installed latest
                 running stopped enabled disabled file directory link root full purged debug info warning error
                 then elif else fi do done esac].freeze
    SCOPE_TYPES = [M::NamedDefinition, M::LambdaExpression, M::NodeDefinition].freeze
    EXCLUDED = [M::Parameter, M::HeredocExpression, M::TextExpression, M::TypeAlias, M::TypeDefinition].freeze

    # A literal portion of one expression, with its lexical binding context.
    class Segment < Data.define(:node, :string, :parents, :scope, :role, :attribute)
      def value
        node.value
      end

      def external_name?(start, finish)
        prefix = value.byteslice(0, start)
        suffix = value.byteslice(finish..)
        return true if prefix.match?(/(?:\$\{?|::\w*)\z/) || suffix.match?(/\A(?:\w*::|=)/)
        return true if prefix.match?(%r{(?<![\w./-])/(?:usr/)?s?bin/\z}) || prefix.match?(/(?:\A|\s)--?[\w-]*\z/)

        start.zero? && %w[command onlyif unless].include?(attribute) && first_fragment?
      end

      def first_fragment?
        string.equal?(node) || string.segments.first.equal?(node)
      end

      def binding_name
        assignment = parents.last
        return unless assignment.is_a?(M::AssignmentExpression) && assignment.operator == '=' &&
                      assignment.right_expr.equal?(node) && assignment.left_expr.is_a?(M::VariableExpression)

        name = assignment.left_expr.expr.value
        name if name.match?(/\A[a-z_]\w*\z/)
      end

      def atomic_name?
        role == 'package' || (WHOLE.match?(value) && (binding_name || parents.last.is_a?(M::ComparisonExpression)))
      end
    end

    Match = Data.define(:segment, :start, :finish)
    # Naming and placement use evidence from every occurrence in the group.
    class Group < Data.define(:value, :matches)
      def scope
        matches.first.segment.scope
      end

      def variable_name
        prefixes = Ast.variable_prefixes(scope)
        [context_name, value.downcase.tr('-', '_')].compact.each do |candidate|
          name = local_name(candidate, prefixes)
          return name if name
        end
        'identifier'
      end

      def context_name
        exact = matches.map(&:segment).select { |part| part.value == value }
        roles = exact.filter_map(&:role).uniq
        return "#{roles.first}_name" if roles.one?

        attribute_name(exact) if roles.empty?
      end

      def local_name(candidate, prefixes)
        name = candidate
        while (prefix = prefixes.find { |part| name.start_with?(part) })
          name = name.delete_prefix(prefix)
        end
        return name if name == candidate

        name if Puppet::Pops::Patterns::VAR_NAME.match?(name) && !Ast.reserved_variable_name?(name)
      end

      def attribute_name(exact)
        names = exact.filter_map(&:attribute).uniq
        names.first if names.one? && !%w[message content value command].include?(names.first)
      end

      def first_statement
        paths = matches.map { |match| match.segment.parents + [match.segment.node] }
        first = paths.first
        owner = common_block(first, paths) || scope
        first.drop_while { |node| !node.equal?(owner) }[1]
      end

      def common_block(first, paths)
        blocks = first.drop_while { |parent| !parent.equal?(scope) }.grep(M::BlockExpression)
        blocks.reverse_each.find { |block| paths.all? { |path| path.any? { |node| node.equal?(block) } } }
      end
    end

    # Claim disjoint ranges longest first, so a component of a shared name does not generate a second warning.
    class Matcher
      def initialize(parts)
        @words = Hash.new { |hash, word| hash[word] = [] }
        @claimed = Hash.new { |hash, part| hash[part] = [] }.compare_by_identity
        @seeds = parts.flat_map { |part| index(part) }.uniq.reject do |name|
          name.size == 1 || GENERIC.include?(name.downcase)
        end
      end

      def groups
        @seeds.sort_by { |name| [-name.length, name] }.filter_map do |name|
          matches = matches_for(name)
          next if matches.size < 2

          matches.each { |match| @claimed[match.segment] << match }
          Group.new(name, matches.sort_by { |match| match.segment.node.offset })
        end
      end

      def index(part)
        text = part.value
        text.scan(/[[:alnum:]]+/).uniq.each { |word| @words[word] << part }
        return [text] if part.string.equal?(part.node) && WHOLE.match?(text)

        return [] if text.match?(/[[:space:]\\=]/)

        text.scan(/(?<![[:alnum:]-])#{IDENTIFIER}(?![[:alnum:]])/).grep(/[-_]/)
      end

      def matches_for(name)
        pattern = /(?<![[:alnum:]])#{Regexp.escape(name)}(?![[:alnum:]])/
        @words.fetch(name[/\A[[:alnum:]]+/]).flat_map do |part|
          next [] if part.atomic_name? && part.value != name

          unclaimed_matches(part, pattern)
        end
      end

      def unclaimed_matches(part, pattern)
        part.value.to_enum(:scan, pattern).filter_map do
          start, finish = Regexp.last_match.byteoffset(0)
          next if part.external_name?(start, finish)
          next if @claimed[part].any? { |other| start < other.finish && other.start < finish }

          Match.new(part, start, finish)
        end
      end
    end

    # Distinguish data from Puppet symbol lookups and code belonging to another language.
    module LiteralContext
      private

      def data_literal?(node, role)
        role != 'class' && (role || node.is_a?(M::LiteralString))
      end

      def excluded?(node, parents)
        return true if node.value.start_with?('puppet:///')

        (parents + [node]).each_cons(2).any? { |parent, child| structural?(parent, child) }
      end

      def structural?(parent, child)
        EXCLUDED.any? { |type| parent.is_a?(type) } || structural_key?(parent, child) ||
          fixed_argument?(parent, child) || template_path?(parent, child)
      end

      def template_path?(parent, child)
        parent.is_a?(M::AttributeOperation) && parent.attribute_name == 'template' &&
          child.is_a?(M::LiteralString) && child.value.include?('/')
      end

      def fixed_argument?(parent, child)
        case Ast.call_name(parent)
        when 'sensitive', 'template', 'inline_template' then true
        when 'epp', 'inline_epp', 'lookup', 'getvar' then parent.arguments.first.equal?(child)
        end
      end

      def structural_key?(parent, child)
        (parent.is_a?(M::KeyedEntry) && parent.key.equal?(child)) ||
          (parent.is_a?(M::AccessExpression) && !@resources.reference?(parent))
      end
    end

    include LiteralContext

    # Package lists can feed a declaration through a local variable or concat.
    class PackageTitles
      INSTALLERS = %w[ensure_packages stdlib::ensure_packages].freeze

      def initialize(ast, resources)
        @resources = resources
        @nodes = {}.compare_by_identity
        ast.resource_bodies('package').each { |_resource, body, _parents| visit(body.title) }
        visit_references(ast)
        ast.each_node(M::CallNamedFunctionExpression) do |call, _parents|
          visit(call.arguments.first) if INSTALLERS.include?(Ast.call_name(call))
        end
      end

      def include?(node)
        @nodes.key?(node)
      end

      private

      def visit_references(ast)
        ast.each_node(M::AccessExpression) do |node, _parents|
          next unless @resources.reference?(node) && node.left_expr.value == 'package'

          visit_all(node.keys)
        end
      end

      def visit_all(nodes)
        nodes.each { |node| visit(node) }
      end

      def visit(node)
        return if node.nil? || include?(node)

        @nodes[node] = true
        visit_all(children(node))
      end

      def children(node)
        case node
        when M::VariableExpression then [@resources.local_value(node)]
        when M::ParenthesizedExpression then [node.expr]
        when M::LiteralList then node.values
        else @resources.concat?(node) ? node.arguments : []
        end
      end
    end

    def initialize(ast)
      @ast = ast
      @resources = ResourceValues.new(ast)
      @package_titles = PackageTitles.new(ast, @resources)
      @segments = ast.nodes.filter_map { |node, parents| segment(node, parents) }
    end

    def groups
      @segments.group_by { |part| part.scope.object_id }.values.flat_map { |parts| Matcher.new(parts).groups }
    end

    def self.scope?(node)
      SCOPE_TYPES.any? { |type| node.is_a?(type) }
    end

    def binding(group)
      @segments.find do |part|
        next unless part.value == group.value && part.binding_name

        others = group.matches.reject { |match| match.segment.equal?(part) }
        others.any? && others.all? { |match| available?(part, match.segment) }
      end
    end

    private

    def segment(node, parents)
      return unless node.is_a?(M::LiteralString) || node.is_a?(M::QualifiedName)

      scope = parents.reverse_each.find { |parent| RepeatedIdentifier.scope?(parent) } || @ast.program
      return unless in_body?(scope, node, parents)

      string_segment(node, parents, scope)
    end

    def in_body?(scope, node, parents)
      scope.respond_to?(:body) && ([node] + parents).any? { |parent| parent.equal?(scope.body) }
    end

    def string_segment(node, parents, scope)
      interpolated = parents.last.is_a?(M::ConcatenatedString)
      string = interpolated ? parents.last : node
      containers = interpolated ? parents[0...-1] : parents
      role = @package_titles.include?(string) ? 'package' : resource_role(string, containers)
      return unless data_literal?(node, role)
      return if excluded?(node, parents)

      attribute = containers.last
      name = attribute.attribute_name if attribute.is_a?(M::AttributeOperation)
      Segment.new(node, string, parents, scope, role, name)
    end

    def resource_role(node, parents)
      owner = parents.last
      return resource_role(owner, parents[0...-1]) if owner.is_a?(M::LiteralList)

      if owner.is_a?(M::ResourceBody) && owner.title.equal?(node)
        return type_role(parents[-2].type_name)
      elsif @resources.reference?(owner) && !owner.left_expr.equal?(node)
        return type_role(owner.left_expr)
      end

      nil
    end

    def type_role(type)
      type.value.split('::').last
    end

    def available?(binding, use)
      block = binding.parents[-2]
      return false unless block.is_a?(M::BlockExpression) && binding.node.offset < use.string.offset

      index = use.parents.index { |parent| parent.equal?(block) }
      return false unless index

      visible_through?(use.parents.drop(index + 1), binding.binding_name)
    end

    def visible_through?(parents, name)
      parents.select { |parent| RepeatedIdentifier.scope?(parent) }.all? do |scope|
        scope.is_a?(M::LambdaExpression) && !shadows?(scope, name)
      end
    end

    def shadows?(scope, name)
      scope.parameters.any? { |param| param.name == name } || @ast.descendants(scope.body).any? do |node|
        node.is_a?(M::AssignmentExpression) && @ast.references(node.left_expr).include?(name)
      end
    end
  end
end
