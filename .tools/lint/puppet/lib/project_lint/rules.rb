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

    attr_reader :packages, :suppressions, :interpreters, :extensions, :approvals, :inputs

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
      @packages = @base.fetch('command_packages').merge(@local.fetch('command_packages', {})).freeze
      @suppressions = (@base.dig('suppressions', 'allowed') - [SHELL_RULE]).freeze
      merge_shell
      freeze
    end

    def parse(text, path)
      document = Document.parse(text)
      Schema.new(document, @base).validate
      document
    rescue Error => e
      raise Error, "#{File.basename(path)}: #{e.message}"
    end

    def merge_shell
      @interpreters = additions('forbidden_interpreters')
      @extensions = additions('forbidden_extensions')
      @approvals = additions('exceptions', 'approved')
    end

    def additions(*path)
      (@base.dig('shell', *path) + @local.dig('shell', *path).to_a).freeze
    end

    def self.interpreter_pattern(names)
      /(?:#{Regexp.union(names).source})(?:\d+(?:\.\d+)*)?/i
    end

    def effective
      exceptions = @base.dig('shell', 'exceptions').merge('approved' => approvals)
      shell = { 'forbidden_interpreters' => interpreters, 'forbidden_extensions' => extensions,
                'exceptions' => exceptions }
      @base.merge('command_packages' => packages, 'shell' => shell)
    end

    def report
      { 'base' => BASE, 'project' => inputs.last && LOCAL, 'additions' => @local.except('version'),
        'effective' => effective }
    end
  end
end
