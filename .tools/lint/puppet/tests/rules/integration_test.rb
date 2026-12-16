# frozen_string_literal: true

require_relative '../test_helper'
require 'project_lint/shell'
require 'fileutils'

# Exercise independent monitoring scopes and the project-specific Git selection.
class RulesIntegrationTest < Minitest::Test
  include LintTestSupport

  RULE = :project_monitoring_backend
  PROJECT = <<~YAML
    version: 1
    monitoring:
      backends:
        - resource: profile::target
          variable: profile::agent
          parameter: engine
          value_disabled: disabled
    shell:
      sources:
        extensions: [task]
        prefixes: [audit_]
        directories: [scripts]
        interpreters: [customsh, custom++]
  YAML

  def project(&block)
    Dir.mktmpdir do |root|
      File.write(File.join(root, '.project-lint.yaml'), PROJECT)
      Dir.chdir(root, &block)
    end
  end

  def test_backend_decisions_keep_their_own_target_and_value_for_disabling_monitoring
    code = "if $profile::agent == 'none' { profile::target { 'demo': } }"
    project do
      assert_includes findings(code).first[:message], "engine 'disabled'"
      assert_empty findings(code.sub('none', 'disabled'))
      assert_empty findings(code.sub('profile::target', 'basic_settings::monitoring::custom'))
      assert_empty findings(code.sub('profile::agent', 'basic_settings::monitoring::package'))
    end
    assert_empty findings(code)
  end

  def test_forwarded_parameter_and_original_backend_are_both_checked
    project do
      source = <<~PUPPET
        define profile::wrapper(String $source) {
          if $source == 'selected' { profile::target { 'demo': engine => $source } }
        }
        if $basic_settings::monitoring::package == 'disabled' { basic_settings::monitoring::custom { 'base': } }
      PUPPET
      assert_equal [2, 4], finding_lines(source).sort
      assert_equal [4], finding_lines(source.sub('engine =>', 'other =>'))
    end
  end

  def test_shell_additions_expand_the_inventory
    project do
      assert system('git', 'init', '--quiet')
      sample_sources
      files = ProjectLint::Shell.new.sources.sort
      assert_equal %w[deploy files/audit_sample files/check_old old.sh scripts/_include taskrunner work.task], files
    end
  end

  def sample_sources
    FileUtils.mkdir_p(%w[files scripts module/fixtures])
    %w[files/check_old files/audit_sample scripts/_include old.sh work.task workXtask module/fixtures/ignored.task]
      .each { |name| File.write(name, '') }
    File.write('deploy', "#!/usr/bin/env customsh\n")
    File.write('taskrunner', "#!/usr/bin/env custom++ -e\n")
    File.write('unrelated', "#!/usr/bin/custom++other\n")
    File.symlink('work.task', 'link.task')
  end
end
