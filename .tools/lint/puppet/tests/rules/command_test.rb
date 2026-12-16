# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../../shared/test_support/console_groups'
require 'project_lint/shell/command'
require 'rexml/document'
require 'stringio'

# Verify configuration display, CI output, report isolation and exit status.
class RulesCommandTest < Minitest::Test
  include ProjectToolsConsoleGroups

  def project(&block)
    Dir.mktmpdir do |root|
      assert system('git', 'init', '--quiet', root)
      Dir.chdir(root, &block)
    end
  end

  def execute(*arguments)
    @output = StringIO.new
    @errors = StringIO.new
    command = ProjectLint::Shell::Command.new(output: @output, errors: @errors)
    command.run(arguments)
  end

  def test_display_needs_no_git
    Dir.mktmpdir do |root|
      Dir.chdir(root) do
        assert_equal 0, execute('--show-effective-config')
        assert_nil JSON.parse(@output.string).fetch('project')
        assert_equal 2, execute('shell')
      end
    end
  end

  def test_help_needs_no_policy
    project do
      File.write('.project-lint.yaml', 'invalid')
      assert_equal 0, execute('--help')
      assert_equal 2, execute('--show-effective-config')
      assert_empty @output.string
      assert_includes @errors.string, '.project-lint.yaml'
    end
  end

  def test_options_do_not_create_reports
    project do
      %w[--help --unknown --show-effective-config].each do |option|
        assert_equal option == '--help' ? 0 : 2, execute(option, '--junit', 'out.xml')
      end
      assert_equal 2, execute('shell', 'other')
      refute_path_exists 'out.xml'
    end
  end

  def test_clean_run_respects_explicit_report_selection
    project do
      File.write('sample.sh', "echo hello\n")
      File.write('report.xml', 'old')
      assert_equal 0, execute('shell')
      assert_equal 'old', File.read('report.xml')
      assert_includes @output.string, '[PASSED]'
      refute_includes @output.string, 'sample.sh'
    end
  end

  def test_clean_report
    project do
      File.write('sample.sh', "echo hello\n")
      assert_equal 0, execute('shell', '--junit', 'report.xml')
      assert_equal 'sample.sh', report_case.attributes['name']
      assert_nil report_case.elements['failure']
    end
  end

  def report_case
    REXML::Document.new(File.read('report.xml')).elements['testsuites/testsuite/testcase']
  end

  def test_failure_report_omits_arguments
    project do
      File.write('a.sh', "python3 -c sensitive_argument\n")
      assert_equal 1, execute('shell', '--junit', 'report.xml')
      assert_includes report_case.elements['failure'].text, 'line 1'
      refute_includes File.read('report.xml'), 'sensitive_argument'
    end
  end

  def test_failure_retains_all_diagnostics_when_report_fails
    project do
      File.write('a.sh', "python3 -c sensitive_argument\n")
      assert_equal 2, execute('shell', '--junit', 'missing/report.xml')
      assert_includes @output.string, 'unapproved interpreter'
      assert_includes @output.string, '[ERROR]'
      refute_includes @output.string, 'JUnit written'
    end
  end

  def test_grouped_console_and_status
    project do
      File.write('bad.sh', "python3 -c sensitive_argument\n")
      %w[GITHUB_ACTIONS GITLAB_CI].each do |platform|
        with_ci_platform(platform) { check_failure(platform) }
      end
    end
  end

  def check_failure(platform)
    assert_equal 1, execute('shell')
    assert_ci_group(@output.string, platform, name: 'Shell interpreters', outcome: 'FAILED')
    assert_ci_order(@output.string, '[FAILED]', 'bad.sh', 'unapproved interpreter')
    refute_includes @output.string, 'sensitive_argument'
  end
end
