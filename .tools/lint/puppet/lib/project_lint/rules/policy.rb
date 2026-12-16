# frozen_string_literal: true

module ProjectLint
  class Rules
    class Schema
      # The project cannot extend exclusions, accepted providers, trust decisions or thresholds.
      module Policy
        PROTECTED = %w[suppressions modules packages puppet_urls layout repeated_identifier resource_list_reuse].freeze
        IDENTIFIER = /\A[a-z][a-z0-9_-]*\z/.freeze
        OPTION = /\A--[a-z][a-z0-9-]*\z/.freeze

        def central_policy
          suppressions
          name_list('modules', 'vendored')
          name_list('puppet_urls', 'allowed_mounts')
          name_list('repeated_identifier', 'generic_words')
          apt
          layout
          overlap
        end

        def name_list(section, field)
          fields(@data[section], [field], section)
          names(@data.dig(section, field), [], "#{section}.#{field}", IDENTIFIER)
        end

        def apt
          fields(@data['packages'], ['apt'], 'packages')
          settings = @data.dig('packages', 'apt')
          fields(settings, %w[providers required_install_options], 'packages.apt')
          names(settings['providers'], [], 'packages.apt.providers', IDENTIFIER)
          names(settings['required_install_options'], [], 'packages.apt.required_install_options', OPTION)
        end

        def layout
          settings = @data['layout']
          widths = %w[preferred_documentation_width compact_array_width]
          fields(settings, ['maximum_line_width', *widths], 'layout')
          maximum = integer(settings, 'maximum_line_width')
          widths.each { |field| integer(settings, field, maximum) }
          return if @data.dig('suppressions', 'allowed').include?("#{maximum}chars")

          raise Error, 'maximum_line_width must match the native length suppression'
        end

        def overlap
          settings = @data['resource_list_reuse']
          fields(settings, %w[minimum_common_items minimum_overlap_percentage], 'resource_list_reuse')
          integer(settings, 'minimum_common_items')
          integer(settings, 'minimum_overlap_percentage', 100)
        end
      end
    end
  end
end
