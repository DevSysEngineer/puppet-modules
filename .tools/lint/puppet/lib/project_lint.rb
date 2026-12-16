# frozen_string_literal: true

# Load upstream plugins before checks that can remove their original fix anchors.
require 'puppet-lint'
require 'project_lint/rules'

# Reject invalid policy before a native --fix run can change any manifest.
begin
  ProjectLint::Rules.load
rescue ProjectLint::Rules::Error => e
  raise unless File.basename($PROGRAM_NAME) == 'puppet-lint'

  abort e.message
end

require 'project_lint/version_output'
ProjectLint::VersionOutput.announce
require 'project_lint/native_fixes'
require 'project_lint/resource_indentation'

require 'project_lint/checks/parameter_order'
require 'project_lint/checks/documentation_layout'
require 'project_lint/checks/documentation'
require 'project_lint/checks/suppressions'
require 'project_lint/checks/interface_calls'
require 'project_lint/checks/parameter_passthrough'
require 'project_lint/checks/comment_spacing'
require 'project_lint/checks/resource_sections'
require 'project_lint/checks/variable_sections'
require 'project_lint/checks/if_sections'
require 'project_lint/checks/layout'
require 'project_lint/array_layout_fixes'
require 'project_lint/checks/positive_flow'
require 'project_lint/checks/shared_conditions'
require 'project_lint/checks/class_check_reuse'
require 'project_lint/checks/monitoring_backend'
require 'project_lint/checks/parameter_alignment'
require 'project_lint/checks/packages'
require 'project_lint/checks/exec_packages'
require 'project_lint/checks/puppet_urls'
require 'project_lint/checks/files'
require 'project_lint/checks/arrays'
require 'project_lint/checks/templates'
require 'project_lint/checks/resource_references'
require 'project_lint/checks/shell'
require 'project_lint/checks/guarded_packages'
require 'project_lint/checks/resource_list_reuse'
require 'project_lint/checks/resource_dependencies'
require 'project_lint/checks/duplicate_function_calls'
require 'project_lint/checks/repeated_hardcoded_identifier'
require 'project_lint/checks/variable_prefix'
