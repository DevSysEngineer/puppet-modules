# frozen_string_literal: true

require_relative 'puppet_syntax'

module ProjectTools
  module Secrets
    # Match individual literals to their use as lookup keys within one Puppet scope.
    class PuppetLookupKeys
      include PuppetSyntax

      KEY = /\A(?:[a-z][a-z0-9_]*::)+[a-z][a-z0-9_]*\z/.freeze

      def initialize(tree)
        @keys = {}.compare_by_identity
        collect(tree.body)
        tree.definitions.each do |definition|
          collect(definition.body, definition.name) if kind(definition) == 'HostClassDefinition'
        end
      end

      def include?(node)
        @keys.key?(node)
      end

      def collect(block, namespace = nil)
        return unless kind(block) == 'BlockExpression'

        @bindings = {}
        @occurrences = occurrences(block, namespace)
        block.statements.each do |statement|
          next unless kind(statement) == 'AssignmentExpression' && statement.operator == '='

          assignment(variable(statement.left_expr), statement.right_expr, namespace)
        end
      end

      def occurrences(block, namespace)
        counts = Hash.new(0)
        block._pcore_all_contents([]) do |node|
          name = variable(node)
          next unless name

          scope, separator, leaf = name.rpartition('::')
          counts[leaf] += 1 if separator.empty? || scope.delete_prefix('::') == namespace.to_s
        end
        counts
      end

      def assignment(name, value, namespace)
        return unless name

        lookup(value.arguments.first) if typed_lookup?(value)
        instances(value, namespace) if namespace && name == 'instances' && @occurrences[name] == 1

        # Require a preceding definition and one use so another use cannot turn a key into a credential.
        @bindings[name] = value if @occurrences[name] == 2
      end

      def typed_lookup?(call)
        return false unless kind(call) == 'CallNamedFunctionExpression' && function_name(call) == 'lookup'
        return false unless call.arguments.size == 2 && !call.lambda

        sensitive_string?(call.arguments.last)
      end

      def sensitive_string?(type)
        kind(type) == 'AccessExpression' && type.keys.size == 1 &&
          type_reference(type.left_expr) == 'sensitive' && type_reference(type.keys.first) == 'string'
      end

      def type_reference(node)
        node.value if kind(node) == 'QualifiedReference'
      end

      def lookup(argument)
        return variable_key(argument) if variable(argument)
        return unless kind(argument) == 'AccessExpression' && argument.keys.size == 1

        field = literal(argument.keys.first)
        return unless field&.end_with?('_lookup')

        indexed_key(variable(argument.left_expr), field)
      end

      def indexed_key(name, field)
        value = members(@bindings[name])[field]
        variable(value) ? variable_key(value) : record(field, value)
      end

      def variable_key(node)
        name = variable(node)
        record(name, @bindings[name]) if name.end_with?('_lookup')
      end

      def members(hash)
        return {} unless kind(hash) == 'LiteralHash'

        hash.entries.each_with_object({}) do |entry, fields|
          name = literal(entry.key)
          return {} if !name || fields.key?(name)

          fields[name] = entry.value
        end
      end

      def record(name, node)
        return unless kind(node) == 'LiteralString' && KEY.match?(node.value)

        suffix = name.delete_suffix('_lookup')
        leaf = node.value.split('::').last
        @keys[node] = true if leaf == suffix || leaf.end_with?("_#{suffix}")
      end

      # A separate config class consumes this exact instance schema, so no local lookup is required.
      def instances(hash, namespace)
        members(hash).each do |instance, settings|
          name = variable(members(settings)['api_key_lookup'])
          next unless name == "#{instance}_api_key_lookup"

          key = @bindings[name]
          record(name, key) if literal(key) == "#{namespace}::#{instance}_api_key"
        end
      end
    end
  end
end
