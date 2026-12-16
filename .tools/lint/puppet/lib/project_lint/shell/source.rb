# frozen_string_literal: true

require 'project_lint/shell/commands'

module ProjectLint
  class Shell
    # Approvals are consumed once and never switch off scanning of the marked function.
    class Source
      START = "# lint:ignore:#{Rules::SHELL_RULE}"
      FINISH = '# lint:endignore'
      FUNCTION = /\A([A-Za-z_]\w*)\s*\(\s*\)\s*\{\z/.freeze

      def initialize(rules, path)
        @commands = Commands.new(rules)
        @next_line = 1
        @approved = rules.approvals.select { |item| item['file'] == path }.to_h { |item| [item['function'], item] }
        @errors = []
      end

      def check(source)
        statements(source.gsub("\r\n", "\n").lines(chomp: true))
        problem(@start, 'unclosed shell suppression') if @start
        @commands.pending.each_value { |number| problem(number, 'unused interpreter discovery') }
        @errors << 'unused shell approval' unless @approved.empty?
        @errors
      end

      def problem(number, reason)
        @errors << "line #{number}: #{reason}"
      end

      def statements(lines)
        until lines.empty?
          number = @next_line
          line = lines.shift.strip
          @next_line += 1
          comment = line.start_with?('#')
          line = continuation(line, lines) unless comment
          process(line, number, comment)
          @previous = line
          literal_body(line, lines, number) unless comment
        end
      end

      def continuation(line, lines)
        while line.end_with?('\\') && !lines.empty?
          line = line.delete_suffix('\\') + lines.shift.rstrip
          @next_line += 1
        end
        line
      end

      def literal_body(line, lines, number)
        delimiter = line[/\A(?:[^#'"]|"[^"]*")*<<'(\w+)'\z/, 1]
        return unless delimiter

        until lines.empty?
          @next_line += 1
          return if lines.shift == delimiter
        end
        problem(number, 'unterminated literal heredoc')
      end

      def process(line, number, comment)
        return control(line, number) if line.match?(/#\s*lint:(?:ignore|endignore)\b/)

        boundary(line, number) if @start
        return if comment

        discovery = @commands.discovery(line, number)
        problem(number, 'duplicate or reassigned interpreter discovery') if discovery == :duplicate
        return if discovery

        @commands.calls(line).each { |program| invocation(program, number) }
      end

      def control(line, number)
        if line == START && !@start
          open_scope(number)
        elsif line == FINISH && @closed
          problem(number, 'expected one approved invocation') unless @used
          @start = @approval = @closed = nil
        else
          problem(number, 'invalid shell suppression')
        end
      end

      def open_scope(number)
        problem(number, 'explain the exception above the marker') unless @previous&.match?(/\A#\s+\S/)
        @start = number
        @used = false
      end

      def boundary(line, number)
        if @previous == START
          @approval = @approved.delete(line[FUNCTION, 1])
          problem(number, 'expected a registered function') unless @approval
        elsif line == '}' && !@closed
          @closed = true
        elsif @closed || line.match?(/\A\}|(?:\A|[; ])\w+\s*\(\s*\)\s*\{/)
          problem(number, 'suppression must cover exactly one function')
        end
      end

      def invocation(program, number)
        if @approval && !@closed && !@used && @approval['interpreter'] == program
          @used = true
        else
          problem(number, 'unapproved interpreter in shell code')
        end
      end
    end
  end
end
