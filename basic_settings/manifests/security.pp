# @summary Manages auditd, AppArmor, AIDE defaults, and security monitoring hooks.
#
# This class installs and enables auditd and AppArmor, writes auditd and AIDE configuration files, registers baseline
# audit rules, creates the `auditmail` systemd service and timer, and adds monitoring checks when the shared monitoring
# class is active. Antivirus integrations can add audit exclusions and monitoring plugins.
#
# @example Enable the default security baseline
#   include basic_settings::security
#
# @param antivirus_package
#   Optional antivirus integration name. Supported values add package-specific audit exclusions and monitoring checks.
#
# @param mail_to
#   Recipient used by security notification templates. The default is `root`.
#
# @param server_fdqn
#   Fully qualified host name used by generated security notification content.
#
# @api public
class basic_settings::security (
  Optional[String] $antivirus_package = undef,
  String           $mail_to           = 'root',
  String           $server_fdqn       = $facts['networking']['fqdn'],
) {
  # Share the names used by related resources and their dependencies.
  $apparmor_name = 'apparmor'
  $audit_name = 'audit'
  $auditd_name = 'auditd'
  $auditmail_name = 'auditmail'
  $eset = 'eset'
  $systemd_name = 'systemd'

  # Set some values
  $systemd_enable = defined(Package[$systemd_name])
  $monitoring_enable = defined(Class['basic_settings::monitoring'])

  # Escape notification values for generated shell templates.
  $mail_to_shell = stdlib::shell_escape($mail_to)
  $audit_mail_from_shell = stdlib::shell_escape("${audit_name}@${server_fdqn}")
  $server_fdqn_shell = stdlib::shell_escape($server_fdqn)

  # Check if auditd package is not defined
  if (!defined(Package[$auditd_name])) {
    package { $auditd_name:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  }

  # Install default security packages
  package { ['aide-common', $apparmor_name, 'pwgen']:
    ensure          => installed,
    install_options => ['--no-install-recommends', '--no-install-suggests'],
  }

  # Enable apparmor service
  service { $apparmor_name:
    ensure  => true,
    enable  => true,
    require => Package[$apparmor_name],
  }

  # Enable auditd service
  if (!defined(Service[$auditd_name])) {
    service { $auditd_name:
      ensure  => true,
      enable  => true,
      require => Package[$auditd_name],
    }
  }

  # Setup monitoring
  if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
    # Audit and ESET share these shell tools; systemd applies only to the selected inspection path.
    $monitoring_packages = concat(['coreutils', 'dash', 'grep', 'mawk', 'procps', 'sed'], $systemd_enable ? {
      true    => [$systemd_name],
      default => [],
    })
    stdlib::ensure_packages($monitoring_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Include auditd alongside the shared shell tools for the audit check.
    $audit_required_packages = concat(
      $monitoring_packages,
      [$auditd_name],
    )

    # Register the check after its runtime packages.
    basic_settings::monitoring::custom { $audit_name:
      check    => template('basic_settings/monitoring/check_audit'),
      timeout  => 300,
      interval => 600,
      require  => Package[$audit_required_packages],
    }
  }

  # Setup virusscanner
  case $antivirus_package {
    $eset: {
      # Share the names used by related resources and their dependencies.
      $antivirus_name = 'antivirus'

      # Setup audit rules
      basic_settings::security::audit { $antivirus_name:
        rules => [
          "-a never,exit -F exe=/opt/${eset}/efs/lib/odfeeder",
          "-a never,exit -F exe=/opt/${eset}/efs/lib/schedd",
          "-a never,exit -F exe=/opt/${eset}/efs/lib/utild",
        ],
        order => 2,
      }

      # Setup monitoring
      if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
        # Register the check after its runtime packages.
        basic_settings::monitoring::custom { $antivirus_name:
          friendly => 'ESET Server Security',
          check    => template('basic_settings/monitoring/check_eset'),
          timeout  => 60,
          require  => Package[$monitoring_packages],
        }
      }
    }
    default: {
      # Other selections do not configure an antivirus integration.
    }
  }

  # Create service check
  if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
    basic_settings::monitoring::service { $apparmor_name: }
  }

  # Create auditd config file */
  file { "/etc/${audit_name}/${auditd_name}.conf":
    ensure  => file,
    content => template('basic_settings/security/auditd.conf'),
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    notify  => Service[$auditd_name],
  }

  # Create rules dir
  if (!defined(File["/etc/${audit_name}/rules.d"])) {
    file { "/etc/${audit_name}/rules.d":
      ensure  => directory,
      owner   => 'root',
      group   => 'root',
      recurse => true,
      force   => true,
      purge   => true,
      mode    => '0600',
    }
  }

  # Create default audit rule file */
  file { "/etc/${audit_name}/rules.d/${audit_name}.rules":
    ensure  => file,
    content => template('basic_settings/security/audit.rules'),
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    notify  => Service[$auditd_name],
    require => File["/etc/${audit_name}/rules.d"],
  }

  # Create systemd exclude rules
  if (defined(Package['systemd-cron'])) {
    basic_settings::security::audit { "${systemd_name}_exclude":
      rules   => [
        '-a never,exit -F arch=b32 -F exe=/usr/bin/systemd-tmpfiles -F auid=unset',
        '-a never,exit -F arch=b64 -F exe=/usr/bin/systemd-tmpfiles -F auid=unset',
      ],
      order   => 2,
      require => File["/etc/${audit_name}/rules.d"],
    }
  }

  # Create main audit rule file */
  file { "/etc/${audit_name}/rules.d/10-main.rules":
    ensure  => file,
    content => template('basic_settings/security/main.rules'),
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    notify  => Service[$auditd_name],
    require => File["/etc/${audit_name}/rules.d"],
  }

  # Create default audit file */
  file { "/usr/local/sbin/${auditmail_name}":
    ensure  => file,
    content => template('basic_settings/security/auditmail'),
    owner   => 'root',
    group   => 'root',
    mode    => '0700', # Only root
    notify  => Service[$auditd_name],
  }

  # Check if systemd and message class exists
  if ($systemd_enable) {
    # Use the shared reload for unit changes without containing it in this class.
    include basic_settings::systemd::reload

    # Create unit
    if ($monitoring_enable) {
      # Route unit failures through the configured monitoring notification service.
      $unit = {
        'OnFailure' => 'notify-failed@%i.service',
      }

      # Create drop in for apparmor service
      basic_settings::systemd::drop_in { "${apparmor_name}_notify_failed":
        target_unit => "${apparmor_name}.service",
        unit        => $unit,
        require     => Package[$apparmor_name],
      }
    } else {
      # Leave unit failure hooks empty when monitoring is unavailable.
      $unit = {}
    }

    # Create drop in for auditd service
    basic_settings::systemd::drop_in { "${auditd_name}_settings":
      target_unit => "${auditd_name}.service",
      unit        => $unit,
      service     => {
        'PrivateTmp'  => 'true',
        'ProtectHome' => 'false', # Important for monitoring home dirs
        'UMask'       => '0027', # auditd.conf uses log_group=adm, so keep audit logs group-readable.
      },
      require     => Package[$auditd_name],
    }

    # Create systemd service
    basic_settings::systemd::service { $auditmail_name:
      description => 'Audit mail service',
      unit        => $unit,
      service     => {
        'ExecStart'               => "/usr/local/sbin/${auditmail_name}",
        'LockPersonality'         => 'true',
        'MemoryDenyWriteExecute'  => 'true',
        'Nice'                    => '-20', # Important process
        'NoNewPrivileges'         => 'true',
        'PrivateDevices'          => 'true',
        'PrivateTmp'              => 'true',
        'ProtectClock'            => 'true',
        'ProtectHome'             => 'true',
        'ProtectHostname'         => 'true',
        'ProtectControlGroups'    => 'true',
        'ProtectKernelLogs'       => 'true',
        'ProtectKernelModules'    => 'true',
        'ProtectKernelTunables'   => 'true',
        'ProtectSystem'           => 'full',
        'RestrictSUIDSGID'        => 'true',
        'SystemCallArchitectures' => 'native',
        'Type'                    => 'oneshot',
        'UMask'                   => '0077',
        'User'                    => 'root',
      },
      enable      => false,
    }

    # Create systemd timer
    basic_settings::systemd::timer { $auditmail_name:
      description => 'Audit mail timer',
      state       => 'running',
      timer       => {
        'OnCalendar' => '*-*-* 0:30',
      },
    }

    # Create default aide file */
    file { '/etc/default/aide':
      ensure  => file,
      content => template('basic_settings/security/aide'),
      owner   => 'root',
      group   => 'root',
      mode    => '0700', # Only root
    }
  }
}
