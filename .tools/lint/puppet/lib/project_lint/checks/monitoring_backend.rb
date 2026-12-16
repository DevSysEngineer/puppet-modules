# frozen_string_literal: true

require 'project_lint/ast'
require 'project_lint/backend_provenance'
require 'project_lint/rules'

# Project-owned Puppet lint rules.
module ProjectLint
  # Native checks and their local analyses.
  module Checks
    # Implements the project_monitoring_backend check through the native Puppet-lint contract.
    module MonitoringBackend
      include ProjectLint::AstCheck

      def check
        Rules.load.backends.each { |backend| check_backend(backend) }
      end

      def check_backend(backend)
        analysis = BackendProvenance.new(ast, backend)
        analysis.evaluate(ast.program.body)
        analysis.warnings.sort_by { |node| [node.line, node.pos] }.each do |node|
          issue(node, "Delegate backend selection to #{backend.fetch('resource')}; callers may only distinguish " \
                      "#{backend.fetch('parameter')} '#{backend.fetch('disabled_value')}' from enabled monitoring")
        end
      end
    end
    PuppetLint.new_check(:project_monitoring_backend) { include MonitoringBackend }
  end
end
