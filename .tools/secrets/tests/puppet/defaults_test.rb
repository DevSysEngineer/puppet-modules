# frozen_string_literal: true

require_relative '../test_helper'

# Lookup metadata stays safe; every documented source of local default data is inspected.
class PuppetDefaultsTest < SecretsTest
  def test_direct_and_indirect_typed_lookups
    source = [
      '$direct_api_key = lookup("example::api_key", Sensitive[String])',
      '$embedding_api_key_lookup = "example::embedding_api_key"',
      '$api_key = lookup($embedding_api_key_lookup, Sensitive[String])',
      '$settings = { "api_key_lookup" => "example::embedding_api_key" }',
      '$other_api_key = lookup($settings["api_key_lookup"], Sensitive[String])'
    ].join("\n")
    shorter = fixture('indirect_lookup.pp').gsub('$embedding_api_key_lookup', '$embedding_api_lookup')
    scan('--puppet', write('sample.pp', source), write('shorter.pp', shorter))
    assert_puppet_clean
  end

  def test_instance_key_metadata_and_separate_consumer
    consumer = write('config.pp', [
      'class example::config {',
      '  $example::instances.each |$name, $instance| {',
      '    $api_key = lookup($instance["api_key_lookup"], Sensitive[String])',
      '  }',
      '}'
    ].join("\n"))
    scan('--puppet', write('init.pp', instances), consumer)
    assert_puppet_clean
  end

  def instances
    [
      'class example {',
      '  $embedding_api_key_lookup = "example::embedding_api_key"',
      '  $instances = { "embedding" => { "api_key_lookup" => $embedding_api_key_lookup } }',
      '}'
    ].join("\n")
  end

  def test_lookup_suffix_and_namespaces_alone_do_not_allow_literals
    source = [
      '$api_key = "synthetic-api"',
      '$embedding_api_key_lookup = "synthetic-variable"',
      '$settings = { "api_key_lookup" => "synthetic-field" }',
      '$other_api_key = lookup("example::api_key", String, "first", "synthetic-default")',
      '$wrapped = Sensitive("synthetic-wrapped")',
      '$unused_api_key_lookup = "example::unused_api_key"'
    ].join("\n")
    assert_puppet_redaction(source, %w[api variable field default wrapped])
    assert_equal((1..6).to_a, @report['files'].first['findings'].map { |finding| finding['line'] })
  end

  def test_uncertain_indirection_still_blocks_the_key
    source = fixture('indirect_lookup.pp')
    assert_rejected(source.sub('example::embedding_api_key', 'synthetic-only'))
    assert_rejected(source.sub('example::', 'example::::'))
    assert_rejected(source.sub("['api_key_lookup']", "['other']"))
    assert_rejected(source.sub('lookup(', 'other('))
    assert_rejected(source.sub('Sensitive[String]', 'String'))
    references = %w[$embedding_api_key_lookup $example::embedding_api_key_lookup $::example::settings]
    references.each { |reference| assert_rejected(source.sub('896', reference)) }
  end

  def test_instance_metadata_must_match_the_producer
    assert_rejected(instances.sub('example::', 'other::'))
    assert_rejected(instances.sub('"embedding"', '"other"'))
    assert_rejected(instances.sub('$instances', '$settings'))
  end

  def assert_rejected(source)
    scan('--puppet', write('sample.pp', source))
    assert_complete_scan
    assert_equal(['puppet_hardcoded_value'], @report['files'].first['findings'].map { |finding| finding['rule'] })
  end

  def test_lookup_hash_defaults_and_overrides_are_values
    source = <<~PUPPET
      $data = Sensitive(lookup('example', {default_values_hash => {'example' => 'synthetic-default'}}))
      $other = Sensitive(lookup('example', {'override' => {'example' => 'synthetic-override'}}))
    PUPPET
    assert_puppet_redaction(source, %w[default override])
  end

  def test_unquoted_keys_and_bare_string_values_are_inspected
    source = <<~PUPPET
      $settings = { password => 'synthetic-bare-key' }
      $password = synthetic_bare_value
    PUPPET
    assert_puppet_redaction(source, ['bare-key'])
    assert_masked('synthetic_bare_value')
  end

  def test_requested_resource_lookup_is_safe
    path = write('sample.pp', <<~PUPPET)
      mysql::user { 'example':
        ensure   => present,
        username => 'example',
        password => lookup('mysql::user::example::password', Sensitive[String]),
      }
    PUPPET
    scan('--puppet', path)
    assert_puppet_clean
  end

  def test_selector_labels_and_resource_state_are_not_credentials
    path = write('sample.pp', <<~PUPPET)
      $token_ensure = present
      $password = $ensure ? { present => $data.unwrap, default => undef }
    PUPPET
    scan('--puppet', path)
    assert_puppet_clean
  end
end
