# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'installed_gem_support'

# Verify a packaged policy reaches the actual checks, independently of the checkout.
class ExternalPolicyTest < Minitest::Test
  include InstalledGemSupport

  RULE_INPUT = <<~PUPPET
    # @summary Validate alternate policy settings on synthetic resources and local declarations.
    class sample {
      package { 'demo-worker': install_options => ['--no-install-recommends', '--no-install-suggests'] }
      notice('demo-worker.conf')
      stdlib::ensure_packages(['alpha', 'beta', 'gamma'])
      notify { 'start': require => Package['alpha', 'beta', 'delta'] }
    }
  PUPPET

  def test_packaged_and_project_monitoring_entries_survive_installation
    write('.project-lint.yaml', <<~YAML)
      version: 1
      monitoring:
        backends:
          - {resource: site::check, variable: site::agent, parameter: agent, disabled_value: inactive}
    YAML
    assert_monitoring_settings
    assert_consumer_monitoring
  end

  def assert_monitoring_settings
    run_success('bundle', 'exec', 'project-lint', '--show-effective-config')
    settings = JSON.parse(@output)
    assert_equal 2, settings.dig('effective', 'monitoring', 'backends').size
    assert_equal 1, settings.dig('additions', 'monitoring', 'backends').size
  end

  def assert_consumer_monitoring
    write('manifests/site.pp', "if $site::agent == 'vendor' { site::check { 'test': } }\n")
    lint('manifests')
    assert_equal 1, @status.exitstatus
    assert_includes @output, "Delegate backend selection to site::check; callers may only distinguish agent 'inactive'"
  end

  def test_project_cannot_broaden_mounts_even_during_fix
    write('.project-lint.yaml', "version: 1\npuppet_urls: {allowed_mounts: [archive]}\n")
    code = "$values = [1] + [2]\n"
    write('manifests/site.pp', code)
    lint('--fix', 'manifests')
    refute @status.success?
    assert_includes @errors, '.project-lint.yaml'
    assert_equal code, read('manifests/site.pp')
  end

  def test_changed_defaults_in_an_isolated_package_drive_the_native_checks
    synthetic_defaults
    write('manifests/site.pp', <<~PUPPET)
      $source = 'puppet:///archive/demo'
      $values = ['alpha', 'beta']
      package { 'example': provider => 'synthetic' }
    PUPPET
    lint('manifests')
    assert_includes @output, 'compact array exceeds 10 characters'
    assert_includes @output, 'project_packages'
    refute_includes @output, 'project_puppet_urls'
  end

  def installed_policy_path
    path = File.realpath(File.join(@installed, 'config/rules.yaml'))
    assert path.start_with?("#{File.realpath(@project)}/")
    path
  end

  def test_alternate_package_options_and_thresholds
    write('manifests/site.pp', RULE_INPUT)
    lint('manifests')
    assert_includes @output, "Hardcoded identifier 'demo-worker'"
    refute_includes @output, 'project_resource_list_reuse'
    refute_includes @output, 'project_packages'
    synthetic_defaults
    lint('manifests')
    assert_changed_checks
  end

  def assert_changed_checks
    assert_includes @output, 'for recommends or suggests or extra'
    assert_includes @output, 'preferred 50-character'
    assert_includes @output, 'project_resource_list_reuse'
    refute_includes @output, "Hardcoded identifier 'demo-worker'"
    assert_includes @output, "Hardcoded identifier 'alpha'"
  end

  def test_alternate_vendored_names_only_apply_to_implicit_modulepath
    synthetic_defaults
    code = "puts ProjectLint::ModuleResolver.new.allowed_module?('synthetic')"
    run_success('bundle', 'exec', 'ruby', '-rproject_lint', '-e', code)
    assert_equal 'true', @output.strip
    @env['PROJECT_TOOLS_MODULEPATH'] = nil
    run_success('bundle', 'exec', 'ruby', '-rproject_lint', '-e', code)
    assert_equal 'false', @output.strip
  end

  def synthetic_defaults
    path = installed_policy_path
    policy = YAML.safe_load_file(path)
    policy['packages']['apt']['providers'] << 'synthetic'
    policy['packages']['apt']['required_install_options'] << '--no-install-extra'
    update_defaults(policy)
    File.write(path, policy.to_yaml)
  end

  def update_defaults(policy)
    policy['puppet_urls']['allowed_mounts'] << 'archive'
    policy['layout'].merge!('compact_array_width' => 10, 'preferred_documentation_width' => 50)
    policy['repeated_identifier']['generic_words'] << 'demo-worker'
    policy['modules']['vendored'] << 'synthetic'
    policy['resource_list_reuse'] = { 'minimum_common_items' => 2, 'minimum_overlap_percentage' => 60 }
  end
end
