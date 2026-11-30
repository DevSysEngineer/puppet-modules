# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'installed_gem_support'

# Exercise the shared profile of the packaged gem in a separate project.
class ExternalRepeatedHardcodedIdentifierTest < Minitest::Test
  include InstalledGemSupport

  def test_packaged_check_and_fix
    path = 'manifests/site.pp'
    options = ['--only-checks', 'project_repeated_hardcoded_identifier']
    before = "notice('demo-worker', 'demo-worker.service')\n"
    after = "$demo_worker = 'demo-worker'\n\nnotice($demo_worker, \"${demo_worker}.service\")\n"
    write(path, before)
    lint(*options, path)
    refute @status.success?
    assert_includes @output, "Hardcoded identifier 'demo-worker'"
    assert_equal before, read(path)
    assert_stable_fix(options, path, after)
  end

  def assert_stable_fix(options, path, after)
    2.times do
      lint(*options, '--fix', path)
      assert @status.success?, @output + @errors
      assert_equal after, read(path)
    end
  end
end
