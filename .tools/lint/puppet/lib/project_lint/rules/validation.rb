# frozen_string_literal: true

module ProjectLint
  class Rules
    class Schema
      # Apply the same structural and conflict checks to all permitted additions.
      module Validation
        NAME = /\A[a-z0-9][a-z0-9+._-]*\z/.freeze
        PART = /\A[a-zA-Z0-9_][a-zA-Z0-9_.+-]*\z/.freeze
        QUALIFIED = /\A[a-z][a-z0-9_]*(?:::[a-z][a-z0-9_]*)+\z/.freeze
        BACKEND_FIELDS = %w[resource variable parameter disabled_value].freeze

        def fields(value, keys, field, required: !@base)
          raise Error, "#{field}: expected mapping" unless value.is_a?(Hash)
          raise Error, "#{field}: unknown or protected key" unless (value.keys - keys).empty?
          raise Error, "#{field}: missing key" if required && value.size != keys.size
        end

        def integer(settings, field, maximum = nil)
          value = settings[field]
          return value if value.is_a?(Integer) && value.positive? && (!maximum || value <= maximum)

          raise Error, "#{field}: expected a positive integer in range"
        end

        def names(values, existing, field, pattern = NAME)
          raise Error, "#{field}: expected list of names" unless values.is_a?(Array) && values.all?(pattern)

          raise Error, "#{field}: empty default" if !@base && values.empty?
          return if (existing + values).uniq.size == existing.size + values.size

          raise Error, "#{field}: duplicate name or conflict"
        end

        def monitoring(settings)
          fields(settings, ['backends'], 'monitoring')
          return unless settings.key?('backends')

          list = settings['backends']
          raise Error, 'monitoring.backends: expected list' unless list.is_a?(Array)

          existing = @base&.dig('monitoring', 'backends').to_a
          list.each { |entry| validate_backend(entry) }
          names(resources(list), resources(existing), 'monitoring.backends', QUALIFIED)
        end

        def resources(list)
          list.map { |entry| entry.fetch('resource') }
        end

        def validate_backend(entry)
          fields(entry, BACKEND_FIELDS, 'monitoring backend', required: true)
          raise Error, 'expected qualified monitoring variable' unless QUALIFIED === entry['variable']
          raise Error, 'expected monitoring parameter' unless /\A[a-z_][a-z0-9_]*\z/ === entry['parameter']
          raise Error, 'expected disabled value' unless PART === entry['disabled_value']
        end

        def sources(settings)
          keys = %w[extensions directories prefixes interpreters]
          keys << 'excluded_directories' unless @base
          fields(settings, keys, 'shell.sources')
          settings.each do |field, values|
            names(values, original('sources', field), "shell.sources.#{field}", PART)
          end
        end
      end
    end
  end
end
