# frozen_string_literal: true

require_relative '../../../shared/test_support/bootstrap'
require 'yaml'

# Preserve setup, report publication and scan privacy independently of phase assertions.
class ToolingWorkflowTest < Minitest::Test
  ROOT = File.expand_path('../../../..', __dir__)

  def test_secret_status_runs_for_every_push_pull_request_and_merge_group
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    triggers = workflow.fetch('on') { workflow.fetch(true) }
    assert_equal %w[merge_group pull_request push], triggers.keys.sort
    group = '${{ github.workflow }}-${{ github.event_name }}-${{ github.event.pull_request.number || github.run_id }}'
    assert_equal group, workflow.dig('concurrency', 'group')
    assert_equal true, workflow.dig('concurrency', 'cancel-in-progress')
  end

  def test_secret_job_is_mandatory_and_reports_no_source
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    steps = workflow.dig('jobs', 'puppet_secrets', 'steps')
    assert_includes steps.filter_map { |step| step['run'] }, 'bundle exec rake secrets:puppet'
    refute(steps.any? { |step| step.key?('if') || step.key?('continue-on-error') })
  end

  def test_checkout_checks_do_not_print_source_diffs
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    workflow.fetch('jobs').each_value do |job|
      runs = job.fetch('steps').filter_map { |step| step['run'] }.join("\n")
      refute_includes runs, 'git diff --exit-code'
      assert_includes runs, 'git diff --quiet HEAD --'
    end
  end

  def test_test_job_explicitly_requests_the_published_reports
    steps = tool_test_steps
    test_step = steps.find { |step| step['run'] == 'bundle exec rake test:tools --jobs 2' }
    reports = test_step.fetch('env').fetch('MINITEST_REPORTERS_REPORTS_DIR')
    refute_empty reports
    upload, summary = reporting_steps(steps)
    assert_equal "#{reports}/TEST-*.xml", upload.dig('with', 'path')
    assert_equal "#{reports}/TEST-*.xml", summary.dig('with', 'paths')
  end

  def tool_test_steps
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    workflow.fetch('jobs').fetch('tool_tests').fetch('steps')
  end

  def test_validation_job_explicitly_requests_the_published_report
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    steps = workflow.fetch('jobs').fetch('puppet_syntax').fetch('steps')
    upload, = reporting_steps(steps)
    report = upload.dig('with', 'path')
    assert_includes steps.filter_map { |step| step['run'] }, "bundle exec rake 'syntax:puppet[#{report}]' --jobs 2"
  end

  def test_catalog_job_explicitly_requests_the_published_report
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    steps = workflow.fetch('jobs').fetch('puppet_catalog').fetch('steps')
    upload, = reporting_steps(steps)
    report = upload.dig('with', 'path')
    assert_includes steps.filter_map { |step| step['run'] }, "bundle exec rake 'catalog:compile[#{report}]' --jobs 2"
    assert_equal '${{ !cancelled() }}', upload.fetch('if')
  end

  def test_dependency_artifact_and_summary_use_the_same_report_on_failure
    steps = dependency_steps
    upload, summary = reporting_steps(steps)
    assert_equal '${{ !cancelled() }}', upload.fetch('if')
    assert_equal 'error', upload.dig('with', 'if-no-files-found')
    assert_equal upload.dig('with', 'path'), summary.dig('with', 'paths')
    assert_equal 'fail', summary.dig('with', 'show')
    assert_equal false, summary.dig('with', 'folded')
  end

  def dependency_steps
    workflow = YAML.load_file(File.join(ROOT, '.github/workflows/checks.yml'))
    workflow.fetch('jobs').fetch('puppet_dependencies').fetch('steps')
  end

  def reporting_steps(steps)
    ['actions/upload-artifact@', 'test-summary/'].map do |prefix|
      steps.find { |step| step.fetch('uses', '').start_with?(prefix) }
    end
  end

  def test_composite_action_keeps_existing_installation_choices
    action = YAML.load_file(File.join(ROOT, '.github/actions/setup-tooling/action.yml'))
    assert_equal 'composite', action.dig('runs', 'using')
    ruby, bundler, platform, cache, install = action.dig('runs', 'steps')
    assert_equal 'ruby/setup-ruby@v1', ruby.fetch('uses')
    assert_equal({ 'ruby-version' => 'ruby', 'bundler' => 'none' }, ruby.fetch('with'))
    assert_installation_steps([bundler, install])
    refute install.key?('if')
    assert_bundle_cache(platform, cache)
  end

  def assert_bundle_cache(platform, cache)
    assert_equal 'platform', platform.fetch('id')
    assert_equal 'actions/cache@v5', cache.fetch('uses')
    assert_equal 'vendor/bundle', cache.dig('with', 'path')
    assert_equal "gems-${{ steps.platform.outputs.key }}-${{ hashFiles('Gemfile.lock') }}", cache.dig('with', 'key')
  end

  def assert_installation_steps(steps)
    ['gem install bundler', 'bundle install'].zip(steps).each do |command, step|
      assert_includes step.fetch('run'), "if #{command}; then"
      assert_includes step.fetch('run'), 'source "$GITHUB_ACTION_PATH/../../../.tools/shared/ci/log.sh"'
      assert_includes step.fetch('run'), 'ci_end "$?" ERROR incomplete'
    end
    assert(steps.all? { |step| step.fetch('shell') == 'bash' })
  end
end
