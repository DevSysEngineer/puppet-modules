# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = 'lint-project'
  spec.version = '0.5.0'
  spec.summary = 'Project Puppet-lint checks and JUnit reports'
  spec.authors = ['Puppet modules maintainers']
  spec.license = 'Apache-2.0'
  spec.homepage = 'https://github.com/DevSysEngineer/puppet-modules'
  spec.required_ruby_version = '>= 3.2'
  spec.files = Dir.chdir(__dir__) do
    Dir['lib/**/*.rb', 'bin/*', 'config/*', 'README.md', 'LICENSE',
        'docs/CODE_RULES.md', 'docs/DOCUMENTATION_RULES.md', 'docs/OPERATIONAL_RULES.md']
  end
  spec.bindir = 'bin'
  spec.executables = %w[project-lint puppet-lint-junit]
  spec.require_paths = ['lib']

  spec.add_dependency 'project-tools-shared', '>= 0.1.2', '< 0.2.0'
  spec.add_dependency 'json', '>= 2'
  spec.add_dependency 'puppet-lint', '~> 5.1'
  spec.add_dependency 'puppet-lint-param-types', '~> 3.0'
  spec.add_dependency 'puppet-lint-trailing_comma-check', '~> 3.0'
end
