# @summary Manages the MongoDB upstream APT repository and server package.
#
# This private helper writes or removes the MongoDB package source and signing key, and installs or purges
# `mongodb-org-server` with the repository state. It is called by `basic_settings` after OS support has been calculated.
# Requires Exec['basic_settings_source_reload'] to refresh APT after removing an alternative source file.
#
# @example Internal use from basic_settings
#   class { 'basic_settings::packages::mongodb':
#     deb_version => 'list',
#     enable      => true,
#     os_name     => 'bookworm',
#     os_parent   => 'debian',
#     version     => 8.0,
#   }
#
# @param deb_version
#   APT source format to manage: `list` or `822`. The alternative format is always removed, including when disabled.
#
# @param enable
#   Creates the repository, imports its key, and installs the server package when `true`; removes them when `false`.
#
# @param os_name
#   Distribution codename used in the repository suite.
#
# @param os_parent
#   Distribution family used in the repository URL.
#
# @param version
#   MongoDB major version used in the repository path. The default is 8.0.
#
# @api private
class basic_settings::packages::mongodb (
  Enum['list', '822'] $deb_version,
  Boolean             $enable,
  String              $os_name,
  String              $os_parent,
  Float               $version     = 8.0,
) {
  # Share the names used by related resources and their dependencies.
  $apt_name = 'apt'
  $source_reload_exec = 'basic_settings_source_reload'
  $org_server_package = 'mongodb-org-server'
  $package_mongodb_source_exec = 'package_mongodb_source'

  # Provide the shell and source-list tools on both installation and removal paths.
  $source_packages = [$apt_name, 'coreutils', 'dash']
  stdlib::ensure_packages($source_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Check if we need newer format for APT
  if ($deb_version == '822') {
    # Use the .sources filename for a deb822 repository definition.
    $file = "/etc/${apt_name}/sources.list.d/mongodb.sources"
    $alternative = "/etc/${apt_name}/sources.list.d/mongodb.list"
  } else {
    # Use the .list filename for a one-line APT repository definition.
    $file = "/etc/${apt_name}/sources.list.d/mongodb.list"
    $alternative = "/etc/${apt_name}/sources.list.d/mongodb.sources"
  }

  # Remove the unused source format on both lifecycle paths before any source exec refreshes APT.
  file { $alternative:
    ensure  => absent,
    require => Package[$source_packages],
    before  => Exec[$package_mongodb_source_exec],
    notify  => Exec[$source_reload_exec],
  }

  # Even cleanup without a source exec change must refresh APT after source handling has finished.
  Exec[$package_mongodb_source_exec] -> Exec[$source_reload_exec]

  # Set keyrings file
  $key = '/usr/share/keyrings/mongodb.gpg'

  # Escape repository paths before using them in exec commands and guards.
  $file_shell = stdlib::shell_escape($file)
  $key_shell = stdlib::shell_escape($key)

  # Install the MongoDB repository when enabled and remove its managed source otherwise.
  if ($enable) {
    # Install the download and signing tools only while this repository is enabled.
    $repository_packages = [
      'apt-transport-https',
      'ca-certificates',
      'curl',
      'diffutils',
      'gnupg',
    ]
    stdlib::ensure_packages($repository_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })
    $repository_required_packages = concat($source_packages, $repository_packages)

    # Build the related settings from their shared names.
    $org = 'mongodb-org'

    # Get source
    if ($deb_version == '822') {
      # Render the selected repository and signing key in deb822 format.
      $source  = "Types: deb\\nURIs: https://repo.mongodb.org/${apt_name}/${os_parent}\\nSuites: ${os_name}/${org}/${version}\\nComponents: main\\nSigned-By:${key}\\n" # lint:ignore:140chars
    } else {
      # Render the selected repository and signing key in one-line APT format.
      $source = "deb [signed-by=${key}] https://repo.mongodb.org/${apt_name}/${os_parent} ${os_name}/${org}/${version} main\\n"
    }

    # Escape generated repo content as literal newline sequences and key URL before the shell writes or fetches them.
    $source_shell = stdlib::shell_escape("# Managed by puppet\\n${source}")
    $key_url_shell = stdlib::shell_escape("https://pgp.mongodb.com/server-${version}.asc")

    # Install mongodb repo
    exec { $package_mongodb_source_exec:
      provider => shell,
      command  => "/usr/bin/printf %b ${source_shell} > ${file_shell}; /usr/bin/curl -fsSL ${key_url_shell} | gpg --dearmor | tee ${key_shell} >/dev/null; chmod 644 ${key_shell}; /usr/bin/apt-get update", # lint:ignore:140chars
      unless   => "test -e ${file_shell} && printf %b ${source_shell} | /usr/bin/cmp -s - ${file_shell}",
      require  => Package[$repository_required_packages],
    }

    # Install mongodb-org-server package
    package { $org_server_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Exec[$package_mongodb_source_exec],
    }
  } else {
    # Remove mongodb-org-server package
    package { $org_server_package:
      ensure => purged,
    }

    # Preserve package removal before cleaning either repository format.
    Package[$org_server_package] -> File[$alternative]

    # Wait for server removal as well as the source-list tools.
    $removal_packages = concat($source_packages, [$org_server_package])

    # Remove mongodb repo
    exec { $package_mongodb_source_exec:
      provider => shell,
      command  => "/usr/bin/rm ${file_shell} && /usr/bin/apt-get update",
      onlyif   => "test -e ${file_shell}",
      require  => Package[$removal_packages],
    }

    # Remove Gitlab key
    file { 'package_mongodb_key':
      ensure => absent,
      path   => $key,
    }
  }
}
