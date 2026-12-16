# frozen_string_literal: true

require 'project_lint/rules/document'
require 'project_lint/rules/schema'

module ProjectLint
  # The gem owns the policy. Only explicitly additive fields can come from the working directory.
  class Rules
    class Error < StandardError; end

    BASE = File.expand_path('../../config/rules.yaml', __dir__)
    LOCAL = '.project-lint.yaml'
    SHELL_RULE = 'shell_interpreter'

    # Keep one snapshot per analysis, including the native fix pass that uses its decisions.
    module Access
      def lint_rules
        @lint_rules ||= Rules.load
      end

      def line_width_maximum
        lint_rules.layout.fetch('line_width_maximum')
      end

      def exceeds_line_width?(text)
        text.lines.any? { |line| line.chomp.length > line_width_maximum }
      end
    end

    attr_reader :inputs, :effective, :command_packages, :suppressions_allowed, :backends, :modules_vendored, :apt,
                :mounts_allowed, :layout, :words_generic, :overlap, :shell_sources,
                :interpreters_forbidden, :extensions_forbidden, :approvals

    # Native checks run per manifest. Reuse an immutable snapshot only while both inputs are unchanged.
    def self.load(root = Dir.pwd)
      inputs = [Document.read(BASE), Document.read(File.join(root, LOCAL), optional: true)]
      @current = new(*inputs) unless @current&.inputs == inputs
      @current
    end

    def initialize(base, local)
      @inputs = [base&.freeze, local&.freeze].freeze
      @base = parse(base, BASE)
      @local = local ? parse(local, LOCAL) : {}
      @effective = combine(@base, @local.except('version'))
      read_puppet
      read_shell
      freeze
    end

    def self.interpreter_pattern(names)
      /(?:#{Regexp.union(names).source})(?:\d+(?:\.\d+)*)?/i
    end

    def apt_provider?(name)
      apt.fetch('providers').include?(name)
    end

    def report
      { 'base' => BASE, 'project' => inputs.last && LOCAL, 'additions' => @local.except('version'),
        'effective' => effective }
    end

    private

    def parse(text, path)
      document = Document.parse(text)
      Schema.new(document, @base).validate
      document
    rescue Error => e
      raise Error, "#{File.basename(path)}: #{e.message}"
    end

    # Both documents have passed the schema. Even a future extension cannot replace a scalar.
    def combine(base, additions)
      base.merge(additions) do |field, original, extra|
        case original
        when Hash then combine(original, extra)
        when Array then (original + extra).freeze
        else raise Error, "#{LOCAL}: cannot override #{field}"
        end
      end.freeze
    end

    def read_puppet
      @command_packages = @effective.fetch('command_packages')
      @suppressions_allowed = (@effective.dig('suppressions', 'allowed') - [SHELL_RULE]).freeze
      @backends = @effective.dig('monitoring', 'backends')
      @modules_vendored = @effective.dig('modules', 'vendored')
      @apt = @effective.dig('packages', 'apt')
      @mounts_allowed = @effective.dig('puppet_urls', 'mounts_allowed')
      @layout = @effective.fetch('layout')
      @words_generic = @effective.dig('repeated_identifier', 'words_generic')
      @overlap = @effective.fetch('resource_list_reuse')
    end

    def read_shell
      @shell_sources = @effective.dig('shell', 'sources')
      @interpreters_forbidden = @effective.dig('shell', 'interpreters_forbidden')
      @extensions_forbidden = @effective.dig('shell', 'extensions_forbidden')
      @approvals = @effective.dig('shell', 'exceptions', 'approved')
    end
  end
end
