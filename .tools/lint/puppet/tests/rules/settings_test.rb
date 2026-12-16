# frozen_string_literal: true

require_relative '../test_helper'

# Check the schema independently of any project-specific settings in the checkout.
class RulesSettingsTest < Minitest::Test
  RULES = ProjectLint::Rules
  BACKEND = { 'resource' => 'example::check', 'variable' => 'example::agent',
              'parameter' => 'engine', 'value_disabled' => 'disabled' }.freeze

  def setup
    @base = File.read(RULES::BASE)
    @defaults = RULES.new(@base, nil)
  end

  def extend_rules(settings)
    RULES.new(@base, { 'version' => 1 }.merge(settings).to_json)
  end

  def test_protected_lists_cannot_be_extended_or_emptied
    %w[modules packages puppet_urls layout repeated_identifier resource_list_reuse suppressions].each do |section|
      policy = @defaults.effective.fetch(section)
      [policy, {}, nil].each do |value|
        assert_raises(RULES::Error, section) { extend_rules(section => value) }
      end
    end
    assert_raises(RULES::Error) { sources('directories_excluded' => ['deploy']) }
    assert_raises(RULES::Error) { sources('unknown' => []) }
  end

  def sources(additions)
    extend_rules('shell' => { 'sources' => additions })
  end

  def test_only_literal_new_source_names_are_accepted
    %w[directories prefixes interpreters extensions].each do |key|
      [nil, '*', '/', '..', 'a/b', false, @defaults.shell_sources.fetch(key).first].each do |name|
        assert_raises(RULES::Error) { sources(key => [name]) }
      end
      assert_raises(RULES::Error) { sources(key => 'string') }
    end
  end

  def test_extra_backends_are_distinct_and_frozen
    rules = extend_rules('monitoring' => { 'backends' => [BACKEND] })
    assert_equal @defaults.backends + [BACKEND], rules.backends
    assert_equal rules.backends, rules.report.dig('effective', 'monitoring', 'backends')
    assert_equal [BACKEND], rules.report.dig('additions', 'monitoring', 'backends')
    assert_raises(FrozenError) { rules.backends.last['parameter'] = 'another' }
  end

  def test_conflicting_or_incomplete_backend_is_rejected
    first = @defaults.backends.first
    [nil, false, {}, [first], [first.merge('value_disabled' => 'other')], [BACKEND, BACKEND],
     [BACKEND.merge('extra' => 'x')], [BACKEND.except('parameter')]].each do |list|
      assert_raises(RULES::Error) { extend_rules('monitoring' => { 'backends' => list }) }
    end
    BACKEND.each_key do |key|
      invalid = BACKEND.merge(key => '*')
      assert_raises(RULES::Error) { extend_rules('monitoring' => { 'backends' => [invalid] }) }
    end
  end

  def test_invalid_packaged_policy_fails_before_additions
    invalid_values.each do |path, value|
      base = JSON.parse(@defaults.effective.to_json)
      base.dig(*path[0...-1])[path.last] = value
      error = assert_raises(RULES::Error, path.join('.')) { RULES.new(base.to_json, nil) }
      assert_includes error.message, 'rules.yaml'
    end
  end

  def invalid_values
    { %w[layout line_width_maximum] => 141, %w[layout documentation_width_preferred] => 141,
      %w[layout array_width_compact] => 0, %w[modules vendored] => [false],
      %w[resource_list_reuse common_items_minimum] => 1.5, %w[resource_list_reuse overlap_percentage_minimum] => 101,
      %w[packages apt install_options_required] => ['-'], %w[packages apt providers] => [],
      %w[puppet_urls mounts_allowed] => ['.*'], %w[repeated_identifier words_generic] => [true] }
  end
end
