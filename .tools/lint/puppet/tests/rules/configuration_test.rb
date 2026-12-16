# frozen_string_literal: true

require_relative '../test_helper'

# Exercise the packaged defaults and strict, versioned project additions.
class RulesConfigurationTest < Minitest::Test
  RULES = ProjectLint::Rules
  ENTRY = { 'file' => 'tools/check.sh', 'function' => 'parse', 'interpreter' => 'python3',
            'reason' => 'Use the standard XML parser.' }.freeze

  def policy(text = nil)
    RULES.new(File.read(RULES::BASE), text)
  end

  def approved(*entries)
    { 'version' => 1, 'shell' => { 'exceptions' => { 'approved' => entries } } }.to_yaml
  end

  def test_absent_optional_file_uses_only_packaged_defaults
    Dir.mktmpdir do |root|
      rules = RULES.load(root)
      assert_nil rules.report['project']
      assert_empty rules.approvals
      assert_equal %w[140chars puppet_url_without_modules], rules.suppressions_allowed
      assert_includes rules.interpreters_forbidden, 'python'
      assert_equal 'diffutils', rules.command_packages.fetch('cmp')
    end
  end

  def extended
    policy(<<~YAML)
      version: 1
      command_packages: {xmlstarlet: xmlstarlet}
      shell:
        interpreters_forbidden: [custom]
        extensions_forbidden: [demo]
    YAML
  end

  def test_additions_are_typed
    rules = extended
    assert_equal policy.interpreters_forbidden + ['custom'], rules.interpreters_forbidden
    assert_equal policy.extensions_forbidden + ['demo'], rules.extensions_forbidden
    assert_equal policy.command_packages.merge('xmlstarlet' => 'xmlstarlet'), rules.command_packages
  end

  def test_addition_origins
    rules = extended
    assert_equal ['custom'], rules.report.dig('additions', 'shell', 'interpreters_forbidden')
    assert_equal rules.interpreters_forbidden, rules.report.dig('effective', 'shell', 'interpreters_forbidden')
    assert_raises(FrozenError) { rules.command_packages.clear }
  end

  def documented_policy
    guide = File.read(File.expand_path('../../README.md', __dir__))
    section = guide.split('### Gedeelde lintregels aanvullen').last.split(/^### /).first
    section[/^```yaml\n(.*?)^```$/m, 1]
  end

  def test_documented_policy_uses_the_effective_keys
    example = documented_policy
    refute_nil example
    report = policy(example).report
    assert_equal YAML.safe_load(example).except('version'), report.fetch('additions')
    assert_includes report.dig('effective', 'shell', 'interpreters_forbidden'), 'custom'
    assert_equal 'disabled', report.dig('effective', 'monitoring', 'backends').last.fetch('value_disabled')
  end

  def test_registrations_cannot_replace_an_existing_scope
    text = approved(ENTRY)
    assert_equal [ENTRY], policy(text).approvals
    base = File.read(RULES::BASE).sub('approved: []', "approved:\n      - #{ENTRY.to_json}")
    assert_raises(RULES::Error) { RULES.new(base, text) }
    assert_raises(RULES::Error) { policy(approved(ENTRY, ENTRY.merge('interpreter' => 'ruby'))) }
  end

  def test_no_unknown_keys_versions_untyped_settings_or_policy_overrides
    ['version: 2', 'version: 1.0', 'version: "1"', 'typo: false', '',
     'version: 1, shell: {disabled: true}', 'version: 1, shell: null',
     'version: 1, suppressions: {allowed: [all]}', 'version: 1, command_packages: {cmp: cmp}',
     'version: 1, command_packages: {curl: curl}', 'version: 1, command_packages: {foo: false}',
     'version: 1, shell: {interpreters_forbidden: [ruby]}', 'version: 1, shell: {extensions_forbidden: false}',
     'version: 1, shell: {exceptions: {reason_required: false}}',
     'version: 1, shell: {exceptions: {function_scope_required: false}}'].each do |data|
      assert_raises(RULES::Error, data) { policy("{#{data}}") }
    end
  end

  def test_scope_and_reason_are_mandatory
    invalid = { 'file' => %w[/tmp/file ../file a/../b a/./b a/* a//b], 'function' => ['*', '', 'foo()'],
                'interpreter' => ['*', 'sh', '/usr/bin/python3'], 'reason' => [nil, false, ' ', "\n"] }
    invalid.each do |key, values|
      assert_raises(RULES::Error) { policy(approved(ENTRY.except(key))) }
      values.each { |value| assert_raises(RULES::Error) { policy(approved(ENTRY.merge(key => value))) } }
    end
  end

  def test_yaml_must_be_one_unambiguous_data_document
    ['', '---', '[', 'version: !!int 1', 'version: &one 1', "version: 1\n---\nversion: 1",
     "version: 1\nversion: 1", "version: 1\nshell: {exceptions: {}, exceptions: {}}",
     '<<: {version: 1}', 'version: *unknown', 'version: !ruby/object:Object {}'].each do |text|
      error = assert_raises(RULES::Error) { policy(text) }
      assert_includes error.message, RULES::LOCAL
    end
  end

  def test_broken_symlink_is_not_an_absent_configuration
    Dir.mktmpdir do |root|
      File.symlink('unavailable', File.join(root, RULES::LOCAL))
      assert_raises(RULES::Error) { RULES.load(root) }
    end
  end
end
