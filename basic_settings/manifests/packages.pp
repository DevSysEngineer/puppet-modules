# @summary Manages APT policy, unattended upgrades, package hygiene, and package audit rules.
#
# This class installs core package-management tooling, removes desktop/update helpers that are not wanted on the target
# server profile, manages APT, apt-listchanges, needrestart, and unattended-upgrades configuration, optionally removes
# snapd, wires apt timers into systemd monitoring, and adds audit rules for package-management commands.
# When monitoring is active, it registers APT and NCSC advisory checks.
#
# @example Manage default package policy
#   include basic_settings::packages
#
# @example Allow unattended reboots and block an extra package
#   class { 'basic_settings::packages':
#     unattended_upgrades_reboot               => true,
#     unattended_upgrades_block_packages_extra => ['example-app'],
#   }
#
# @param antivirus_package
#   Optional antivirus integration name used for package-specific needrestart exceptions.
#
# @param config_dir_enable
#   Purges and owns `/etc/apt/apt.conf.d` when `true`.
#
# @param ip_version
#   Selects whether generated APT settings should force IPv4-only behavior.
#
# @param listchanges_dir_enable
#   Purges and owns `/etc/apt/listchanges.conf.d` when `true`.
#
# @param mail_to
#   Recipient used by generated APT/listchanges settings. The default is `root`.
#
# @param needrestart_dir_enable
#   Purges and owns `/etc/needrestart/conf.d` when `true`.
#
# @param proxy_http
#   Optional HTTP proxy rendered into APT settings.
#
# @param proxy_https
#   Optional HTTPS proxy rendered into APT settings.
#
# @param server_fdqn
#   Fully qualified host name used in generated package-management settings.
#
# @param snap_enable
#   Installs snapd when `true`; purges snapd and related files when `false`.
#
# @param systemd_default_target
#   Optional default systemd target used by package-management templates.
#
# @param unattended_upgrades_block_packages
#   Optional replacement list of packages blocked from unattended upgrades.
#   `undef` uses the module default block list for service stacks.
#
# @param unattended_upgrades_block_packages_extra
#   Additional package patterns appended to the unattended-upgrades block list.
#
# @param unattended_upgrades_reboot
#   Controls whether unattended-upgrades may reboot the host automatically.
#
# @api public
class basic_settings::packages (
  Optional[String] $antivirus_package                        = undef,
  Boolean          $config_dir_enable                        = true,
  Enum['all', '4'] $ip_version                               = 'all',
  Boolean          $listchanges_dir_enable                   = true,
  String           $mail_to                                  = 'root',
  Boolean          $needrestart_dir_enable                   = true,
  Optional[String] $proxy_http                               = undef,
  Optional[String] $proxy_https                              = undef,
  String           $server_fdqn                              = $facts['networking']['fqdn'],
  Boolean          $snap_enable                              = false,
  Optional[String] $systemd_default_target                   = undef,
  Optional[Array]  $unattended_upgrades_block_packages       = undef,
  Array            $unattended_upgrades_block_packages_extra = [],
  Boolean          $unattended_upgrades_reboot               = false,
) {
  # Share the names used by related resources and their dependencies.
  $apt_name = 'apt'
  $apt_transport_https_package = 'apt-transport-https'
  $auditd_package = 'auditd'
  $ca_certificates_package = 'ca-certificates'
  $coreutils_package = 'coreutils'
  $curl_package = 'curl'
  $dash_package = 'dash'
  $debconf_name = 'debconf'
  $dpkg_name = 'dpkg'
  $eset = 'eset'
  $needrestart_name = 'needrestart'
  $audit_key = 'packages'
  $snapd_package = 'snapd'
  $systemd_package = 'systemd'
  $unattended_upgrades_name = 'unattended-upgrades'

  # Set some values
  $systemd_enable = defined(Package[$systemd_package])
  $monitoring_enable = defined(Class['basic_settings::monitoring'])

  # Get IP versions
  case $ip_version {
    '4': {
      # Force APT downloads over IPv4 on an IPv4-only host.
      $ip_force = '4'
    }
    default: {
      # Leave APT's IP-family selection unrestricted.
      $ip_force = undef
    }
  }

  # Try to get systemd default target
  if (defined(Class['basic_settings::systemd'])) {
    # Inherit the shared systemd target unless the caller supplied an explicit target.
    if ($systemd_default_target == undef) {
      # Place package maintenance under the central cluster target by default.
      $systemd_default_target_correct = "${basic_settings::systemd::cluster_id}-${basic_settings::systemd::default_target}"
    } else {
      # Preserve the explicitly supplied package-maintenance target.
      $systemd_default_target_correct = $systemd_default_target
    }
  } else {
    # Preserve the explicitly supplied package-maintenance target.
    $systemd_default_target_correct = $systemd_default_target
  }

  # Get correct list
  if ($unattended_upgrades_block_packages == undef) {
    # Exclude database servers and application runtimes from unattended upgrades by default.
    $unattended_upgrades_block_packages_correct = [
      'libmysql*',
      'mysql*',
      'nginx',
      'nodejs',
      'php*',
      'python*',
      'rabbitmq-server',
    ]
  } else {
    # Use the caller's unattended-upgrade exclusion list.
    $unattended_upgrades_block_packages_correct = $unattended_upgrades_block_packages
  }

  # Set unattended_upgrades
  $unattended_upgrades_block_packages_all = flatten($unattended_upgrades_block_packages_extra, $unattended_upgrades_block_packages_correct)
  $unattended_upgrades_reboot_str = bool2str($unattended_upgrades_reboot)

  # Install missing package-management tools before their dependent packages.
  stdlib::ensure_packages(
    [
      $apt_name,
      $coreutils_package,
      $dash_package,
      $dpkg_name,
      $curl_package,
      'gnupg',
    ],
    {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    },
  )

  # Repository helpers can already supply the HTTPS trust store.
  stdlib::ensure_packages($ca_certificates_package, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })
  Package[$apt_name] -> Package[$ca_certificates_package]

  # Install package
  package { [
      'apt-listchanges',
      $debconf_name,
      'debian-archive-keyring',
      'debian-keyring',
      'dirmngr',
      'libssl-dev',
      $needrestart_name,
      'ucf',
      $unattended_upgrades_name,
    ]:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Package[$apt_name],
  }

  # Install APT transport HTTPS package
  if (!defined(Package[$apt_transport_https_package])) {
    package { $apt_transport_https_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  }

  # Set default rules
  $default_rules = [
    '# Software manager',
    '-a always,exit -F arch=b32 -F path=/usr/bin/dpkg -F perm=x -F auid!=unset -F key=software_mgmt',
    '-a always,exit -F arch=b64 -F path=/usr/bin/dpkg -F perm=x -F auid!=unset -F key=software_mgmt',
    '-a always,exit -F arch=b32 -F path=/usr/bin/apt -F perm=x -F auid!=unset -F key=software_mgmt',
    '-a always,exit -F arch=b64 -F path=/usr/bin/apt -F perm=x -F auid!=unset -F key=software_mgmt',
    '-a always,exit -F arch=b32 -F path=/usr/bin/apt-get -F perm=x -F auid!=unset -F key=software_mgmt',
    '-a always,exit -F arch=b64 -F path=/usr/bin/apt-get -F perm=x -F auid!=unset -F key=software_mgmt',
  ]

  # Check if we need snap
  if ($snap_enable) {
    # Audit user execution of the Snap package-management commands.
    $snap_rules = [
      '-a always,exit -F arch=b32 -F path=/usr/bin/snap -F perm=x -F auid!=unset -F key=software_mgmt',
      '-a always,exit -F arch=b64 -F path=/usr/bin/snap -F perm=x -F auid!=unset -F key=software_mgmt',
      '-a always,exit -F arch=b32 -F path=/usr/bin/snapctl -F perm=x -F auid!=unset -F key=software_mgmt',
      '-a always,exit -F arch=b64 -F path=/usr/bin/snapctl -F perm=x -F auid!=unset -F key=software_mgmt',
    ]
    package { $snapd_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  } else {
    # Remove snap
    $snap_rules = []
    package { $snapd_package:
      ensure => purged,
    }

    # Remove unnecessary snapd and unminimize files
    file { [
        "/etc/${apt_name}/${apt_name}.conf.d/20snapd.conf",
        '/etc/xdg/autostart/snap-userd-autostart.desktop',
      ]:
        ensure  => absent,
        require => Package[$snapd_package],
    }
  }

  # Remove unnecessary packages
  package { [
      'command-not-found',
      'packagekit',
      'update-notifier-common',
    ]:
      ensure => purged,
  }

  # Do extra steps when Ubuntu
  if ($facts['os']['name'] == 'Ubuntu') {
    # Install extra packages when Ubuntu
    package { 'update-manager-core':
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }

    # Remove unnecessary snapd and unminimize files
    file { [
        '/usr/local/sbin/unminimize',
        '/etc/update-motd.d/60-unminimize',
      ]:
        ensure => absent,
    }

    # Remove man
    exec { "${audit_key}_man_remove":
      provider => shell,
      command  => '/usr/bin/rm /usr/bin/man',
      onlyif   => [
        'test -e /usr/bin/man',
        "test -e /etc/${dpkg_name}/${dpkg_name}.cfg.d/excludes",
      ],
      require  => Package[$coreutils_package, $dash_package],
    }

    # Create list of packages that is suspicious
    $suspicious_packages = ['/usr/bin/do-release-upgrade']

    # Setup audit rules
    if (defined(Package[$auditd_package])) {
      basic_settings::security::audit { $audit_key:
        rules                    => flatten($default_rules, $snap_rules),
        rule_suspicious_packages => $suspicious_packages,
      }
    }
  } else {
    # Create list of packages that is suspicious
    $suspicious_packages = []

    # Setup audit rules
    if (defined(Package[$auditd_package])) {
      basic_settings::security::audit { $audit_key:
        rules => flatten($default_rules, $snap_rules),
      }
    }
  }

  # Setup audit rules to exclude APT
  basic_settings::security::audit { "${apt_name}_exclude":
    rules => [
      '-a never,exit -F arch=b32 -F exe=/usr/bin/apt-config -F auid=unset',
      '-a never,exit -F arch=b64 -F exe=/usr/bin/apt-config -F auid=unset',
      "-a never,exit -F arch=b32 -F exe=/usr/lib/${apt_name}/${apt_name}-helper -F auid=unset",
      "-a never,exit -F arch=b64 -F exe=/usr/lib/${apt_name}/${apt_name}-helper -F auid=unset",
    ],
    order => 2,
  }

  # Setup APT config dir
  if ($config_dir_enable) {
    file { "/etc/${apt_name}/${apt_name}.conf.d":
      ensure  => directory,
      purge   => true,
      recurse => true,
      force   => true,
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
    }
  }

  # Create APT settings
  $apt_settings_file = "/etc/${apt_name}/${apt_name}.conf.d/99-settings.conf"
  file { $apt_settings_file:
    ensure  => file,
    content => template('basic_settings/packages/settings.conf'),
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    require => Package[$coreutils_package, $needrestart_name, $unattended_upgrades_name],
  }

  # Setup APT list changes dir
  if ($listchanges_dir_enable) {
    file { "/etc/${apt_name}/listchanges.conf.d":
      ensure  => directory,
      purge   => true,
      recurse => true,
      force   => true,
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
    }
  }

  # Create APT list changes settings
  file { "/etc/${apt_name}/listchanges.conf.d/99-settings.conf":
    ensure  => file,
    content => template('basic_settings/packages/listchanges.conf'),
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    require => Package[$unattended_upgrades_name],
  }

  # Setup needrestart dir
  if ($needrestart_dir_enable) {
    file { "/etc/${needrestart_name}/conf.d":
      ensure  => directory,
      purge   => true,
      recurse => true,
      force   => true,
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
    }
  }

  # Create needrestart config
  file { "/etc/${needrestart_name}/conf.d/99-settings.conf":
    ensure  => file,
    content => template('basic_settings/packages/needrestart.conf'),
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    require => Package[$needrestart_name],
  }

  # Setup virusscanner
  case $antivirus_package {
    $eset: {
      # Setup needrestart rules
      file { "/etc/${needrestart_name}/conf.d/${eset}_efs.conf":
        ensure  => file,
        owner   => 'root',
        group   => 'root',
        mode    => '0600',
        replace => false,
      }
    }
    default: {
      # Other selections do not install an antivirus integration.
    }
  }

  # Create service check
  if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
    # Reuse the package titles in installation and dependency declarations.
    $mawk_package = 'mawk'

    # Install the check tools, including systemd only for the selected inspection path.
    $monitoring_packages = concat(['findutils', 'grep', $mawk_package, 'sed'], $systemd_enable ? {
      true    => [$systemd_package],
      default => [],
    })
    stdlib::ensure_packages($monitoring_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Include the APT package managed by the package configuration.
    $monitoring_required_packages = concat(
      $monitoring_packages,
      [$apt_name, $coreutils_package, $dash_package],
    )

    # Register the check after its runtime packages.
    basic_settings::monitoring::custom { $apt_name:
      state         => true,
      template      => 'basic_settings/monitoring/check_apt',
      template_data => {
        'apt_settings_file' => $apt_settings_file,
        'systemd_enable'    => $systemd_enable,
      },
      friendly      => 'APT',
      interval      => 3600, # 1 hour
      require       => Package[$monitoring_required_packages],
    }

    # Keep NCSC collection and evaluation in one check with backend-managed private state.
    $ncsc_required_packages = [
      $apt_name,
      $ca_certificates_package,
      $coreutils_package,
      $curl_package,
      $dash_package,
      $dpkg_name,
      'jq',
      $mawk_package,
      'python3',
      'util-linux',
    ]
    stdlib::ensure_packages($ncsc_required_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Register the advisory check after all collection and parser prerequisites.
    basic_settings::monitoring::custom { 'ncsc_advisories':
      state    => true,
      template => 'basic_settings/monitoring/check_ncsc_advisories',
      friendly => 'NCSC advisories',
      interval => 600,
      timeout  => 300,
      require  => Package[$ncsc_required_packages],
    }
  }

  # Set debconf readline
  debconf { "${audit_key}_${debconf_name}_readline":
    package => $debconf_name,
    item    => "${debconf_name}/frontend",
    type    => 'select',
    value   => 'Readline',
  }

  # Check if we have systemd
  if ($systemd_enable) {
    # Use the service names consistently in configuration and resource references.
    $apt_daily = 'apt-daily'
    $apt_daily_upgrade = 'apt-daily-upgrade'

    # Keep APT automation enabled only when systemd owns these timers.
    service { ["${apt_daily}.timer", "${apt_daily_upgrade}.timer"]:
      ensure  => running,
      enable  => true,
      require => Package[$systemd_package],
    }

    # Use the shared reload for unit changes without containing it in this class.
    include basic_settings::systemd::reload

    # Create drop in for APT upgrade service
    basic_settings::systemd::drop_in { "${apt_name}_daily_upgrade_settings":
      target_unit => "${apt_daily_upgrade}.timer",
      timer       => {
        'OnCalendar'         => ['', '*-*-* 2:00'],
        'RandomizedDelaySec' => 30,
      },
    }

    # Attach APT failure notifications only when monitoring integration is available.
    if ($monitoring_enable) {
      # Build the related settings from their shared names.
      $notify_failed = 'notify-failed'

      # Create drop in for APT service
      basic_settings::systemd::drop_in { "${apt_name}_daily_notify_failed":
        target_unit => "${apt_daily}.service",
        unit        => {
          'OnFailure' => "${notify_failed}@%i.service",
        },
      }

      # Create drop in for APT upgrade service
      basic_settings::systemd::drop_in { "${apt_name}_daily_upgrade_notify_failed":
        target_unit => "${apt_daily_upgrade}.service",
        unit        => {
          'OnFailure' => "${notify_failed}@%i.service",
        },
      }
    }
  }

  # Check if logrotate package exists
  if (defined(Package['logrotate'])) {
    # Share the names used by related resources and their dependencies.
    $alternatives_name = 'alternatives'
    $rotation_frequency = 'monthly'

    basic_settings::io::logrotate { $alternatives_name:
      path           => "/var/log/${alternatives_name}.log",
      frequency      => $rotation_frequency,
      compress_delay => true,
    }

    # Rotate APT transaction and terminal history together.
    basic_settings::io::logrotate { $apt_name:
      path      => "/var/log/${apt_name}/term.log\n/var/log/${apt_name}/history.log",
      frequency => $rotation_frequency,
    }

    # Delay dpkg log compression so recent package diagnostics remain directly readable.
    basic_settings::io::logrotate { $dpkg_name:
      path           => "/var/log/${dpkg_name}.log",
      frequency      => $rotation_frequency,
      compress_delay => true,
    }

    # Keep automatic upgrade, dpkg and shutdown logs on the same monthly rotation.
    basic_settings::io::logrotate { $unattended_upgrades_name:
      path      => "/var/log/${unattended_upgrades_name}/${unattended_upgrades_name}.log\n/var/log/${unattended_upgrades_name}/${unattended_upgrades_name}-${dpkg_name}.log\n/var/log/${unattended_upgrades_name}/${unattended_upgrades_name}-shutdown.log", # lint:ignore:140chars
      frequency => $rotation_frequency,
    }
  }
}
