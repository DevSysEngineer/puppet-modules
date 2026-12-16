# frozen_string_literal: true

module ProjectLint
  class Rules
    # Validate both the required defaults and the smaller set of legal project additions.
    class Schema
      NAME = /\A[a-z0-9][a-z0-9+._-]*\z/.freeze
      FUNCTION = /\A[A-Za-z_]\w*\z/.freeze
      FILE = %r{\A(?!\.{1,2}(?:/|\z))[\w.+-]+(?:/(?!\.{1,2}(?:/|\z))[\w.+-]+)*\z}.freeze

      def initialize(data, base)
        @data = data
        @base = base
      end

      def validate
        keys = %w[version command_packages shell]
        fields(@data, @base ? keys : keys + ['suppressions'], 'rules')
        raise Error, 'expected version 1' unless @data['version'].eql?(1)

        suppressions unless @base
        packages(@data['command_packages']) if @data.key?('command_packages')
        shell(@data['shell']) if @data.key?('shell')
      end

      def fields(value, keys, field, required: !@base)
        raise Error, "#{field}: expected mapping" unless value.is_a?(Hash)
        raise Error, "#{field}: unknown or protected key" unless (value.keys - keys).empty?
        raise Error, "#{field}: missing key" if required && value.size != keys.size
      end

      def suppressions
        fields(@data['suppressions'], ['allowed'], 'suppressions')
        allowed = @data.dig('suppressions', 'allowed')
        names(allowed, [], 'suppressions.allowed')
        raise Error, 'missing shell control' unless allowed.include?(SHELL_RULE)
      end

      def packages(map)
        raise Error, 'expected command_packages mapping' unless map.is_a?(Hash)

        names(map.keys, @base&.fetch('command_packages').to_h.keys, 'command_packages')
        raise Error, 'invalid package name' unless map.values.all? { |name| NAME === name }
      end

      def names(values, existing, field)
        raise Error, "#{field}: expected list of names" unless values.is_a?(Array) && values.all? { |v| NAME === v }
        return if (existing + values).uniq.size == existing.size + values.size

        raise Error, "#{field}: duplicate name or conflict"
      end

      def shell(settings)
        fields(settings, %w[forbidden_interpreters forbidden_extensions exceptions], 'shell')
        %w[forbidden_interpreters forbidden_extensions].each do |field|
          names(settings[field], original(field), field) if settings.key?(field)
        end
        exceptions(settings['exceptions']) if settings.key?('exceptions')
      end

      def original(*path)
        @base&.dig('shell', *path).to_a
      end

      def exceptions(settings)
        flags = %w[require_reason require_function_scope]
        fields(settings, @base ? ['approved'] : ['approved', *flags], 'shell.exceptions')
        unless @base || flags.all? { |flag| settings[flag] == true }
          raise Error, 'shell exceptions must require a reason and a function'
        end

        approvals(settings['approved']) if settings.key?('approved')
      end

      def approvals(list)
        raise Error, 'expected list of approved exceptions' unless list.is_a?(Array)

        pattern = interpreter_pattern
        scopes = original('exceptions', 'approved').map { |item| item.values_at('file', 'function') }
        list.each do |item|
          validate_entry(item, pattern)
          scope = item.values_at('file', 'function')
          raise Error, 'duplicate or conflicting shell approval' if scopes.include?(scope)

          scopes << scope
        end
      end

      def interpreter_pattern
        programs = original('forbidden_interpreters') + @data.dig('shell', 'forbidden_interpreters').to_a
        Rules.interpreter_pattern(programs)
      end

      def validate_entry(item, pattern)
        fields(item, %w[file function interpreter reason], 'shell approval', required: true)
        raise Error, 'expected exact relative file path' unless FILE === item['file']
        raise Error, 'expected function name' unless FUNCTION === item['function']
        raise Error, 'expected forbidden interpreter' unless /\A#{pattern}\z/ === item['interpreter']
        raise Error, 'expected nonempty reason' unless item['reason'].is_a?(String) && item['reason'].match?(/\S/)
      end
    end
  end
end
