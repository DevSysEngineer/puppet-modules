# @summary Manages the NodeSource APT repository and Node.js package.
#
# This private helper writes or removes the NodeSource APT source and signing key, installs or purges `nodejs`,
# refreshes APT on repository changes, restricts npm and npx execution to the `nodejs` group, and adds audit coverage
# for npm-related tooling when auditd is present.
#
# @example Internal use from basic_settings
#   class { 'basic_settings::packages::node':
#     deb_version => 'list',
#     enable      => true,
#     version     => 20,
#   }
#
# @param deb_version
#   APT source format to manage: `list` or `822`. The alternative format is always removed, including when disabled.
#
# @param enable
#   Creates the repository, imports its key, and installs Node.js when `true`; removes them when `false`.
#
# @param version
#   Node.js major version used in the NodeSource repository URL. The default is 20.
#
# @api private
class basic_settings::packages::node (
  Enum['list', '822'] $deb_version,
  Boolean             $enable,
  Integer             $version     = 20,
) {
  # Share the names used by related resources and their dependencies.
  $apt_name = 'apt'
  $runtime_name = 'node'
  $nodejs_name = 'nodejs'
  $package_node_key_name = 'package_node_key'
  $package_node_source_file_title = 'package_node_source'
  $package_node_source_reload_exec = 'package_node_source_reload'

  # Provide the shell and source-list tools on both installation and removal paths.
  $source_packages = [$apt_name, 'coreutils', 'dash']
  stdlib::ensure_packages($source_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Check if we need newer format for APT
  if ($deb_version == '822') {
    # Use the .sources filename for a deb822 repository definition.
    $file = "/etc/${apt_name}/sources.list.d/nodesource.sources"
    $alternative = "/etc/${apt_name}/sources.list.d/nodesource.list"
  } else {
    # Use the .list filename for a one-line APT repository definition.
    $file = "/etc/${apt_name}/sources.list.d/nodesource.list"
    $alternative = "/etc/${apt_name}/sources.list.d/nodesource.sources"
  }

  # Remove the unused source format before applying the selected source and refreshing APT.
  file { $alternative:
    ensure  => absent,
    require => Package[$source_packages],
    before  => File[$package_node_source_file_title],
    notify  => Exec[$package_node_source_reload_exec],
  }

  # Set repository and permission-helper paths.
  $key = '/usr/share/keyrings/nodesource.gpg'
  $npm_permission_helper_path = "/usr/local/lib/puppet/package-${runtime_name}-npm-permissions"

  # Escape managed paths before shell commands and guards use them.
  $key_shell = stdlib::shell_escape($key)
  $npm_permission_helper_path_shell = stdlib::shell_escape($npm_permission_helper_path)

  # Refresh the APT cache only after the managed repo state changes.
  exec { $package_node_source_reload_exec:
    command     => '/usr/bin/apt-get update',
    refreshonly => true,
    require     => Package[$source_packages],
  }

  # Provision Node.js access and its repository only when this package source is enabled.
  if ($enable) {
    # Install the download and signing tools only while this repository is enabled.
    $repository_packages = ['apt-transport-https', 'ca-certificates', 'curl', 'gnupg']
    stdlib::ensure_packages($repository_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })
    $repository_required_packages = concat($source_packages, $repository_packages)

    # The nodejs group is the local authorization boundary for running npm and npx without giving package-management rights.
    group { $nodejs_name:
      ensure => present,
      system => true,
    }

    # Get source
    if ($deb_version == '822') {
      # Render the selected repository and signing key in deb822 format.
      $source = "Types: deb\nURIs: https://deb.nodesource.com/${runtime_name}_${version}.x\nSuites: nodistro\nComponents: main\nSigned-By:${key}\n"
    } else {
      # Render the selected repository and signing key in one-line APT format.
      $source = "deb [signed-by=${key}] https://deb.nodesource.com/${runtime_name}_${version}.x nodistro main\n"
    }

    # Manage the NodeSource APT source explicitly instead of executing an upstream shell bootstrap.
    file { $package_node_source_file_title:
      ensure  => file,
      path    => $file,
      owner   => 'root',
      group   => 'root',
      mode    => '0644',
      content => "# Managed by puppet\n${source}",
      notify  => Exec[$package_node_source_reload_exec],
      require => Package[$source_packages],
    }

    # Download and install the repository signing key in a dedicated keyring file.
    exec { $package_node_key_name:
      provider => shell,
      command  => "/usr/bin/curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor | tee ${key_shell} >/dev/null; chmod 644 ${key_shell}", # lint:ignore:140chars
      unless   => "test -e ${key_shell}",
      notify   => Exec[$package_node_source_reload_exec],
      require  => Package[$repository_required_packages],
    }

    # Install Node.js only after the managed source and key have been applied.
    package { $nodejs_name:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => [
        File[$package_node_source_file_title],
        Exec[$package_node_key_name, $package_node_source_reload_exec],
      ],
    }

    # Ensure the shared Puppet helper directory exists before installing the npm permission helper.
    if (!defined(File['/usr/local/lib/puppet'])) {
      file { '/usr/local/lib/puppet':
        ensure => directory,
        owner  => 'root',
        group  => 'root',
        mode   => '0755' # Helper scripts stored here need to be reachable by Puppet-managed commands.
      }
    }

    # Supply the shared permission helper's interpreter and external commands.
    $permission_packages = ['findutils', 'libc-bin']
    stdlib::ensure_packages($permission_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })
    $permission_required_packages = concat($source_packages, $permission_packages)

    # Install the permission helper separately so the recursive mode logic stays reviewable and avoids npm or npx execution.
    file { $npm_permission_helper_path:
      ensure  => file,
      source  => 'puppet:///modules/basic_settings/package_node/npm-permissions',
      owner   => 'root',
      group   => 'root',
      mode    => '0700',
      require => [
        File['/usr/local/lib/puppet'],
        Package[$permission_required_packages],
      ],
    }

    # Keep the npm package tree root-owned while granting the nodejs group only read and execute access needed by npm and npx.
    exec { "package_${runtime_name}_npm_permissions":
      command => $npm_permission_helper_path_shell,
      unless  => "${npm_permission_helper_path_shell} --check",
      require => [
        Group[$nodejs_name],
        Package[$nodejs_name],
        File[$npm_permission_helper_path],
      ],
    }

    # Create list of packages that is suspicious
    $suspicious_packages = ['/usr/local/npm']

    # Setup audit rules
    if (defined(Package['auditd'])) {
      basic_settings::security::audit { $runtime_name:
        rule_suspicious_packages => $suspicious_packages,
      }
    }
  } else {
    # Remove repository files only after APT and the Node.js removal resource.
    $removal_packages = [$apt_name, $nodejs_name]

    # Remove nodejs package
    package { $nodejs_name:
      ensure => purged,
    }

    # Preserve package removal before cleaning either repository format.
    Package[$nodejs_name] -> File[$alternative]

    # Remove the local npm permission helper when Node.js package management is disabled.
    file { $npm_permission_helper_path:
      ensure => absent,
    }

    # Remove the managed NodeSource repo file when the feature is disabled.
    file { $package_node_source_file_title:
      ensure  => absent,
      path    => $file,
      notify  => Exec[$package_node_source_reload_exec],
      require => Package[$removal_packages],
    }

    # Remove the matching keyring so the disabled repo leaves no trusted signing material behind.
    file { $package_node_key_name:
      ensure  => absent,
      path    => $key,
      notify  => Exec[$package_node_source_reload_exec],
      require => Package[$removal_packages],
    }
  }
}
