# frozen_string_literal: true

require_relative '../test_helper'

# Detect concrete module integrations and approved scripts creeping back into runtime Ruby.
class RulesOwnershipTest < Minitest::Test
  ROOT = LintTestSupport::ROOT

  def test_integrations_and_exceptions_are_data
    rules = ProjectLint::Rules.load(ROOT)
    forbidden = project_literals(rules)
    files = Dir[File.join(__dir__, '../../{lib/**/*.rb,bin/*}')]
    refute_empty files
    offenders = files.select { |file| File.read(file).match?(forbidden) }
    assert_empty offenders, 'Move project names and exception registrations to the lint policy'
  end

  def project_literals(rules)
    modules = Dir.glob('*/metadata.json', base: ROOT).map { |file| File.dirname(file) } - rules.modules_vendored
    backends = rules.backends.flat_map { |item| item.values_at('resource', 'variable') }
    exceptions = rules.approvals.flat_map { |item| item.values_at('file', 'function') }
    Regexp.union([%r{\b#{Regexp.union(modules)}(?:::|/(?:templates|files)/)}, *backends, *exceptions])
  end

  def test_defaults_keep_native_width_check_and_its_suppression_together
    rules = ProjectLint::Rules.load(ROOT)
    name = "#{rules.layout.fetch('line_width_maximum')}chars"
    assert_includes rules.suppressions_allowed, name
    assert_includes PuppetLint.configuration.checks, name.to_sym
    assert PuppetLint.configuration.public_send("#{name}_enabled?")
  end
end
