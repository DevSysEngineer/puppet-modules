# frozen_string_literal: true

require_relative '../test_helper'

# Exercise the real executable and the complete repository profile.
class CliRepeatedHardcodedIdentifierTest < Minitest::Test
  include LintCliSupport

  def test_scan_and_fix_with_the_full_profile
    before = "# Manage the archive.\nservice { 'demo-archive': }\n\n# Observe the service.\n" \
             "notify { 'ready':\n  require => Service['demo-archive'],\n}\n"
    after = "$service_name = 'demo-archive'\n\n#{before.gsub("'demo-archive'", '$service_name')}"
    write_source(before)
    assert_cli_failure(@file)
    assert_includes @output, "project_repeated_hardcoded_identifier: warning: Hardcoded identifier 'demo-archive'"
    assert_equal before, source
    assert_cli_success('--fix', @file)
    assert_equal after, source
    assert_cli_stable(after)
  end
end
