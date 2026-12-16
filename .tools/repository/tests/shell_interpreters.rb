# frozen_string_literal: true

require 'digest'
require 'open3'

# Lint shell sources without executing templates or disclosing command arguments.
module ShellInterpreters
  # Only the reviewed RSS parser and its exact command discovery are approved.
  NCSC = 'basic_settings/templates/monitoring/check_ncsc_advisories'
  DISCOVERY = %r{^PYTHON=\$\(command -v python3 2>/dev/null\) \|\| die 'python3 not available'$}.freeze
  PARSER = /^read_ncsc_news\(\) \{\n.*?^\}$/m.freeze
  PARSER_SHA256 = '5a2e7810864f4df20dfb3cd9037d27d1b8b9e09b51a61acb0b17ce43775d4539'

  # Match interpreter names at command positions so application arguments can still name runtimes.
  LANGUAGE = /(?:pythonw?|pypy|perl|j?ruby|node(?:js)?|php|lua(?:jit)?|tclsh|rscript|
                 groovy|julia|deno|pwsh|powershell|bun)(?:\d+(?:\.\d+)*)?/ix.freeze
  ASSIGNMENT = %r{\b(\w+)=["']?(?:[\w./+-]*/|\$\{?)?(#{LANGUAGE})\}?["']?(?=[\s;]|\z)}.freeze
  COMMAND = %r{
    (?:\A|[;|&`)]|\$\(|\b(?:then|else|do)\s+|\w+=(?=["']?/)) [\s(\{]*
    (?: (?:if|elif|while|until|exec|command|(?:/usr/bin/)?env|sudo|xargs|time|which|!)\s+
      | \w+=(?:"[^"]*"|'[^']*'|[^\s;|&]+)\s+
      | -[\w-]+\s+ )*
    (?: (?:/bin/)?(?:ba|da)?sh\s+-[a-z]*c\s+ )?
    ["']? (?: (?:[\w./+-]*/)?(#{LANGUAGE}|[\w.-]+\.(?:py|pl|rb|js|lua|php))
             | \$\{?(\w+)\}? ) ["']? (?=\s|[;|&<>`)]|\z)
  }x.freeze

  def shell_sources(root)
    files, errors, status = Open3.capture3('git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard',
                                           chdir: root)
    raise errors unless status.success?

    files.split("\0").select do |path|
      file = File.join(root, path)
      next if path.include?('/fixtures/') || File.symlink?(file) || !File.file?(file)

      shell_source?(file, path)
    end
  end

  def shell_source?(file, path)
    if path.match?(/\.sh(?:\.erb|\.epp)?\z/) || path.match?(%r{(?:\A|/)(?:files|templates)/(?:.*/)?(?:check_|_)})
      return true
    end

    File.open(file, 'rb') { |io| io.gets(256).to_s.match?(%r{\A\#!\s*(?:\S*/)?(?:env\s+)?(?:ba|da|k)?sh\b}) }
  end

  def shell_errors(path, source)
    source = source.gsub("\r\n", "\n")
    if path == NCSC
      unless approved?(source)
        return ["#{path}: missing or changed Python discovery or RSS parser, review the exception"]
      end

      source = source.sub(DISCOVERY, '').sub(PARSER) { |body| "\n" * body.count("\n") }
    end
    interpreter_calls(path, source.gsub(/^[ \t]*#.*$/, ''))
  end

  def approved?(source)
    parser = source[PARSER]
    source.match?(DISCOVERY) && parser && Digest::SHA256.hexdigest(parser) == PARSER_SHA256
  end

  def interpreter_calls(path, source)
    aliases = source.scan(ASSIGNMENT).to_h
    errors = []
    number = 1
    source.split(/(?<!\\)\n/).each do |line|
      command = line.gsub("\\\n", '').strip
      errors << "#{path}:#{number}: unapproved interpreter in shell code" if forbidden_command?(command, aliases)
      number += line.count("\n") + 1
    end
    errors
  end

  def forbidden_command?(command, aliases)
    # Prevent a second use of the approved executable even through another wrapper.
    return true if command.match?(/\$\{?PYTHON\b/)

    command.scan(COMMAND).any? do |program, variable|
      program || aliases.key?(variable) || variable.match?(/\A#{LANGUAGE}(?:_BIN|_CMD)?\z/i)
    end
  end
end
