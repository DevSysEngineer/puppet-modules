# @summary Registers monitoring for one or more systemd services.
#
# This defined type installs the shared systemd-service check when needed and creates OpenITCOCKPIT custom-check
# fragments for the requested service units.
# It is used by service modules so monitoring output stays consistent across the repository.
#
# @example Monitor one service
#   basic_settings::monitoring::service { 'nginx': }
#
# @example Monitor several services under one friendly name
#   basic_settings::monitoring::service { 'network':
#     services => ['systemd-networkd', 'systemd-resolved'],
#   }
#
# @param active_days
#   Optional active-day expression passed to the check script.
#
# @param active_windows
#   Optional active-window expression passed to the check script.
#
# @param ensure
#   Controls whether the check registration is present or absent.
#
# @param friendly
#   Human-readable check name. `undef` uses a capitalized resource title.
#
# @param log_window
#   Journal lookback in seconds for each selected service. `undef` keeps the check script default. Running services
#   remain limited to their latest activation; other states use the latest state change when it is more recent.
#   The window affects both displayed context and failure/warning matching, not the output line limit. Larger windows
#   can retain alarms longer and require more journal processing within the unchanged agent timeout.
#
# @param package
#   Monitoring package override. `undef` inherits `basic_settings::monitoring` when that class is declared.
#
# @param services
#   Optional list of systemd service names. `undef` monitors the resource title.
#
# @param timeout
#   OpenITCOCKPIT execution timeout in seconds for each service check. Set this separately from `log_window`;
#   it does not change the check interval or the monitored service's runtime limits.
#
# @api public
define basic_settings::monitoring::service (
  Optional[String]          $active_days    = undef,
  Optional[String]          $active_windows = undef,
  Enum['present', 'absent'] $ensure         = present,
  Optional[String]          $friendly       = undef,
  Optional[Integer[1]]      $log_window     = undef,
  Optional[String]          $package        = undef,
  Optional[Array]           $services       = undef,
  Integer[1]                $timeout        = 10,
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

  # Reuse the package titles in installation and dependency declarations.
  $openitcockpit = 'openitcockpit'
  $sudo_package = 'sudo'
  $systemd_name = 'systemd'

  # Check if sudo package is not defined
  if (!defined(Package[$sudo_package])) {
    package { $sudo_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  }

  # Do thing based on package
  case $package_correct {
    $openitcockpit: {
      # Check whether the shared service executable is already managed.
      $script_path = "/etc/${openitcockpit}-agent/plugins/check_${systemd_name}_service"
      $script_exists = defined(File[$script_path])

      # Keep the monitoring executable outside the control of unprivileged users.
      $uid = 'root'
      $gid = 'root'

      # Check services
      if ($services != undef) {
        # Monitor the explicitly selected services.
        $services_correct = $services

        # Treat a single explicitly selected service as the check's parent service.
        $parent_force = length($services) == 1
      } else {
        # Use the resource title as the default service without forcing a parent check.
        $services_correct = $name
        $parent_force = false
      }

      # Create monitoring service parts
      basic_settings::monitoring::service::part { $services_correct:
        ensure         => $ensure,
        package        => $openitcockpit,
        parent_force   => $parent_force,
        parent_name    => $name,
        script_path    => $script_path,
        friendly       => $friendly_correct,
        log_window     => $log_window,
        timeout        => $timeout,
        active_windows => $active_windows,
        active_days    => $active_days,
        require        => File[$script_path],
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
    # Install the tools used by the shared systemd check.
    $monitoring_packages = ['coreutils', 'dash', 'grep', 'mawk', 'sed', $systemd_name]

    stdlib::ensure_packages($monitoring_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Preserve the shared executable when an individual registration is retired.
    file { $script_path:
      ensure  => file,
      content => template('basic_settings/monitoring/check_systemd_service'),
      owner   => $uid,
      group   => $gid,
      mode    => '0700',
      require => Package[$monitoring_packages],
    }

    # Create sudo
    if ($uid != 'root') {
      # Use the same file titles when declaring and referencing managed files.
      $monitoring_service = 'monitoring_service'

      # Normalize the resource title into a valid sudo command-alias identifier.
      $sudo_cmnd = regsubst("${monitoring_service}_${name}", '[^A-Za-z0-9]', '_', 'G').upcase
      file { "/etc/sudoers.d/${sudoers_prefix}25-${monitoring_service}_${name}":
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
