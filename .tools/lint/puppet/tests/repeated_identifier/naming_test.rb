# frozen_string_literal: true

require_relative '../test_helper'

# A generated identifier must also satisfy the rule for its owning scope.
class RepeatedIdentifierNamingTest < Minitest::Test
  include LintTestSupport

  RULES = %i[project_repeated_hardcoded_identifier project_variable_prefix].freeze

  def test_resource_names_in_scopes_with_the_same_role
    assert_service_name('example::service', 'sample-api', 'sample_api')
    assert_service_name('example::service', 'example-service-worker', 'worker')
    assert_service_name('sample::service', 'service-title', 'identifier')
  end

  def assert_service_name(scope, value, variable)
    code = "class #{scope} {\n  service { '#{value}': }\n  notice('#{value}')\n}\n"
    problems, fixed = lint_checks(code, RULES, fix: true)
    assert_equal([:fixed], problems.map { |problem| problem[:kind] })
    assert_includes fixed, "$#{variable} = '#{value}'"
    assert_clean_passes(fixed, RULES)
  end

  def test_implicit_puppet_variables_are_occupied_without_an_explicit_read
    code = "class example {\n  notice('module-name', 'module-name')\n}\n"
    _problems, fixed = lint_checks(code, RULES, fix: true)
    assert_includes fixed, "$module_name_2 = 'module-name'"
    assert_clean_passes(fixed, RULES)
  end

  def test_collision_with_a_parameter_named_after_the_scope
    code = "class worker (String $worker) {\n  notice('worker', 'worker')\n}\n"
    _problems, fixed = lint_checks(code, RULES, fix: true)
    assert_includes fixed, "$worker2 = 'worker'"
    assert_clean_passes(fixed, RULES)
  end
end
