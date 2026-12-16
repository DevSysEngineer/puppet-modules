# frozen_string_literal: true

module ProjectLint
  class Shell
    # Recognize simple command positions and bindings without expanding any shell text.
    class Commands
      REFERENCE = /\$\{?(\w+)\}?/.freeze
      DISCOVERY = %r{\A(\w+)=\$\(command -v ([\w.+-]+)(?: 2>/dev/null)?\)(?: \|\| die '[^']*')?\z}.freeze

      def initialize(rules)
        @language = Rules.interpreter_pattern(rules.interpreters_forbidden)
        @extensions = Regexp.union(rules.extensions_forbidden)
        @command = command_pattern
        @aliases = {}
        @discoveries = {}
        @pending = {}
      end

      attr_reader :pending

      def command_pattern
        %r{
          (?:\A|[;|&\x60)]|\$\(|\b(?:then|else|do)\s+|\w+=(?=["']?/)) [\s(\{]*
          (?: (?:if|elif|while|until|exec|command|(?:/usr/bin/)?env|sudo|xargs|time|which|!)\s+
            | \w+=(?:"[^"]*"|'[^']*'|[^\s;|&]+)\s+
            | -[\w-]+\s+ )*
          (?: (?:/bin/)?(?:ba|da)?sh\s+-[a-z]*c\s+ )?
          ["']? (?: (?:[\w./+-]*/)?(#{@language}|[\w.-]+\.(?:#{@extensions}))
                   | #{REFERENCE} ) ["']? (?=\s|[;|&<>\x60)]|\z)
        }x
      end

      def discovery(line, number)
        return :duplicate if line.scan(/\b(\w+)=/).flatten.intersect?(@discoveries.keys)

        match = DISCOVERY.match(line)
        return unless match && match[2].match?(/\A#{@language}\z/i)

        name, program = match.captures
        return :duplicate if @aliases.key?(name)

        @aliases[name] = program
        @discoveries[name] = program
        @pending[name] = number
      end

      def bind(line)
        line.scan(%r{\b(\w+)=["']?(?:[\w./+-]*/|\$\{?)?(#{@language})\}?["']?(?=[\s;]|\z)}) do |name, program|
          @aliases[name] ||= program
        end
      end

      def interpreter(variable)
        @aliases[variable] || (:indirect if variable.match?(/\A#{@language}(?:_BIN|_CMD)?\z/i))
      end

      def calls(line)
        bind(line)
        calls = []
        rest = line.gsub(@command) do
          program, variable = Regexp.last_match.captures
          @pending.delete(variable)
          calls << (program || interpreter(variable))
          ''
        end
        # A reference passed through another wrapper is never an approved invocation.
        rest.scan(REFERENCE) { |name| calls << :indirect if indirect?(name.first) }
        calls.compact
      end

      def indirect?(name)
        @discoveries.key?(name) || (name == name.upcase && name.match?(/\A#{@language}(?:_BIN|_CMD)?\z/i))
      end
    end
  end
end
