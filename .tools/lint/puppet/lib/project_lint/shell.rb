# frozen_string_literal: true

require 'open3'
require 'project_lint/rules'
require 'project_lint/shell/source'
require 'project_lint/shell/selection'

module ProjectLint
  # The repository gate and independent consumers use the same inventory and policy.
  class Shell
    def initialize(root = Dir.pwd)
      @root = root
      @rules = Rules.load(root)
      @selection = Selection.new(@rules.shell_sources)
    end

    def sources
      files, _, status = Open3.capture3('git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard',
                                        chdir: @root)
      raise IOError, 'cannot inventory shell sources with git ls-files' unless status.success?

      files.split("\0").select do |path|
        file = File.join(@root, path)
        next if File.symlink?(file) || !File.file?(file)

        @selection.include?(file, path)
      end
    end

    def scan
      inventory = sources
      missing = @rules.approvals.map { |entry| entry.fetch('file') } - inventory
      (inventory + missing).uniq.sort.each do |path|
        errors = if missing.include?(path)
                   ['approved file missing from shell selection']
                 else
                   Source.new(@rules, path).check(File.binread(File.join(@root, path)))
                 end
        yield path, errors
      end
    end
  end
end
