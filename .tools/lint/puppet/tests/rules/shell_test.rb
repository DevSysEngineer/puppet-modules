# frozen_string_literal: true

require_relative '../test_helper'
require 'project_lint/shell'

# Check synthetic sources without executing scripts or templates.
class RulesShellTest < Minitest::Test
  EXAMPLE = <<~SH
    ENGINE=$(command -v python3 2>/dev/null) || die 'not available'
    # Parse nested XML using a standard library.
    # lint:ignore:shell_interpreter
    parse() {
        $ENGINE - "$1" <<'CODE'
    print("python3 -")
    CODE
    }
    # lint:endignore
  SH

  def setup
    @rules = ProjectLint::Rules.new(File.read(ProjectLint::Rules::BASE), <<~YAML)
      version: 1
      shell:
        interpreters_forbidden: [custom]
        extensions_forbidden: [demo]
        exceptions:
          approved:
            - {file: feed.sh, function: parse, interpreter: python3, reason: Parse XML safely.}
    YAML
  end

  def shell_errors(path, source)
    ProjectLint::Shell::Source.new(@rules, path).check(source)
  end

  def test_interpreter_invocations
    [
      'python3 -c "pass"', '/usr/bin/python3.12 helper.py', 'env python - <<EOF',
      'printf data | perl -ne "print"', 'if ruby -e "exit"; then :; fi',
      'output=$(node --eval "1")', 'command php -r "exit;"', 'exec lua helper.lua',
      'INTERPRETER=$(command -v python3)', '"/opt/bin/ruby" script.rb', '${PYTHON} -', 'custom -', './tool.demo',
      'PY=/usr/bin/python3', 'true && "$PERL" -e 0', "env \\\n  python3 -", 'f() { python3 -; }'
    ].each do |command|
      refute_empty shell_errors('test.sh', "#!/bin/sh\n#{command}\n"), command
    end
  end

  def test_ordinary_shell_and_application_arguments
    assert_empty shell_errors('test.sh', <<~'SH')
      # python3 -c is forbidden
      printf '%s\n' 'python3' 'node' 'perl'
      awk '{print $1}' "$1" | jq -R .
      docker exec container php occ status
      package=nodejs
      NODEJS_GROUP=nodejs
      printf "%s" "$NODEJS_GROUP"
      .[] | . as $node |
    SH
  end

  def test_literal_aliases_and_nested_commands
    [
      'tool=python3; "$tool" -', 'engine="$PYTHON"; $engine -c pass',
      "# Approved exception \\\npython3 -c pass", 'wrapper --run "$PYTHON" -',
      '/usr/bin/env python3.11 -', "sh -c 'ruby -e 0'", './helper.py', '${PYTHON_BIN} -',
      'x=$(printf data | node -)', 'run() { perl -e 1; }'
    ].each do |command|
      refute_empty shell_errors('test.sh', command), command
    end
  end

  def test_diagnostics_keep_line_numbers_and_omit_arguments
    source = "echo \\\n one\npython3 -c 'private argument'\n"
    assert_equal ['line 3: unapproved interpreter in shell code'], shell_errors('test.sh', source)
  end

  def test_scope_binds_both_the_marker_and_registration
    assert_empty shell_errors('feed.sh', EXAMPLE)
    assert_empty shell_errors('feed.sh', EXAMPLE.gsub("\n", "\r\n"))
    refute_empty shell_errors('other.sh', EXAMPLE)
    refute_empty shell_errors('feed.sh', EXAMPLE.sub('parse()', 'other()'))
    refute_empty shell_errors('feed.sh', '')
  end

  def test_exact_interpreter_and_local_explanation
    refute_empty shell_errors('feed.sh', EXAMPLE.sub('python3', 'python3.11'))
    refute_empty shell_errors('feed.sh', EXAMPLE.sub('python3', 'perl'))
    refute_empty shell_errors('feed.sh', EXAMPLE.gsub(/^# lint:.*$/, ''))
    refute_empty shell_errors('feed.sh', EXAMPLE.sub(/^# Parse.*$/, ''))
  end

  def test_rejects_unpaired_nested_unused_and_unknown_controls
    [EXAMPLE.sub('# lint:endignore', ''), EXAMPLE.sub('shell_interpreter', '140chars'),
     EXAMPLE.sub('parse()', "# lint:ignore:shell_interpreter\nparse()"),
     EXAMPLE.sub('}', "}\nother() {\n}"), EXAMPLE.sub('$ENGINE', 'true'),
     EXAMPLE.sub('parse() {', 'true'), EXAMPLE.sub("CODE\n", "OTHER\n"),
     "# lint:endignore\n#{EXAMPLE}", "#{EXAMPLE}\n#{EXAMPLE}"].each do |text|
      refute_empty shell_errors('feed.sh', text), text
    end
  end

  def test_one_invocation_in_one_function
    direct = EXAMPLE.lines.drop(1).join.sub('$ENGINE', 'python3')
    assert_empty shell_errors('feed.sh', direct)
    ['python3 -', '$ENGINE -', 'wrapper "$ENGINE"', 'ruby -', EXAMPLE.lines.first].each do |extra|
      refute_empty shell_errors('feed.sh', "#{EXAMPLE}\n#{extra}")
      refute_empty shell_errors('feed.sh', EXAMPLE.sub('}', "#{extra}\n}"))
    end
  end

  def test_approval_cannot_follow_a_reassigned_variable_or_another_function
    reassigned = EXAMPLE.sub('parse() {', "parse() {\nENGINE=perl")
    refute_empty shell_errors('feed.sh', reassigned)
    escaped = EXAMPLE.sub('parse() {', "parse() {\n  :\n}; other() {")
    refute_empty shell_errors('feed.sh', escaped)
  end
end
