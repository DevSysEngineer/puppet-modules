# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'installed_gem_support'

# Load the check from the packaged gem and fix a consumer's manifest.
class ExternalVariablePrefixTest < Minitest::Test
  include InstalledGemSupport

  def test_packaged_scope_rename
    path = 'manifests/site.pp'
    options = ['--only-checks', 'project_variable_prefix']
    before = "define example::worker { $example_worker_port = 3; notice($example_worker_port) }\n"
    write(path, before)
    lint(*options, path)
    refute @status.success?
    assert_includes @output, 'use $port'
    lint(*options, '--fix', path)
    assert @status.success?, @output + @errors
    assert_equal before.gsub('$example_worker_port', '$port'), read(path)
  end
end
