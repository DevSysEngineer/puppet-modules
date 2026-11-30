# frozen_string_literal: true

require_relative '../test_helper'

# Check file writes and exit status through the native executable.
class CliVariablePrefixTest < Minitest::Test
  include LintCliSupport

  def test_native_fix_with_string_interpolation
    before = "class demo { $demo_port = 123; notice(\"port $demo_port\") }\n"
    after = "class demo { $port = 123; notice(\"port ${port}\") }\n"
    assert_native_fix(before, after, :project_variable_prefix, :variables_not_enclosed)
  end

  def test_partial_fix_keeps_the_warning_exit_status
    options = ['--only-checks', 'project_variable_prefix']
    before = "define demo { $demo_name = 'label'; $demo_port = 123; notice($demo_port) }\n"
    write_source(before)
    assert_cli_failure('--fix', *options, @file)
    assert_equal before.gsub('$demo_port', '$port'), source
    assert_includes @output, 'reserved'
    assert_cli_failure(*options, @file)
    assert_equal 1, diagnostics(@output, 'project_variable_prefix').size
  end
end
