# frozen_string_literal: true

require 'json'
require 'optparse'
require 'project_lint/shell'
require 'project_tools/shared/atomic_file'
require 'project_tools/shared/console'
require 'project_tools/shared/junit_report'

module ProjectLint
  class Shell
    # Keep the native manifest linter and its JSON converter independent of Git.
    class Command
      TITLE = 'Shell interpreters'

      def initialize(output: $stdout, errors: $stderr)
        @output = output
        @errors = errors
        @results = {}
      end

      def run(arguments)
        options = parser
        tasks = options.parse(arguments)
        return display(options) if @help
        return show_config(tasks) if @show
        raise OptionParser::InvalidArgument, options.banner if tasks != ['shell'] || @report == ''

        @console = console
        @console.during { execute }
      rescue OptionParser::ParseError, Rules::Error => e
        @errors.puts e.message
        2
      end

      def console
        ProjectTools::Shared::Console.new(TITLE, output: @output, scope: 'Git working directory',
                                                 software: { tool: 'lint-project' })
      end

      def show_config(tasks)
        raise OptionParser::InvalidArgument, parser.banner if @report || !tasks.empty?

        display(JSON.pretty_generate(Rules.load.report))
      end

      def display(text)
        @output.puts text
        0
      end

      def parser
        OptionParser.new do |cli|
          cli.banner = 'Usage: project-lint shell [--junit REPORT.xml] | project-lint --show-effective-config'
          cli.on('-h', '--help', 'Show usage') { @help = true }
          cli.on('--show-effective-config', 'Show merged rules and their sources as JSON') { @show = true }
          cli.on('--junit REPORT.xml', 'Also write the shell results as JUnit XML') { |path| @report = path }
        end
      end

      def execute
        Shell.new.scan { |path, errors| record(path, errors) }
        write_report if @report
        @console.finish(status: failures.zero? ? 'PASSED' : 'FAILED', execution: 'complete',
                        facts: facts, report: @report)
        failures.zero? ? 0 : 1
      rescue Rules::Error, SystemCallError, IOError => e
        @console.finding(e.message, kind: :error, title: 'Shell lint execution')
        @console.finish(status: 'ERROR', execution: 'incomplete', facts: facts)
        2
      end

      def record(path, errors)
        @results[path] = errors
        errors.each do |error|
          @console.finding(error, source: path, kind: :failure, title: Rules::SHELL_RULE)
        end
        @console.advance(unit: 'files')
      end

      def failures
        @results.count { |_, errors| !errors.empty? }
      end

      def facts
        ["Files: #{@results.size} checked | #{failures} failed"]
      end

      def write_report
        ProjectTools::Shared::AtomicFile.write(@report) do |output|
          ProjectTools::Shared::JunitReport.write(output, name: TITLE, tests: @results.size,
                                                          failures: failures, errors: 0) do |xml|
            @results.each do |path, errors|
              xml.testcase(classname: Rules::SHELL_RULE, name: path) do
                xml.failure(errors.join("\n")) unless errors.empty?
              end
            end
          end
        end
      end
    end
  end
end
