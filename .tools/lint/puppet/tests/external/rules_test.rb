# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'installed_gem_support'

# Verify the installed package reads only the consumer's optional policy.
class ExternalRulesTest < Minitest::Test
  include InstalledGemSupport

  def test_packaged_defaults_and_project_rules
    run_success('bundle', 'exec', 'project-lint', '--show-effective-config')
    defaults = JSON.parse(@output)
    assert_nil defaults['project']
    assert_empty defaults.dig('effective', 'shell', 'exceptions', 'approved')
    write('.project-lint.yaml', "version: 1\nshell: {forbidden_interpreters: [custom]}\n")
    run_success('bundle', 'exec', 'project-lint', '--show-effective-config')
    assert_equal defaults.dig('effective', 'shell', 'forbidden_interpreters') + ['custom'],
                 JSON.parse(@output).dig('effective', 'shell', 'forbidden_interpreters')
    check_shell
  end

  def check_shell
    run_success('git', 'init', '--quiet')
    write('.gitignore', "/installed gems/\n/bundle home/\n")
    write('example.sh', "echo hello\n")
    run_success('bundle', 'exec', 'project-lint', 'shell')
    write('example.sh', "custom -\npython3 -\n")
    command('bundle', 'exec', 'project-lint', 'shell')
    assert_equal 1, @status.exitstatus
    assert_includes @output, 'line 1'
    assert_includes @output, 'line 2'
  end

  def test_native_provider_and_suppression_rules
    write('.project-lint.yaml', "version: 1\ncommand_packages: {xmlstarlet: xmlstarlet}\n")
    write('manifests/site.pp', <<~PUPPET)
      exec { '/usr/bin/xmlstarlet -v': }
      exec { '/usr/bin/cmp a b': }
      $value = 1 # lint:ignore:shell_interpreter
    PUPPET
    lint('manifests')
    assert_includes @output, 'uses xmlstarlet (xmlstarlet)'
    assert_includes @output, 'uses cmp (diffutils)'
    assert_includes @output, 'project_suppressions'
  end

  def test_invalid_local_rules_prevent_native_writes
    write('.project-lint.yaml', "version: 1\ncommand_packages: {cmp: replacement}\n")
    source = "$values = [1] + [2]\n"
    write('manifests/site.pp', source)
    lint('--fix', 'manifests')
    refute @status.success?
    assert_includes @errors, '.project-lint.yaml'
    assert_equal source, read('manifests/site.pp')
    command('bundle', 'exec', 'project-lint', '--show-effective-config')
    assert_equal 2, @status.exitstatus
    assert_empty @output
  end
end
