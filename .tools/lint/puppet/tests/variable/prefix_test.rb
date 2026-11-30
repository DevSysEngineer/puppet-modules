# frozen_string_literal: true

require_relative '../test_helper'

# Exercise the declaration, its references and the boundaries of a safe rename.
class VariablePrefixTest < Minitest::Test
  include LintTestSupport

  RULE = :project_variable_prefix

  def test_detects_bindings_once_at_the_declaration
    code = fixture('variable/fixtures/prefix_bindings')
    problems = findings(code)
    assert_equal([[3, 3], [9, 3]], problems.map { |issue| issue.values_at(:line, :column) })
    assert(problems.all? { |issue| issue[:kind] == :warning })
  end

  def test_reserved_name_and_free_key_in_the_same_fix
    code = fixture('variable/fixtures/prefix_reserved')
    problems, fixed = lint(code, fix: true)
    assert_equal(%i[warning fixed], problems.map { |issue| issue[:kind] })
    assert_includes problems.first[:message], 'reserved'
    assert_equal code.gsub('$naemon_key', '$key'), fixed
    assert_preserved(fixed, [:warning])
  end

  def test_namespaced_prefixes_and_exec_title
    before = fixture('variable/fixtures/prefix_exec')
    after = before.gsub('$rabbitmq_management_admin_cli_exec', '$admin_cli_exec')
                  .gsub('$rabbitmq_management_binding_options', '$options').gsub('$binding_label', '$label')
    assert_fix(before, after, count: 3)
  end

  def test_interpolations_and_destructuring_keep_the_original_spelling
    before = fixture('variable/fixtures/prefix_interpolation_before')
    after = fixture('variable/fixtures/prefix_interpolation_after')
    assert_fix(before, after, count: 2)
  end

  def test_outer_reads_and_shadowed_lambda_parameters_are_distinct
    before = fixture('variable/fixtures/prefix_scopes')
    after = before.sub('$demo_port = 1', '$port = 1').sub('notice($demo_port, $item)', 'notice($port, $item)')
                  .gsub('demo::demo_port', 'demo::port')
    assert_fix(before, after, count: 1)
  end

  def test_collisions_with_parameters_later_assignments_and_existing_reads
    code = fixture('variable/fixtures/prefix_collisions')
    problems, unchanged = lint(code, fix: true)
    assert_equal([:warning] * 3, problems.map { |issue| issue[:kind] })
    assert(problems.all? { |issue| issue[:message].include?('already in use') })
    assert_equal code, unchanged
  end

  def test_two_names_shortening_to_the_same_target
    code = "define demo::worker {\n  $demo_port = 1\n  $worker_port = 2\n}\n"
    assert_preserved(code, %i[warning warning], review: true)
  end

  def test_longest_prefix_wins_when_the_leaf_contains_the_module_name
    before = "define demo::demo_worker { $demo_worker_port = 3; notice($demo_worker_port) }\n"
    assert_fix(before, before.gsub('$demo_worker_port', '$port'), count: 1)
  end

  def test_ambiguous_suffixes_and_reads_keep_their_bindings
    [
      'class demo { $demo_9port = 2 }',
      'class demo { $demo_demo_port = 2 }',
      'class demo { $demo_true = 2; notice("${demo_true}") }',
      'class demo { notice($demo_port); $demo_port = 2 }',
      'class demo { $demo_port = $demo_port }',
      'class demo { $demo_port = 2 }; class child inherits demo { notice($demo_port) }'
    ].each { |code| assert_preserved("#{code}\n", [:warning], review: true) }
  end

  def test_parameter_dynamic_access_and_external_qualified_read_require_review
    assert_preserved("define demo (String $demo_label = 'label') { notice($demo_label) }\n", [:warning], review: true)
    assert_preserved("class demo { $demo_port = 3; notice(getvar('demo_port')) }\n", [:warning], review: true)
    assert_preserved("class demo { $demo_port = 3; notice('$demo_port'.defined) }\n", [:warning], review: true)
    assert_preserved("class demo { $demo_port = 3 }\nnotice($demo::demo_port)\n", [:warning], review: true)
  end

  def test_lambda_would_capture_an_outer_read
    code = "define demo { $demo_port = 3; [1].each |$port| { notice($demo_port) } }\n"
    assert_preserved(code, [:warning], review: true)
  end

  def test_conditional_local_assignment_can_fall_back_to_top_scope
    code = "$demo_port = 12\nclass demo { if false { $demo_port = 80 }; notice($demo_port) }\n"
    assert_preserved(code, [:warning], review: true)
  end

  def test_ignored_reference_blocks_the_entire_rename
    code = <<~PP
      class demo {
        $demo_port = 3
        notice($demo_port) # lint:ignore:project_variable_prefix
      }
    PP
    assert_preserved(code, [:warning])
  end
end
