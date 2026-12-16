# frozen_string_literal: true

require 'project_tools/shared/puppet_runtime'
ProjectTools::Shared::PuppetRuntime.load!('puppet/pops')

module ProjectLint
  # Use the selected runtime's Puppet AST for structure and the lint lexer for comments and concrete whitespace.
  class Ast
    M = Puppet::Pops::Model
    attr_reader :program, :nodes

    def self.call_name(node)
      case node
      when M::CallMethodExpression then node.functor_expr.right_expr.value
      when M::CallNamedFunctionExpression
        target = node.functor_expr
        target = target.left_expr if target.is_a?(M::AccessExpression)
        target.value.delete_prefix('::') if target.is_a?(M::QualifiedName) || target.is_a?(M::QualifiedReference)
      end
    end

    def self.dynamic_scope_read?(node)
      %w[getvar defined template inline_template epp inline_epp].include?(call_name(node))
    end

    def self.variable_prefixes(owner)
      return [] unless owner.is_a?(M::HostClassDefinition) || owner.is_a?(M::ResourceTypeDefinition)

      parts = owner.name.split('::')
      names = parts.each_index.map { |index| parts.take(index + 1).join('_') } | [parts.last]
      names.map { |part| "#{part}_" }.sort_by { |prefix| -prefix.length }
    end

    # New variables must be valid after removing redundant prefixes, before checking for collisions.
    def self.local_variable_name(owner, candidate)
      prefixes = variable_prefixes(owner)
      name = candidate
      while (prefix = prefixes.find { |part| name.start_with?(part) })
        name = name.delete_prefix(prefix)
      end
      return name if name == candidate

      name if Puppet::Pops::Patterns::VAR_NAME.match?(name) && !reserved_variable_name?(name)
    end

    def self.reserved_variable_name?(name)
      %w[name title facts trusted server_facts environment module_name caller_module_name].include?(name) || Puppet::Type.metaparam?(name.to_sym)
    end

    def self.current
      lines = PuppetLint::Data.manifest_lines
      unless @lines.equal?(lines)
        @current = new(lines.join("\n"), PuppetLint::Data.path)
        @lines = lines
      end
      @current
    end

    def initialize(code, path = 'example.pp')
      @program = ProjectTools::Shared::PuppetRuntime.parser.parse_string(code, path)
      @nodes = []
      program._pcore_all_contents([]) do |node, parents|
        @nodes << [node, parents.dup] if node.is_a?(Ast::M::Positioned)
      end
    end

    def each_node(type = Ast::M::Positioned, &block)
      nodes.select { |node, _parents| node.is_a?(type) }.each(&block)
    end

    def resource_bodies(type)
      each_node(Ast::M::ResourceExpression).flat_map do |resource, parents|
        next [] unless resource.type_name.value == type

        resource.bodies.map { |body| [resource, body, parents] }
      end
    end

    def scope_of(parents)
      parents.reverse.find { |parent| parent.is_a?(Ast::M::NamedDefinition) || parent.is_a?(Ast::M::LambdaExpression) }
    end

    def named_type?(node, name, parameterized: false)
      return false if parameterized && !node.is_a?(Ast::M::AccessExpression)

      node = node.left_expr if node.is_a?(Ast::M::AccessExpression)
      node.is_a?(Ast::M::QualifiedReference) && node.cased_value == name
    end

    def declarations
      nodes.map(&:first).select { |node| node.is_a?(Ast::M::HostClassDefinition) || node.is_a?(Ast::M::ResourceTypeDefinition) }
    end

    def descendants(node)
      result = []
      node._pcore_all_contents([]) { |child, _| result << child if child.is_a?(Ast::M::Positioned) }
      result
    end

    def references(node)
      return [] unless node

      ([node] + descendants(node)).grep(Ast::M::VariableExpression).map { |variable| variable.expr.value }.uniq
    end

    def optional?(parameter)
      type = parameter.type_expr
      !parameter.value.nil? || named_type?(type, 'Optional', parameterized: true)
    end
  end

  # Share node-position reporting, without ever including arbitrary source values in diagnostics.
  module AstCheck
    # Native parser failures are ordinary plugin errors.
    # The separate Puppet validator provides the full syntax diagnostic.
    def run
      super
    rescue Puppet::ParseError => e
      notify(:error, message: 'Invalid Puppet syntax; run puppet parser validate', line: e.line || 1,
                     column: e.pos || 1, check: :syntax)
      @problems
    end

    def ast
      Ast.current
    end

    def issue(node, message, kind = :warning)
      notify(kind, message: message, line: node.line, column: node.pos)
    end
  end
end
