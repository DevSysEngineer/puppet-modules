# @summary Writes a sudoers.d rule with repository-standard ownership and mode.
#
# This defined type installs sudo when needed and writes a single sudoers snippet under `/etc/sudoers.d`. It is used by
# service modules that need controlled command delegation while keeping sudoers files root-owned and mode `0440`.
#
# @example Allow a command for a service account
#   basic_settings::login::sudo { 'example':
#     rule => 'example ALL=(root) NOPASSWD: /usr/local/sbin/example',
#   }
#
# @param rule
#   Complete sudoers rule content written below the managed-file header.
#
# @param order
#   Numeric ordering prefix used in the filename. The default is 25.
#
# @api public
define basic_settings::login::sudo (
  String  $rule,
  Integer $order = 25,
) {
  # Reuse the package titles in installation and dependency declarations.
  $package = 'sudo'

  # Check if login class is not defined
  if (!defined(Class['basic_settings::login'])) {
    # Set values
    $prefix = $basic_settings::login::sudoers_prefix

    # Install sudo package
    package { $package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  } else {
    # Use the fallback sudoers prefix when no managed sudoers directory is available.
    $prefix = 'z'
  }

  # Create config file
  file { "/etc/sudoers.d/${prefix}${order}-${name}":
    ensure  => file,
    mode    => '0440',
    owner   => 'root',
    group   => 'root',
    content => "# Managed by puppet\n${rule}\n",
    require => Package[$package],
  }
}
