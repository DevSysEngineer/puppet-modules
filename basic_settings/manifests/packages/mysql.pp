# @summary Manages the MySQL upstream APT repository, key, and pinning policy.
#
# This private helper writes or removes the MySQL package source, repository key, and APT preference file. It supports
# MySQL version-specific key selection and is called by `basic_settings` after OS support has been calculated.
# Requires Exec['basic_settings_source_reload'] to refresh APT after removing an alternative source file.
#
# @example Internal use from basic_settings
#   class { 'basic_settings::packages::mysql':
#     deb_version => 'list',
#     enable      => true,
#     os_name     => 'bookworm',
#     os_parent   => 'debian',
#     version     => 8.4,
#   }
#
# @param deb_version
#   APT source format to manage: `list` or `822`. The alternative format is always removed, including when disabled.
#
# @param enable
#   Creates the repository, key, and preference file when `true`; removes them when `false`.
#
# @param os_name
#   Distribution codename used in the repository suite.
#
# @param os_parent
#   Distribution family used in the repository URL.
#
# @param version
#   MySQL version used in repository component and key selection. The default is 8.0.
#   Enabled repositories accept 8.0, 8.4 and 9.7, or the historical mapping through 5.7.
#   Other series fail compilation. Disabled cleanup ignores the unused version.
#
# @api private
class basic_settings::packages::mysql (
  Enum['list', '822'] $deb_version,
  Boolean             $enable,
  String              $os_name,
  String              $os_parent,
  Float               $version     = 8.0,
) {
  # Share the names used by related resources and their dependencies.
  $apt_name = 'apt'
  $source_reload_exec = 'basic_settings_source_reload'
  $package_mysql_key_filename_file_title = 'package_mysql_key_filename'
  $package_mysql_preference_exec = 'package_mysql_preference'
  $package_mysql_source_exec = 'package_mysql_source'

  # Provide the shell and source-list tools on both installation and removal paths.
  $source_packages = [$apt_name, 'coreutils', 'dash']
  stdlib::ensure_packages($source_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Check if we need newer format for APT
  if ($deb_version == '822') {
    # Use the .sources filename for a deb822 repository definition.
    $source_file = "/etc/${apt_name}/sources.list.d/mysql.sources"
    $alternative = "/etc/${apt_name}/sources.list.d/mysql.list"
  } else {
    # Use the .list filename for a one-line APT repository definition.
    $source_file = "/etc/${apt_name}/sources.list.d/mysql.list"
    $alternative = "/etc/${apt_name}/sources.list.d/mysql.sources"
  }

  # Keep every source-related exec behind alternative-format cleanup.
  $source_execs = [$package_mysql_preference_exec, $package_mysql_source_exec]

  # Remove the unused source format on both lifecycle paths before any source exec refreshes APT.
  file { $alternative:
    ensure  => absent,
    require => Package[$source_packages],
    before  => Exec[$source_execs],
    notify  => Exec[$source_reload_exec],
  }

  # Even cleanup without a source exec change must refresh APT after source handling has finished.
  Exec[$source_execs] -> Exec[$source_reload_exec]
  $file_preference = "/etc/${apt_name}/preferences.d/90-mysql"

  # Set keyrings file
  $key_file = '/usr/share/keyrings/mysql.gpg'

  # Escape repository paths before using them in exec commands and guards.
  $source_file_shell = stdlib::shell_escape($source_file)
  $file_preference_shell = stdlib::shell_escape($file_preference)
  $key_file_shell = stdlib::shell_escape($key_file)
  $key_rebuild = "cat /usr/share/keyrings/mysql.key | gpg --dearmor | tee ${key_file_shell} >/dev/null; chmod 644 ${key_file_shell}; /usr/bin/apt-get update" # lint:ignore:140chars

  # Install the MySQL repository when enabled and remove its managed source otherwise.
  if ($enable) {
    # Install the HTTPS transport and signing tools only while this repository is enabled.
    $repository_packages = [
      'apt-transport-https',
      'ca-certificates',
      'diffutils',
      'gnupg',
    ]
    stdlib::ensure_packages($repository_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })
    $repository_required_packages = concat($source_packages, $repository_packages)

    # Build the related settings from their shared names.
    $version_8_key = 'mysql-8.key'

    # Get source name
    case $version {
      8.0: {
        # Pair the MySQL 8 signing key with the 8.0 repository component.
        $key_filename = $version_8_key
        $version_correct = $version
      }
      8.4: {
        # Pair the MySQL 8 signing key with the 8.4 LTS repository component.
        $key_filename = $version_8_key
        $version_correct = "${version}-lts"
      }
      9.7: {
        # Pair the MySQL 9 signing key with the 9.7 LTS repository component.
        $key_filename = 'mysql-9.key'
        $version_correct = "${version}-lts"
      }
      default: {
        # Retain the historical mapping without guessing components for newer unreviewed series.
        $key_filename = 'mysql-7.key'
        $version_correct = $version <= 5.7 ? {
          true    => $version,
          default => undef,
        }
      }
    }

    # Only reviewed modern components and the historical mapping may create an active source.
    if ($version_correct != undef) {
      # Get source
      if ($deb_version == '822') {
        # Render the selected repository and signing key in deb822 format.
        $source_content  = "Types: deb\\nURIs: https://repo.mysql.com/${apt_name}/${os_parent}\\nSuites: ${os_name}\\nComponents: mysql-${version_correct}\\nSigned-By:${key_file}\\n" # lint:ignore:140chars
      } else {
        # Render the selected repository and signing key in one-line APT format.
        $source_content = "deb [signed-by=${key_file}] https://repo.mysql.com/${apt_name}/${os_parent} ${os_name} mysql-${version_correct}\\n"
      }

      # Escape generated repo and preference content as literal newline sequences before the shell writes it.
      $source_content_shell = stdlib::shell_escape("# Managed by puppet\\n${source_content}")
      $preference_content_shell = stdlib::shell_escape("# Managed by puppet\\nPackage: mysql*\\nPin: origin repo.mysql.com\\nPin-Priority: 990\\n") # lint:ignore:140chars

      # Use the same exec titles in refresh and ordering relationships.
      $package_mysql_key_build_exec = 'package_mysql_key_build'

      # Rebuild key
      exec { $package_mysql_key_build_exec:
        provider    => shell,
        command     => $key_rebuild,
        onlyif      => "test -e ${key_file_shell}",
        refreshonly => true,
        require     => [
          File[$alternative],
          Package[$repository_required_packages],
        ],
        before      => Exec[$source_reload_exec],
      }

      # Create MySQL key
      file { $package_mysql_key_filename_file_title:
        ensure => file,
        path   => '/usr/share/keyrings/mysql.key',
        source => "puppet:///modules/basic_settings/mysql/${key_filename}",
        owner  => 'root',
        group  => 'root',
        mode   => '0600',
        notify => Exec[$package_mysql_key_build_exec],
      }

      # Set source
      exec { $package_mysql_source_exec:
        provider => shell,
        command  => "/usr/bin/printf %b ${source_content_shell} > ${source_file_shell}; ${key_rebuild}",
        unless   => "test -e ${source_file_shell} && printf %b ${source_content_shell} | /usr/bin/cmp -s - ${source_file_shell}", # lint:ignore:140chars
        require  => [
          Package[$repository_required_packages],
          File[$package_mysql_key_filename_file_title],
        ],
      }

      # Set preference
      exec { $package_mysql_preference_exec:
        provider => shell,
        command  => "/usr/bin/printf %b ${preference_content_shell} > ${file_preference_shell}; chmod 644 ${file_preference_shell}; /usr/bin/apt-get update", # lint:ignore:140chars
        unless   => "test -e ${file_preference_shell} && printf %b ${preference_content_shell} | /usr/bin/cmp -s - ${file_preference_shell}", # lint:ignore:140chars
        require  => Exec[$package_mysql_source_exec],
      }
    } else {
      fail("basic_settings::packages::mysql version ${version} is unsupported; choose 8.0, 8.4 or 9.7")
    }
  } else {
    # Remove mysql repo
    exec { $package_mysql_source_exec:
      provider => shell,
      command  => "/usr/bin/rm ${source_file_shell} && /usr/bin/apt-get update",
      onlyif   => "test -e ${source_file_shell}",
      require  => Package[$source_packages],
    }

    # Remove mysql preference
    exec { $package_mysql_preference_exec:
      provider => shell,
      command  => "/usr/bin/rm ${file_preference_shell} && /usr/bin/apt-get update",
      onlyif   => "test -e ${file_preference_shell}",
      require  => Package[$source_packages],
    }

    # Remove MySQL key
    file { $package_mysql_key_filename_file_title:
      ensure => absent,
      path   => '/usr/share/keyrings/mysql.key',
    }

    # Remove the active repository key as well as the obsolete key filename.
    file { 'package_mysql_key':
      ensure => absent,
      path   => $key_file,
    }
  }
}
