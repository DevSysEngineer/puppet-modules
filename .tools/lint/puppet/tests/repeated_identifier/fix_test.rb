# frozen_string_literal: true

require_relative '../test_helper'

# Compare exact fixes, parser acceptance, a clean rescan and a second fix.
class RepeatedIdentifierFixTest < Minitest::Test
  include LintTestSupport

  RULE = :project_repeated_hardcoded_identifier

  def service_manifest
    <<~PUPPET
      class example {
        # Create the service.
        example::service { 'demo-api': }
        Exec['reload'] -> Service['demo-api']

        # Attach its dependency.
        example::drop_in { 'demo-api_dependency':
          unit => { 'BindsTo' => 'demo-api.service' },
        }
      }
    PUPPET
  end

  def test_titles_references_affixes_and_comments_inside_a_class
    before = service_manifest
    after = before.sub('  # Create', "  $service_name = 'demo-api'\n\n  # Create")
                  .sub("{ 'demo-api':", '{ $service_name:').sub("Service['demo-api']", 'Service[$service_name]')
                  .sub("'demo-api_dependency'", '"${service_name}_dependency"')
                  .sub("'demo-api.service'", '"${service_name}.service"')
    assert_fix(before, after, count: 1)
  end

  def test_existing_variable_and_literal_dollar_and_quotes
    before = <<~PUPPET
      $unit = 'demo-api'
      notice('demo-api', '$HOME/"demo-api"', "${path}/demo-api/${suffix}")
    PUPPET
    after = <<~'PUPPET'
      $unit = 'demo-api'
      notice($unit, "\$HOME/\"${unit}\"", "${path}/${unit}/${suffix}")
    PUPPET
    assert_fix(before, after, count: 1)
  end

  def test_dynamic_attribute_name_and_value_based_fallback
    before = "example { 'first': queue => 'orders-worker' }\nnotice('orders-worker')\n"
    assert_fix(before, "$queue = 'orders-worker'\n\n#{before.gsub("'orders-worker'", '$queue')}", count: 1)
    before = "notice('Orders-Worker', 'Orders-Worker')\n"
    assert_fix(before, "$orders_worker = 'Orders-Worker'\n\nnotice($orders_worker, $orders_worker)\n", count: 1)
  end

  def test_collision_with_parameter_and_later_free_variable_read
    before = <<~PUPPET
      class example (String $package_name) {
        package { 'orders-worker': }
        notice('orders-worker', $package_name_2)
      }
    PUPPET
    after = before.gsub("'orders-worker'", '$package_name_3')
                  .sub('  package {', "  $package_name_3 = 'orders-worker'\n\n  package {")
    assert_fix(before, after, count: 1)
  end

  def test_scope_ownership_and_an_overridable_default
    body = "  package { 'orders-worker': }\n  notice('orders-worker')\n"
    code = "class alpha (String $given = 'orders-worker') {\n#{body}}\nclass beta {\n#{body}}\n"
    fixed_body = "  $package_name = 'orders-worker'\n\n#{body.gsub("'orders-worker'", '$package_name')}"
    assert_fix(code, code.gsub(body, fixed_body), count: 2)
  end

  def test_multiple_groups_share_an_interpolated_string
    before = <<~PUPPET
      $first = 'blue-worker'
      $second = 'red-worker'
      notice("é${env}/blue-worker/${settings['zone']}/red-worker.é")
    PUPPET
    after = before.sub('/blue-worker/', '/${first}/').sub('/red-worker.', '/${second}.')
    assert_fix(before, after, count: 2)
  end

  def test_longest_identifier_stays_atomic_on_the_second_pass
    before = "example::service { 'demo-worker-api': user => 'demo' }\nnotice('demo-worker-api.service')\n"
    after = "$service_name = 'demo-worker-api'\n\n" \
            "example::service { $service_name: user => 'demo' }\nnotice(\"${service_name}.service\")\n"
    assert_fix(before, after, count: 1)
  end

  def test_branch_assignments_are_not_reused_outside_the_branch
    code = "if $enabled {\n  $queue = 'orders-worker'\n}\nnotice('orders-worker')\n"
    expected = "$orders_worker = 'orders-worker'\n\n#{code.gsub("'orders-worker'", '$orders_worker')}"
    assert_fix(code, expected, count: 1)
  end

  def test_uses_outer_binding_in_lambda_only_when_visible
    base = "$queue = 'orders-worker'\n"
    body = "  notice('orders-worker', 'orders-worker')\n"
    assert_fix("#{base}[1].each |$n| {\n#{body}}\n", "#{base}[1].each |$n| {\n  notice($queue, $queue)\n}\n", count: 1)
    shadowed = "#{base}[1].each |$queue| {\n#{body}}\n"
    expected = "  $orders_worker = 'orders-worker'\n\n  notice($orders_worker, $orders_worker)\n"
    assert_fix(shadowed, shadowed.sub(body, expected), count: 1)
  end

  def test_parameterized_type_conversions_keep_their_type_and_arguments
    before = "notice(String[1]('orders-worker'), 'orders-worker')\n"
    after = "$orders_worker = 'orders-worker'\n\nnotice(String[1]($orders_worker), $orders_worker)\n"
    assert_fix(before, after, count: 1)
  end

  def test_an_earlier_list_fix_can_resolve_all_the_individual_warnings
    code = "stdlib::ensure_packages(['alpha', 'beta'])\nnotify { 'ready': require => Package['alpha', 'beta'] }\n"
    rules = %i[project_resource_list_reuse project_repeated_hardcoded_identifier]
    problems, fixed = lint_checks(code, rules, fix: true)
    assert_equal [:fixed], problems.map { |problem| problem[:kind] }.uniq
    assert_includes(fixed, 'Package[$')
    assert_clean_passes(fixed, rules)
  end
end
