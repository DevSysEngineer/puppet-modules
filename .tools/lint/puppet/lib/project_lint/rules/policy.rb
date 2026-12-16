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
          name_list('puppet_urls', 'mounts_allowed')
          name_list('repeated_identifier', 'words_generic')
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
          fields(settings, %w[providers install_options_required], 'packages.apt')
          names(settings['providers'], [], 'packages.apt.providers', IDENTIFIER)
          names(settings['install_options_required'], [], 'packages.apt.install_options_required', OPTION)
        end

        def layout
          settings = @data['layout']
          widths = %w[documentation_width_preferred array_width_compact]
          fields(settings, ['line_width_maximum', *widths], 'layout')
          maximum = integer(settings, 'line_width_maximum')
          widths.each { |field| integer(settings, field, maximum) }
          return if @data.dig('suppressions', 'allowed').include?("#{maximum}chars")

          raise Error, 'line_width_maximum must match the native length suppression'
        end

        def overlap
          settings = @data['resource_list_reuse']
          fields(settings, %w[common_items_minimum overlap_percentage_minimum], 'resource_list_reuse')
          integer(settings, 'common_items_minimum')
          integer(settings, 'overlap_percentage_minimum', 100)
        end
      end
    end
  end
end
