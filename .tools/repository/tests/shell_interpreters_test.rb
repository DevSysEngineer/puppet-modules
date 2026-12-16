# frozen_string_literal: true

require_relative '../../shared/test_support/bootstrap'
require 'project_lint/shell'

# Apply the packaged linter to this checkout as part of the existing repository gate.
class ShellInterpretersTest < Minitest::Test
  def test_repository_shell_interpreters
    results = {}
    ProjectLint::Shell.new(File.expand_path('../../..', __dir__)).scan do |path, errors|
      results[path] = errors
    end
    refute_empty results, 'Missing repository shell sources'
    problems = results.flat_map { |path, errors| errors.map { |error| "#{path}: #{error}" } }
    assert_empty problems, problems.join("\n")
  end
end
