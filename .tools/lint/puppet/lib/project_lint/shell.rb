# frozen_string_literal: true

require 'open3'
require 'project_lint/rules'
require 'project_lint/shell/source'

module ProjectLint
  # The repository gate and independent consumers use the same inventory and policy.
  class Shell
    def initialize(root = Dir.pwd)
      @root = root
      @rules = Rules.load(root)
    end

    def sources
      files, _, status = Open3.capture3('git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard',
                                        chdir: @root)
      raise IOError, 'cannot inventory shell sources with git ls-files' unless status.success?

      files.split("\0").select do |path|
        file = File.join(@root, path)
        next if path.include?('/fixtures/') || File.symlink?(file) || !File.file?(file)

        shell_source?(file, path)
      end
    end

    def shell_source?(file, path)
      return true if path.match?(/\.sh(?:\.erb|\.epp)?\z/)
      return true if path.match?(%r{(?:\A|/)(?:files|templates)/(?:.*/)?(?:check_|_)})

      File.open(file, 'rb') { |io| io.gets(256).to_s.match?(%r{\A\#!\s*(?:\S*/)?(?:env\s+)?(?:ba|da|k)?sh\b}) }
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
