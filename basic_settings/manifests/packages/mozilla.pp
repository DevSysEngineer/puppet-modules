# @summary Manages the Mozilla APT repository for Debian or Ubuntu.
#
# This private helper writes or removes the Mozilla package source and signing key. Ubuntu uses the Mozilla Team PPA;
# other supported systems use `packages.mozilla.org`. It is called by `basic_settings` after platform support has been
# calculated.
# Requires Exec['basic_settings_source_reload'] to refresh APT after removing an alternative source file.
#
# @example Internal use from basic_settings
#   class { 'basic_settings::packages::mozilla':
#     deb_version => 'list',
#     enable      => true,
#     os_name     => 'bookworm',
#     os_parent   => 'debian',
#   }
#
# @param deb_version
#   APT source format to manage: `list` or `822`. The alternative format is always removed, including when disabled.
#
# @param enable
#   Creates the repository and imports its key when `true`; removes both when `false`.
#
# @param os_name
#   Distribution codename used in the repository suite.
#
# @param os_parent
#   Distribution family used to select the correct repository URL.
#
# @api private
class basic_settings::packages::mozilla (
  Enum['list', '822'] $deb_version,
  Boolean             $enable,
  String              $os_name,
  String              $os_parent,
) {
  # Share the names used by related resources and their dependencies.
  $apt_name = 'apt'
  $source_reload_exec = 'basic_settings_source_reload'
  $package_mozilla_source_exec = 'package_mozilla_source'

  # Provide the shell and source-list tools on both installation and removal paths.
  $source_packages = [$apt_name, 'coreutils', 'dash']
  stdlib::ensure_packages($source_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Check if we need newer format for APT
  if ($deb_version == '822') {
    # Use the .sources filename for a deb822 repository definition.
    $file = "/etc/${apt_name}/sources.list.d/mozilla.sources"
    $alternative = "/etc/${apt_name}/sources.list.d/mozilla.list"
  } else {
    # Use the .list filename for a one-line APT repository definition.
    $file = "/etc/${apt_name}/sources.list.d/mozilla.list"
    $alternative = "/etc/${apt_name}/sources.list.d/mozilla.sources"
  }

  # Remove the unused source format on both lifecycle paths before any source exec refreshes APT.
  file { $alternative:
    ensure  => absent,
    require => Package[$source_packages],
    before  => Exec[$package_mozilla_source_exec],
    notify  => Exec[$source_reload_exec],
  }

  # Even cleanup without a source exec change must refresh APT after source handling has finished.
  Exec[$package_mozilla_source_exec] -> Exec[$source_reload_exec]

  # Set keyrings file
  $key = '/usr/share/keyrings/mozilla.gpg'

  # Escape repository paths before using them in exec commands and guards.
  $file_shell = stdlib::shell_escape($file)
  $key_shell = stdlib::shell_escape($key)

  # Check if enabled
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

    # Use the same command in the related settings.
    $ubuntu = 'ubuntu'

    # Get variables
    case $os_parent {
      $ubuntu: {
        # Use the Mozilla team's Ubuntu PPA for this distribution path.
        $url = "https://ppa.launchpadcontent.net/mozillateam/ppa/${ubuntu}"
      }
      default: {
        # Use Mozilla's own APT repository for this distribution path.
        $url = "https://packages.mozilla.org/${apt_name}"
      }
    }

    # Get source
    if ($deb_version == '822') {
      # Render the selected repository and signing key in deb822 format.
      $source  = "Types: deb\\nURIs: ${url}\\nSuites: ${os_name}\\nComponents: main\\nSigned-By:${key}\\n"
    } else {
      # Render the selected repository and signing key in one-line APT format.
      $source = "deb [signed-by=${key}] ${url} ${os_name} main\\n"
    }

    # Escape generated repo content as literal newline sequences before the shell writes it.
    $source_shell = stdlib::shell_escape("# Managed by puppet\\n${source}")

    # Add mozilla repo
    case $os_parent {
      $ubuntu: {
        exec { $package_mozilla_source_exec:
          provider => shell,
          command  => "/usr/bin/printf %b ${source_shell} > ${file_shell}; /usr/bin/curl -fsSL 'https://keyserver.${ubuntu}.com/pks/lookup?op=get&search=0x738BEB9321D1AAEC13EA9391AEBDF4819BE21867' | gpg --dearmor | tee ${key_shell} >/dev/null; chmod 644 ${key_shell}; /usr/bin/apt-get update", # lint:ignore:140chars
          unless   => "test -e ${file_shell} && printf %b ${source_shell} | /usr/bin/cmp -s - ${file_shell}",
          require  => Package[$repository_required_packages],
        }
      }
      default: {
        exec { $package_mozilla_source_exec:
          provider => shell,
          command  => "/usr/bin/printf %b ${source_shell} > ${file_shell}; /usr/bin/curl -fsSL https://packages.mozilla.org/${apt_name}/repo-signing-key.gpg | gpg --dearmor | tee ${key_shell} >/dev/null; chmod 644 ${key_shell}; /usr/bin/apt-get update", # lint:ignore:140chars
          unless   => "test -e ${file_shell} && printf %b ${source_shell} | /usr/bin/cmp -s - ${file_shell}",
          require  => Package[$repository_required_packages],
        }
      }
    }
  } else {
    # Remove sury php repo
    exec { $package_mozilla_source_exec:
      provider => shell,
      command  => "/usr/bin/rm ${file_shell} && /usr/bin/apt-get update",
      onlyif   => "test -e ${file_shell}",
      require  => Package[$source_packages],
    }

    # Remove sury key
    file { 'package_mozilla_key':
      ensure => absent,
      path   => $key,
    }
  }
}
