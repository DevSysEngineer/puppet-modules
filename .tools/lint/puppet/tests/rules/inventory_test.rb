# frozen_string_literal: true

require_relative '../test_helper'
require 'project_lint/shell'

# Check the Git selection and missing registrations independently of shell parsing.
class RulesInventoryTest < Minitest::Test
  CONFIG = <<~YAML
    version: 1
    shell:
      exceptions:
        approved:
          - {file: feed.sh, function: parse, interpreter: python3, reason: Parse XML.}
  YAML

  def test_approval_for_unselected_file_fails
    Dir.mktmpdir do |root|
      assert system('git', 'init', '--quiet', root)
      File.write(File.join(root, '.project-lint.yaml'), CONFIG)
      results = {}
      ProjectLint::Shell.new(root).scan { |file, errors| results[file] = errors }
      assert_equal ['approved file missing from shell selection'], results.fetch('feed.sh')
    end
  end

  def test_inventory_includes_new_files_and_fragments
    Dir.mktmpdir do |root|
      assert system('git', 'init', '--quiet', root)
      Dir.mkdir(File.join(root, 'templates'))
      %w[example.sh templates/_fragment templates/check_example].each { |name| File.write(File.join(root, name), '') }
      File.write(File.join(root, 'deploy'), "#!/usr/bin/env sh\n")
      File.write(File.join(root, 'other.rb'), "#!/usr/bin/env ruby\n")
      sources = ProjectLint::Shell.new(root).sources
      assert_equal %w[deploy example.sh templates/_fragment templates/check_example], sources.sort
    end
  end
end
