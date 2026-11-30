# frozen_string_literal: true

require_relative '../test_helper'

# Check which pieces of Puppet code supply evidence of a shared identifier.
class RepeatedIdentifierDetectionTest < Minitest::Test
  include LintTestSupport

  RULE = :project_repeated_hardcoded_identifier

  def test_one_warning_per_identifier_with_its_value_and_position
    code = "notice('job-runner', 'job-runner_dependency')\nnotify { 'job-runner': }\n"
    problems, original = lint(code)
    assert_equal code, original
    assert_equal([[:warning, 1, 8]], problems.map { |p| p.values_at(:kind, :line, :column) })
    assert_equal "Hardcoded identifier 'job-runner' is used multiple times within the same scope. " \
                 'Consider using a variable.', problems.first[:message]
  end

  def test_prefixed_and_suffixed_names_without_a_standalone_title
    assert_equal [:warning], finding_kinds("notice('/etc/job-runner.conf', 'backup_job-runner.service')\n")
  end

  def test_counts_two_occurrences_inside_a_single_literal
    assert_equal [:warning], finding_kinds("notice('/job-runner/job-runner.log')\n")
  end

  def test_generic_values_flags_states_and_keys
    values = %w[true false simple native undef yes no present then elif else fi do done esac].map { |word| "'#{word}'" }
    assert_clean_passes("notice([#{(values * 2).join(', ')}], true, false, undef)\n")
    assert_clean_passes("notice({'BindsTo' => 'mysql.service'}, {'BindsTo' => 'mysql.service'})\n")
  end

  def test_word_boundaries_comments_and_variable_names
    code = <<~PUPPET
      # demo-api and worker
      $worker = 'once'
      notice('demo-api', 'otherdemo-api', 'demo-apix', 'worker', "prefix_${worker}")
    PUPPET
    assert_clean_passes(code)
  end

  def test_short_labels_and_unrelated_comparison_names
    assert_clean_passes("Notify['target'] -> [Service['a', 'z'], Package['a', 'z']]\n")
    assert_clean_passes("$enabled = $provider == 'orders_backend'\nnotify { 'orders': }\n")
  end

  def test_qualified_symbols_template_sources_and_commands_have_independent_names
    code = <<~PUPPET
      class { 'example::backend': }
      if defined(Class['example::backend']) { notice('example::backend is loaded') }
      package { 'backend': }
      file { '/etc/sample.conf': source => 'puppet:///modules/backend/sample.conf' }
      notice(template('backend/sample.conf'), lookup('backend::settings'), '/usr/sbin/backend')
      exec { 'refresh': command => '/usr/bin/backend --backend' }
    PUPPET
    assert_clean_passes(code)
  end

  def test_a_service_name_passed_as_a_command_argument_is_still_data
    code = "service { 'order-queue': }\nexec { 'refresh': command => '/bin/reload order-queue' }\n"
    assert_equal [:warning], finding_kinds(code)
  end

  def test_shell_variable_references_in_literal_text_are_not_data_names
    assert_clean_passes("notice('container_id', 'container_id=value', 'echo $container_id ${container_id}')\n")
  end

  def test_locally_composed_package_lists_preserve_distinct_upstream_names
    code = <<~PUPPET
      $extra = ['widget-tools']
      $packages = concat(['widget'], $extra)
      stdlib::ensure_packages($packages)
      notify { 'refresh': require => Package[$packages] }
    PUPPET
    assert_clean_passes(code)
  end

  def test_foreign_program_text_does_not_seed_identifiers_and_package_names_are_atomic
    assert_clean_passes("notice('allow -S audit_write', 'deny -S audit_write')\n")
    assert_clean_passes("package { ['widget', 'widget-tools']: }\n")
    assert_equal [:warning], finding_kinds("package { 'widget': }\nnotice('Configuration for widget.conf')\n")
  end

  def test_types_parameters_and_heredocs_are_not_literal_uses
    code = <<~PUPPET
      type Profile::Label = Enum['blue-worker', 'red-worker']
      class example (Enum['blue-worker', 'red-worker'] $label = 'blue-worker') {
        $text = @("WORDS")
          blue-worker blue-worker
          | WORDS
        notice('blue-worker', $text)
      }
    PUPPET
    assert_clean_passes(code)
  end

  def test_switches_and_sensitive_constructor_arguments_are_not_identifier_evidence
    assert_clean_passes("notice(['--no-install-recommends', '--no-install-recommends'])\n")
    assert_clean_passes("notice(Sensitive('blue-worker'), 'blue-worker')\n")
  end

  def test_does_not_count_across_scopes_or_node_definitions
    code = <<~PUPPET
      notice('blue-worker')
      class example { notice('blue-worker') }
      define example::part() { notice('blue-worker') }
      function example::label() { 'blue-worker' }
      node 'example.invalid' { notice('blue-worker') }
      node default { notice('blue-worker') }
      [1].each |$item| { notice('blue-worker') }
    PUPPET
    assert_clean_passes(code)
  end

  def test_unsafe_escape_dynamic_lookup_and_ignored_occurrence_are_atomic
    assert_preserved("notice('orders-worker', 'C:\\\\orders-worker')\n", [:warning])
    assert_preserved("notice('orders-worker', 'orders-worker', getvar($key))\n", [:warning])
    assert_preserved("notice('orders-worker', 'orders-worker', $key.getvar())\n", [:warning])
    assert_preserved("notice('orders-worker')\n# lint:ignore:#{RULE}\nnotice('orders-worker')\n# lint:endignore\n",
                     [:warning])
  end
end
