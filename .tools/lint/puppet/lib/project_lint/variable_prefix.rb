# frozen_string_literal: true

require 'project_lint/variable_dependencies'

module ProjectLint
  # Index bindings once per manifest, including qualified class reads made outside the declaration.
  class VariablePrefix
    include VariableDependencies

    M = Ast::M
    Candidate = Data.define(:node, :name, :target, :repeated)
    attr_reader :ast

    def initialize(ast)
      @ast = ast
      @bindings = Hash.new { |hash, scope| hash[scope] = {} }.compare_by_identity
      @qualified = Hash.new { |hash, name| hash[name] = [] }
      @parents = parent_classes
      @members = ast.nodes.group_by { |node, parents| index_node(node, parents) }
    end

    def parent_classes
      ast.declarations.grep(M::HostClassDefinition).filter_map { |node| node.parent_class&.delete_prefix('::') }
    end

    def inherited?(owner)
      owner.is_a?(M::HostClassDefinition) && (owner.parent_class || @parents.include?(owner.name))
    end

    def index_node(node, parents)
      owner = parents.reverse_each.find { |parent| parent.is_a?(M::NamedDefinition) || parent.is_a?(M::NodeDefinition) }
      case node
      when M::Parameter then @bindings[parents.last][node.name] = node
      when M::AssignmentExpression then bind_assignment(node, parents)
      when M::VariableExpression then record_qualified(node.expr.value.to_s, owner)
      end
      owner
    end

    def bind_assignment(node, parents)
      locals = @bindings[ast.scope_of(parents)]
      assignment_variables(node).each { |var| locals[var.expr.value] ||= var }
    end

    def record_qualified(name, owner)
      @qualified[name.delete_prefix('::')] << owner if name.include?('::')
    end

    def each(&block)
      ast.declarations.each do |owner|
        names = candidates(owner)
        next if names.empty?

        scope = Scope.new(owner, @members.fetch(owner, []), @bindings, @qualified, inherited?(owner))
        scope.each(names, &block)
      end
    end

    def candidates(owner)
      prefixes = Ast.variable_prefixes(owner)
      @bindings[owner].filter_map do |name, node|
        next unless name.is_a?(String) && !name.include?('::')

        prefix = prefixes.find { |part| name.start_with?(part) }
        next unless prefix

        target = name.delete_prefix(prefix)
        Candidate.new(node, name, target, target.start_with?(*prefixes))
      end
    end

    # A conditional write only establishes the binding on paths that execute it.
    class Assignments
      BRANCHES = [M::IfExpression, M::UnlessExpression, M::CaseOption, M::SelectorEntry,
                  M::AndExpression, M::OrExpression].freeze

      def initialize
        @writes = Hash.new { |hash, name| hash[name] = [] }
      end

      def local?(variable, name, parents)
        statement = parents.reverse_each.find { |parent| parent.is_a?(M::AssignmentExpression) }
        if statement && target?(variable, statement.left_expr)
          @writes[name] << [statement, branch(parents)]
          true
        else
          visible?(name, parents)
        end
      end

      def visible?(name, parents)
        @writes[name].any? do |statement, guard|
          parents.none? { |parent| parent.equal?(statement) } &&
            (!guard || parents.any? { |parent| parent.equal?(guard) })
        end
      end

      def target?(variable, left)
        variable.offset.between?(left.offset, left.offset + left.length - 1)
      end

      def branch(parents)
        parents.each_cons(2).reverse_each do |parent, child|
          return child if BRANCHES.any? { |type| parent.is_a?(type) }
          break if parent.is_a?(M::NamedDefinition)
        end
        nil
      end
    end

    # Track which reads still resolve to this declaration through nested lambdas.
    class Scope
      def initialize(owner, members, bindings, qualified, inherited)
        @owner = owner
        @bindings = bindings
        @qualified = qualified
        @inherited = inherited
        @uses = Hash.new { |hash, name| hash[name] = [] }
        @uncertain = Set.new
        @assignments = Assignments.new
        @dynamic = members.any? { |node, _| reads_variables?(node) }
        members.each { |node, parents| record(node, parents) if node.is_a?(M::VariableExpression) }
      end

      def each(candidates)
        @targets = candidates.map(&:target).tally
        candidates.each do |candidate|
          reason = name_conflict(candidate.target) || unsafe_binding(candidate) || indirect_read(candidate)
          yield candidate, @uses[candidate.name].map(&:first), reason
        end
      end

      def record(node, parents)
        name = node.expr.value.to_s
        return record_qualified(node, name) if name.include?('::')

        lambdas = parents.drop_while { |parent| !parent.equal?(@owner) }.grep(M::LambdaExpression)
        record_local(node, name, lambdas, parents)
      end

      def record_local(node, name, lambdas, parents)
        binding = lambda_binding(lambdas, name)
        if binding
          # A default or a conditional assignment can still see the outer value.
          @uncertain << name if !binding.is_a?(M::Parameter) || parents.any?(M::Parameter)
        else
          @uses[name] << [node, lambdas]
          return unless @bindings[@owner][name].is_a?(M::VariableExpression)

          @uncertain << name unless @assignments.local?(node, name, parents)
        end
      end

      def lambda_binding(lambdas, name)
        lambdas.reverse_each do |scope|
          binding = @bindings[scope][name]
          return binding if binding
        end
        nil
      end

      def record_qualified(node, name)
        qualifier, _, local = name.delete_prefix('::').rpartition('::')
        @uses[local] << [node, []] if @owner.is_a?(M::HostClassDefinition) && qualifier == @owner.name
      end

      def reads_variables?(node)
        return false unless Ast.dynamic_scope_read?(node)
        return true unless node.is_a?(M::CallNamedFunctionExpression) && Ast.call_name(node) == 'defined'

        node.arguments.any? do |argument|
          !(argument.is_a?(M::AccessExpression) && argument.left_expr.is_a?(M::QualifiedReference))
        end
      end

      def name_conflict(target)
        return 'the remaining text is not a usable variable name' unless Puppet::Pops::Patterns::VAR_NAME.match?(target)
        return "$#{target} is reserved by Puppet" if Ast.reserved_variable_name?(target)
        return "$#{target} is already in use" if occupied?(target)
        return "multiple variables would become $#{target}" if @targets[target] > 1

        nil
      end

      def occupied?(name)
        @bindings[@owner].key?(name) || !@uses[name].empty? || external_read?(name)
      end

      def unsafe_binding(candidate)
        name = candidate.name
        return 'the name is part of the public parameter interface' if candidate.node.is_a?(M::Parameter)
        return 'the shorter name would still repeat a scope prefix' if candidate.repeated
        return 'the rename can change which variable is read' if shadowed?(name, candidate.target)
        return 'the shorter name is ambiguous in string interpolation' if boolean_interpolation?(candidate)

        nil
      end

      def boolean_interpolation?(candidate)
        return false unless %w[true false].include?(candidate.target)

        @uses[candidate.name].any? { |node, _| node.length == candidate.name.bytesize }
      end

      def indirect_read(candidate)
        return 'the class variable is referenced outside its scope' if external_read?(candidate.name)
        return 'the class shares variables through inheritance' if @inherited
        return 'a dynamic scope lookup or template can read the variable' if @dynamic

        nil
      end

      def shadowed?(name, target)
        @uncertain.include?(name) || @uncertain.include?(target) ||
          @uses[name].any? { |_node, lambdas| lambdas.any? { |lambda| @bindings[lambda].key?(target) } }
      end

      def external_read?(name)
        @owner.is_a?(M::HostClassDefinition) && @qualified["#{@owner.name}::#{name}"].any? { |scope| !scope.equal?(@owner) }
      end
    end
  end
end
