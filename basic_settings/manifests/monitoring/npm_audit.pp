# @summary Registers an npm audit monitoring check for a Node.js working directory.
#
# This defined type adds an OpenITCOCKPIT custom check that runs the shared `check_npm_audit` plugin for one application
# directory. It is usually created automatically by `basic_settings::systemd::service` when a service starts a Node.js
# process from a known working directory.
#
# @example Monitor a Node.js application directory
#   basic_settings::monitoring::npm_audit { 'frontend':
#     dir => '/opt/frontend',
#   }
#
# @param dir
#   Application directory passed to the npm audit check.
#
# @param ensure
#   Controls whether the check registration is present or absent.
#
# @param friendly
#   Human-readable check name. `undef` uses a capitalized resource title.
#
# @param package
#   Monitoring package override. `undef` inherits `basic_settings::monitoring` when that class is declared.
#
# @param timeout
#   OpenITCOCKPIT execution timeout in seconds for this npm audit check. Allow time for the audit and its output;
#   this does not change the check interval.
#
# @api public
define basic_settings::monitoring::npm_audit (
  String                    $dir,
  Enum['present', 'absent'] $ensure   = present,
  Optional[String]          $friendly = undef,
  Optional[String]          $package  = undef,
  Integer[1]                $timeout  = 30,
) {
  # Get friendly name
  if ($friendly == undef) {
    # Derive a readable monitoring label from the resource title.
    $friendly_correct = capitalize($name)
  } else {
    # Use the caller's monitoring label.
    $friendly_correct = $friendly
  }

  # Try to get package
  if (defined(Class['basic_settings::monitoring'])) {
    # Inherit the central monitoring backend unless this registration selects one.
    if ($package == undef) {
      # Inherit the monitoring backend selected by the central monitoring class.
      $package_correct = $basic_settings::monitoring::package
    } else {
      # Use the explicitly selected monitoring backend.
      $package_correct = $package
    }
    $sudoers_dir_enable = $basic_settings::monitoring::sudoers_dir_enable
  } else {
    # Disable backend registration and sudoers integration without monitoring configuration.
    $package_correct = 'none'
    $sudoers_dir_enable = false
  }

  # Get sudoers prefix
  if ($sudoers_dir_enable) {
    # Use unprefixed fragments in the managed sudoers directory.
    $sudoers_prefix = ''
  } else {
    # Use the fallback sudoers prefix when no managed sudoers directory is available.
    $sudoers_prefix = 'z'
  }

  # Share the names used by related resources and their dependencies.
  $monitoring_npm_audit = 'monitoring_npm_audit'

  # Check if sudo package is not defined
  $sudo_package = 'sudo'
  if (!defined(Package[$sudo_package])) {
    package { $sudo_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  }

  # Do thing based on package
  case $package_correct {
    'openitcockpit': {
      # Use the same target in the related settings.
      $npm_audit = 'npm_audit'
      $openitcockpit_agent = 'openitcockpit-agent'

      # Resolve the registration name and check whether the shared executable is already managed.
      $script_name = "check_${name}_${npm_audit}"
      $script_path = "/etc/${openitcockpit_agent}/plugins/check_${npm_audit}"
      $script_exists = defined(File[$script_path])

      # Keep the monitoring executable outside the control of unprivileged users.
      $uid = 'root'
      $gid = 'root'

      # Create fragment for plugin
      if ($ensure == present) {
        concat::fragment { "${monitoring_npm_audit}_${name}":
          target  => "/etc/${openitcockpit_agent}/customchecks.ini",
          content => "\n[${script_name}] # ${friendly_correct}\ncommand = ${script_path} -d ${dir} -n ${name}\ninterval = 300\ntimeout = ${timeout}\nenabled = true\n", # lint:ignore:140chars
          order   => '10',
          require => File[$script_path],
        }
      }
    }
    default: {
      # Leave executable and ownership settings unset for an unsupported monitoring backend.
      $script_path = undef
      $script_exists = true
      $uid = undef
      $gid = undef
    }
  }

  # Check if script path is not defined
  if (!$script_exists) {
    # NodeSource bundles npm; the distribution supplies it in a separate package.
    if (defined(Class['basic_settings::packages::node']) and $basic_settings::packages::node::enable) {
      # Reuse the explicit NodeSource installation contract.
      $npm_package_correct = 'nodejs'
    } else {
      # A standalone check uses the distribution's npm package.
      $npm_package_correct = 'npm'
    }

    # Install the shared check's interpreter, parsers and npm provider.
    $monitoring_packages = ['dash', 'jq', 'mawk', 'sed', $npm_package_correct]
    stdlib::ensure_packages($monitoring_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Preserve the shared executable when an individual registration is retired.
    file { $script_path:
      ensure  => file,
      content => template('basic_settings/monitoring/check_npm_audit'),
      owner   => $uid,
      group   => $gid,
      mode    => '0700',
      require => Package[$monitoring_packages],
    }

    # Create sudo
    if ($uid != 'root') {
      # Normalize the resource title into a valid sudo command-alias identifier.
      $sudo_cmnd = regsubst("${monitoring_npm_audit}_${name}", '[^A-Za-z0-9]', '_', 'G').upcase
      file { "/etc/sudoers.d/${sudoers_prefix}25-${monitoring_npm_audit}_${name}":
        ensure  => file,
        owner   => 'root',
        group   => $gid,
        mode    => '0440',
        content => "# Managed by puppet\nCmnd_Alias ${sudo_cmnd} = ${script_path} * \nDefaults!${sudo_cmnd} !mail_always\n${uid} ALL=(root) NOPASSWD: ${sudo_cmnd}\n", # lint:ignore:140chars
        require => Package[$sudo_package],
      }
    }
  }
}
