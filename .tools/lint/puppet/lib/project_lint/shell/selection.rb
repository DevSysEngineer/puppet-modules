# frozen_string_literal: true

module ProjectLint
  class Shell
    # Match literal names at path boundaries. Only source selection can be expanded locally.
    class Selection
      def initialize(settings)
        @extensions = settings.fetch('extensions').map { |name| ".#{name}" }
        @directories = settings.fetch('directories')
        @prefixes = settings.fetch('prefixes')
        @directories_excluded = settings.fetch('directories_excluded')
        interpreters = Regexp.union(settings.fetch('interpreters'))
        @shebang = %r{\A\#!\s*(?:\S*/)?(?:env\s+)?#{interpreters}(?!\w)}
      end

      def include?(file, path)
        return false if @directories_excluded.any? { |name| path.include?("/#{name}/") }
        return true if path.end_with?(*@extensions)

        parts = path.split('/')
        name = parts.pop
        return true if parts.intersect?(@directories) && name.start_with?(*@prefixes)

        File.open(file, 'rb') { |io| @shebang.match?(io.gets(256).to_s) }
      end
    end
  end
end
