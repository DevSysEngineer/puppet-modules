# frozen_string_literal: true

require_relative '../../shared/test_support/bootstrap'
require_relative 'shell_interpreters'

# Enforce the repository's interpreter approvals independently of shell execution.
class ShellInterpretersTest < Minitest::Test
  include ShellInterpreters

  ROOT = File.expand_path('../../..', __dir__)

  def test_repository_shell_interpreters
    paths = shell_sources(ROOT)
    assert_includes paths, NCSC, 'Missing approved shell source'
    errors = paths.flat_map { |path| shell_errors(path, File.binread(File.join(ROOT, path))) }
    assert_empty errors, errors.join("\n")
  end

  def test_interpreter_invocations
    [
      'python3 -c "pass"', '/usr/bin/python3.12 helper.py', 'env python - <<EOF',
      'printf data | perl -ne "print"', 'if ruby -e "exit"; then :; fi',
      'output=$(node --eval "1")', 'command php -r "exit;"', 'exec lua helper.lua',
      'INTERPRETER=$(command -v python3)', '"/opt/bin/ruby" script.rb', '${PYTHON} -',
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
    assert_equal ['test.sh:3: unapproved interpreter in shell code'], shell_errors('test.sh', source)
  end

  def test_approval_is_bound_to_the_file_and_function
    approved = File.binread(File.join(ROOT, NCSC))
    refute_empty shell_errors('another/check_ncsc_advisories', approved)
    refute_empty shell_errors(NCSC, approved.sub('read_ncsc_news()', 'other()'))
    refute_empty shell_errors(NCSC, approved.sub('import json', "import json\nimport os"))
  end

  def test_approval_allows_one_discovery_and_one_invocation
    approved = File.binread(File.join(ROOT, NCSC))
    refute_empty shell_errors(NCSC, "#{approved}\n# Approved exception\n$PYTHON -c 'pass'\n")
    refute_empty shell_errors(NCSC, "#{approved}\n#{approved[DISCOVERY]}\n")
    refute_empty shell_errors(NCSC, "#{approved}\n#{approved[PARSER]}\n")
  end

  def test_inventory_includes_new_files_and_fragments
    Dir.mktmpdir do |root|
      assert system('git', 'init', '--quiet', root)
      Dir.mkdir(File.join(root, 'templates'))
      %w[example.sh templates/_fragment templates/check_example].each { |name| File.write(File.join(root, name), '') }
      File.write(File.join(root, 'deploy'), "#!/usr/bin/env sh\n")
      File.write(File.join(root, 'other.rb'), "#!/usr/bin/env ruby\n")
      assert_equal %w[deploy example.sh templates/_fragment templates/check_example], shell_sources(root).sort
    end
  end
end
