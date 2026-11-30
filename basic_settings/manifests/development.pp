# @summary Installs development tooling and audit coverage for compiler use.
#
# This class installs the small development toolchain used by the repository, optionally pins a GCC version, removes
# unrelated LXD bootstrap tooling, and registers audit rules for compilers and build tools when auditd is available.
# Changing the GCC version can purge other GCC packages that this class knows how to replace.
#
# @example Install the default development tools
#   include basic_settings::development
#
# @example Install a specific GCC version
#   class { 'basic_settings::development':
#     gcc_version => 14,
#   }
#
# @param gcc_version
#   Optional GCC major version to install alongside the generic `gcc` package.
#   `undef` installs only the default GCC package. Supported cleanup logic exists for the versions explicitly handled in
#   the manifest.
#
# @param install_options
#   Additional APT options; an empty array adds no caller options. Mandatory no-recommends and no-suggests flags are
#   appended without deduplication so they remain effective.
#
# @api public
class basic_settings::development (
  Optional[Integer] $gcc_version     = undef,
  Array             $install_options = [],
) {
  # Remove unnecessary packages
  package { 'lxd-installer':
    ensure => purged,
  }

  # Install default development packages
  package { ['build-essential', 'python-is-python3', 'nano', 'ruby']:
    ensure          => installed,
    install_options => ['--no-install-recommends', '--no-install-suggests'],
  }

  # Share Python with the NCSC check while also installing it for standalone development.
  stdlib::ensure_packages('python3', {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Set default rules
  $default_rules = [
    '/usr/bin/gcc',
    '/usr/bin/git',
    '/usr/bin/gmake',
    '/usr/bin/make',
  ]

  # Reuse the package titles in installation and dependency declarations.
  $gcc_package = 'gcc'

  # Install a selected GCC version and retire known alternatives, or use the distribution default.
  if ($gcc_version != undef) {
    # Install gcc packages
    package { [$gcc_package, "gcc-${gcc_version}"]:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }

    # Reuse the package titles in installation and dependency declarations.
    $gcc_10_package = 'gcc-10'
    $gcc_12_package = 'gcc-12'
    $gcc_14_package = 'gcc-14'

    # Remove other gcc packages
    case $gcc_version {
      16: {
        package { [$gcc_14_package, $gcc_12_package, $gcc_10_package]:
          ensure => purged,
        }
      }
      14: {
        package { [$gcc_12_package, $gcc_10_package]:
          ensure => purged,
        }
      }
      12: {
        package { [$gcc_14_package, $gcc_10_package]:
          ensure => purged,
        }
      }
      default: {
        # Other GCC versions have no known obsolete package set to remove.
      }
    }

    # Create list of packages that is suspicious
    $suspicious_packages = flatten($default_rules, ["/usr/bin/gcc-${gcc_version}"])
  } else {
    # Install gcc packages
    package { $gcc_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }

    # Create list of packages that is suspicious
    $suspicious_packages = $default_rules
  }

  # Install packages
  # Keep policy flags last even when caller options contain duplicate or conflicting flags.
  package { 'git':
    ensure          => installed,
    install_options => concat($install_options, ['--no-install-recommends', '--no-install-suggests']),
  }

  # Setup audit rules
  if (defined(Package['auditd'])) {
    basic_settings::security::audit { 'development':
      rule_suspicious_packages => $suspicious_packages,
    }
  }
}
