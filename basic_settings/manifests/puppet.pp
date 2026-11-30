# @summary Manages Puppet agent/server package behavior, systemd integration, cleanup timers, and audit rules.
#
# This class disables vendor service enablement, configures Puppet agent and optional Puppet Server/OpenVox Server paths
# for distro or remote packages, installs cleanup services and timers for filebucket and server reports, adds monitoring
# where available, and audits Puppet SSL and code directories. Server mode changes service ordering and creates
# Puppet-owned directories. Agent mode manages the complete puppet.conf from a template when conf_enable
# is true, containing [main] certname and server_list, and [agent] environment. Other existing settings are replaced.
# Disabling this management or enabling server mode preserves the file, including its metadata.
# No agent package is installed and no service restart is requested by this configuration management.
# Remote paths are selected only when basic_settings::packages::voxpupuli has already been declared with enable => true;
# otherwise distribution paths are used. Declare the repository class first; resource ordering alone is insufficient.
# Distro servers use puppetserver, except Debian 11 and Ubuntu 22.04 which retain puppet-master.
# This class does not validate server availability or platform/major compatibility before selecting a package.
# Source changes do not migrate an existing CA or server data. No agent package is managed by this class.
# Standalone JVM server callers must provide /usr/bin/java with a package-compatible runtime before installation;
# basic_settings manages this centrally (Java 17 on older routes, Java 21 on newer routes and upstream 9).
# The additional server check requires a local CA and the store report processor, and runs as the monitoring agent's
# root identity. monitoring_custom manages private state under /etc/openitcockpit-agent/state/puppet_server without
# changing report cleanup.
# External CAs and the legacy puppet-master package report UNKNOWN. The check reads server-section Puppet settings
# using this class's confdir and server vardir; keep JRuby path overrides consistent with these managed paths.
#
# @example Manage only the Puppet agent integration
#   include basic_settings::puppet
#
# @example Enable a Puppet Server with a smaller JVM heap
#   class { 'basic_settings::puppet':
#     jvm_memory    => '1gb',
#     server_enable => true,
#   }
#
# @param conf_enable
#   Manages the complete agent puppet.conf from a template by default, only when server_enable is false.
#   Active management replaces other settings. False declares no configuration resources and leaves content,
#   metadata and previously managed values untouched.
#   This switch does not stop the agent service; existing independent class behavior remains active.
#
# @param environment
#   Requested Puppet agent environment, written explicitly in [agent] only when agent configuration is managed.
#   Independent of the compiling Puppet environment; basic_settings passes its existing environment setting.
#
# @param jvm_memory
#   JVM heap size rendered for Puppet Server/OpenVox Server. Valid values are `512mb`, `1gb`, and `2gb`.
#
# @param monitoring_server_cert_critical_days
#   Optional certificate renewal critical threshold in days, for CA, server and active agents.
#   `undef` omits the override and uses the check's default; must not exceed its effective warning threshold.
#
# @param monitoring_server_cert_warning_days
#   Optional certificate renewal warning threshold in days, for CA, server and active agents.
#   `undef` omits the override and uses the check's default.
#
# @param monitoring_server_crl_warning_seconds
#   Optional warning window before CRL nextUpdate, in seconds; zero disables advance warning, not expiry detection.
#   `undef` uses the check's independent CRL default, not the certificate thresholds.
#
# @param monitoring_server_output_limit
#   Optional total output budget in bytes, at least 2000, including perfdata and the final interpretation.
#   `undef` leaves the executable default. Omitted details are counted explicitly.
#
# @param monitoring_server_stale_seconds
#   Optional report age threshold in seconds. Only strictly older reports cause WARNING, never CRITICAL for age alone.
#   `undef` leaves the check default. New certificates use a separate fixed 24-hour first-report grace based on
#   notBefore.
#
# @param puppetserver_names
#   Non-empty list of non-empty server names, joined with commas in [main] server_list in the supplied order.
#   Optional ports are preserved.
#   Undef is not an opt-out; use conf_enable. Parameter types also apply when management is disabled.
#
# @param server_enable
#   Installs and configures the selected Puppet server package when `true`.
#   `false` manages only agent-side behavior; true always excludes puppet.conf management.
#   Switching to true retains previously managed agent settings.
#
# @param server_fdqn
#   Agent certificate name written as [main] certname. Defaults to the networking FQDN fact.
#   Must match the enrolled certificate; basic_settings passes its existing host name setting.
#
# @api public
class basic_settings::puppet (
  Boolean                     $conf_enable                           = true,
  String                      $environment                           = 'production',
  Enum['512mb', '1gb', '2gb'] $jvm_memory                            = '2gb',
  Optional[Integer[0]]        $monitoring_server_cert_critical_days  = undef,
  Optional[Integer[0]]        $monitoring_server_cert_warning_days   = undef,
  Optional[Integer[0]]        $monitoring_server_crl_warning_seconds = undef,
  Optional[Integer[2000]]     $monitoring_server_output_limit        = undef,
  Optional[Integer[1]]        $monitoring_server_stale_seconds       = undef,
  Array[String[1], 1]         $puppetserver_names                    = ['puppet'],
  Boolean                     $server_enable                         = false,
  String                      $server_fdqn                           = $facts['networking']['fqdn'],
) {
  # Set some values
  $parent_class_declared = defined(Class['basic_settings'])

  # Share the names used by related resources and their dependencies.
  $auditd_package = 'auditd'
  $cloud_init_package = 'cloud-init'
  $modern_server_route = 'modern'
  $notify_failed = 'notify-failed'
  $oneshot_service_type = 'oneshot'
  $general_audit = 'puppet_general'
  $agent_name = 'puppet'
  $puppetserver_name = 'puppetserver'
  $remote = 'remote'
  $systemd_package = 'systemd'

  $systemd_enable = defined(Package[$systemd_package])

  # Set monitoring variables
  $monitoring_enable = defined(Class['basic_settings::monitoring'])
  if ($monitoring_enable) {
    # Inherit the monitoring backend and attach its unit-failure notification hook.
    $monitoring_package = $basic_settings::monitoring::package
    $unit_failure = {
      'OnFailure' => "${notify_failed}@%i.service",
    }
  } else {
    # Disable monitoring registration and failure hooks without a monitoring class.
    $monitoring_package = 'none'
    $unit_failure = {}
  }

  # Share auxiliary packages between bundled and distribution agent layouts.
  $agent_auxiliary_packages = ['augeas-tools', 'facter']

  # Select remote paths only when the previously declared Vox Pupuli repository is enabled.
  $repo = (defined(Class['basic_settings::packages::voxpupuli']) and $basic_settings::packages::voxpupuli::enable) ? {
    true    => $remote,
    default => 'distro',
  }

  # Retain only known legacy distro layouts; other distributions use the JVM server layout.
  $distro_server_route = "${facts['os']['name']}-${facts['os']['release']['major']}" ? {
    /^(Debian-11|Ubuntu-22\.04)$/ => 'legacy',
    default                    => $modern_server_route,
  }

  # Configure agent paths and auxiliary packages independently of the optional server.
  case $repo {
    $remote: {
      # Use the upstream agent layout, including its bundled Ruby and cache.
      $agent_bin_dir = '/opt/puppetlabs/bin'
      $agent_etc_dir = "/etc/puppetlabs/${agent_name}"
      $ruby_bin = "/opt/puppetlabs/${agent_name}/bin/ruby"
      $cache_dir = "/opt/puppetlabs/${agent_name}/cache"

      # The upstream agent bundles these tools.
      package { $agent_auxiliary_packages:
        ensure => purged,
      }
    }
    default: {
      # Debian's OpenVox agent retains these distribution paths, including on Forky.
      $agent_bin_dir = '/usr/bin'
      $agent_etc_dir = "/etc/${agent_name}"
      $ruby_bin = '/usr/bin/ruby'
      $cache_dir = ($server_enable and $distro_server_route == $modern_server_route) ? {
        true    => "/var/cache/${puppetserver_name}",
        default => "/var/cache/${agent_name}",
      }

      # Distribution agents use the separately packaged tools.
      package { $agent_auxiliary_packages:
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
      }
    }
  }

  # Manage the complete agent configuration only when explicitly allowed by the node role and switch.
  if (!$server_enable and $conf_enable) {
    # The root-run agent owns its private configuration directory.
    file { $agent_etc_dir:
      ensure => directory,
      mode   => '0700',
      owner  => 'root',
      group  => 'root',
    }

    # Replace the complete agent configuration with its certificate name, servers and environment.
    file { "${agent_etc_dir}/${agent_name}.conf":
      ensure  => file,
      mode    => '0600',
      owner   => 'root',
      group   => 'root',
      content => template('basic_settings/puppet/agent.conf'),
      require => File[$agent_etc_dir],
    }
  }

  # Remove unnecessary packages
  package { [$cloud_init_package, 'tasksel']:
    ensure => purged,
  }

  # Remove unnecessary files
  file { '/boot/firmware/user-data':
    ensure  => absent,
    require => Package[$cloud_init_package],
  }

  # Disable service
  service { $agent_name:
    ensure => undef,
    enable => false,
  }

  # Create drop in for services target
  if ($parent_class_declared) {
    basic_settings::systemd::drop_in { "${agent_name}_dependency":
      target_unit => "${basic_settings::cluster_id}-system.target",
      unit        => {
        'Wants'   => "${agent_name}.service",
      },
      require     => Basic_settings::Systemd::Target["${basic_settings::cluster_id}-system"],
    }
  }

  # Check if monitoring is enabled
  if ($monitoring_enable) {
    # Set unit
    $unit = {
      'OnFailure' => "${notify_failed}@%i.service",
    }

    # Create service check
    if ($monitoring_package != 'none') {
      # Install the check tools, including systemd only for the selected inspection path.
      $monitoring_packages = concat(['coreutils', 'dash', 'mawk', 'procps', 'sed'], $systemd_enable ? {
        true    => [$systemd_package],
        default => [],
      })
      stdlib::ensure_packages($monitoring_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Register the check after its runtime packages.
      basic_settings::monitoring::custom { "${agent_name}_agent":
        check    => template('basic_settings/monitoring/puppet/check_agent'),
        friendly => 'Puppet Agent',
        timeout  => 60,
        interval => 600,
        require  => Package[$monitoring_packages],
      }
    }
  } else {
    # Leave unit failure hooks empty when monitoring is unavailable.
    $unit = {}
  }

  # Apply Puppet service settings only when systemd is managed.
  if ($systemd_enable) {
    # Create drop in for puppet service
    basic_settings::systemd::drop_in { "${agent_name}_settings":
      target_unit => "${agent_name}.service",
      unit        => $unit,
      service     => {
        'Nice'        => 19,
        'LimitNOFILE' => 10000,
      },
    }

    # Share the names used by related resources and their dependencies.
    $clean_filebucket_name = 'puppet-clean-filebucket'

    # Create systemd puppet clean bucket service
    basic_settings::systemd::service { $clean_filebucket_name:
      description => "Clean ${agent_name} filebucket service",
      service     => {
        'ExecStart'               => "/usr/bin/find ${cache_dir}/clientbucket/ -type f -mtime +14 -atime +14 -delete", # lint:ignore:140chars Last dir separator (/) very important
        'LockPersonality'         => 'true',
        'MemoryDenyWriteExecute'  => 'true',
        'Nice'                    => '19',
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
        'Type'                    => $oneshot_service_type,
        'UMask'                   => '0077',
        'User'                    => 'root',
      },
      unit        => $unit,
    }

    # Schedule filebucket cleanup through the shared timer infrastructure when available.
    if ($parent_class_declared) {
      # Create systemd puppet server clean reports timer
      basic_settings::systemd::timer { $clean_filebucket_name:
        description        => "Clean ${agent_name} filebucket timer",
        monitoring_enable  => $monitoring_enable,
        monitoring_package => $monitoring_package,
        timer              => {
          'OnCalendar' => '*-*-* 10:00',
        },
      }

      # Create drop in for services target
      basic_settings::systemd::drop_in { "${agent_name}_clean_filebucket_dependency":
        target_unit => "${basic_settings::cluster_id}-helpers.target",
        unit        => {
          'BindsTo'   => "${clean_filebucket_name}.timer",
        },
        require     => Basic_settings::Systemd::Target["${basic_settings::cluster_id}-helpers"],
      }
    } else {
      # Create systemd puppet server clean reports timer
      basic_settings::systemd::timer { $clean_filebucket_name:
        description        => "Clean ${agent_name} filebucket timer",
        monitoring_enable  => $monitoring_enable,
        monitoring_package => $monitoring_package,
        state              => 'running',
        timer              => {
          'OnCalendar' => '*-*-* 10:00',
        },
      }
    }
  }

  # Exclude Puppet's own SSL-directory writes only when auditd is managed.
  if (defined(Package[$auditd_package])) {
    basic_settings::security::audit { "${agent_name}_exclude":
      rules => [
        "-a never,exit -F arch=b32 -S all -F dir=${agent_etc_dir}/ssl -F perm=wa -F exe=${ruby_bin}",
        "-a never,exit -F arch=b64 -S all -F dir=${agent_etc_dir}/ssl -F perm=wa -F exe=${ruby_bin}",
      ],
      order => 2,
    }
  }

  # Do only the next steps when we are puppet server
  if ($server_enable) {
    # Share the names used by related resources and their dependencies.
    $source_reload_exec = 'basic_settings_source_reload'
    $openvox_server_package = 'openvox-server'
    $master_package = 'puppet-master'

    # Keep each packaged server layout concrete, including module-specific reports and temporary data.
    case $repo {
      $remote: {
        # Both upstream majors retain Puppet service and directory names.
        $server_package = $openvox_server_package
        $server_service = $puppetserver_name
        $server_jvm = true
        $server_app_dir = "/opt/puppetlabs/server/apps/${puppetserver_name}"
        $server_etc_dir = "/etc/puppetlabs/${puppetserver_name}"
        $server_var_dir = "/opt/puppetlabs/server/data/${puppetserver_name}"
        $server_code_dir = '/etc/puppetlabs/code'
        $server_report_dir = "/var/log/puppetlabs/${puppetserver_name}/reports"
        $server_var_extra = "/var/lib/puppetlabs/${puppetserver_name}"
        $server_parent_dirs = ['/var/lib/puppetlabs']
        $server_bootstrap_config = "${server_etc_dir}/services.d/,${server_app_dir}/config/services.d/"
      }
      default: {
        # Modern distro packages separate the application from mutable server state.
        if ($distro_server_route == $modern_server_route) {
          # Debian and Ubuntu JVM packages share this layout.
          $server_package = $puppetserver_name
          $server_service = $puppetserver_name
          $server_jvm = true
          $server_app_dir = "/usr/share/${puppetserver_name}"
          $server_etc_dir = "/etc/${agent_name}/${puppetserver_name}"
          $server_var_dir = "/var/lib/${puppetserver_name}"
          $server_code_dir = "/etc/${agent_name}/code"
          $server_bootstrap_config = "/etc/${agent_name}/${puppetserver_name}/services.d"
          $server_report_dir = "/var/log/${puppetserver_name}/reports"
          $server_var_extra = "/var/lib/${puppetserver_name}"
        } else {
          # Retain the Ruby master layout without inventing JVM application or bootstrap paths.
          $server_package = $master_package
          $server_service = $master_package
          $server_jvm = false
          $server_var_dir = "/var/lib/${agent_name}"
          $server_code_dir = "/etc/${agent_name}/code"
          $server_report_dir = "/var/log/${agent_name}/reports"
          $server_var_extra = "/var/lib/${agent_name}"
        }
        $server_parent_dirs = []
      }
    }

    # Report links and cleanup share these module-managed private directories.
    $require_dirs = concat($server_parent_dirs, [
      $server_report_dir,
      $server_var_extra,
      "${server_var_extra}/temp",
    ])

    # Install package
    package { $server_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }

    # An active upstream source must be installed before APT can resolve the server package.
    if ($repo == $remote) {
      Class['basic_settings::packages::voxpupuli'] -> Package[$server_package]
    }

    # Root-managed source cleanup and refresh must also finish before server installation.
    if (defined(Exec[$source_reload_exec])) {
      Exec[$source_reload_exec] -> Package[$server_package]
    }

    # Remove other package
    case $server_package {
      $openvox_server_package: {
        package { [$master_package, $puppetserver_name]:
          ensure  => purged,
          require => Package[$server_package],
        }
      }
      $puppetserver_name: {
        package { [$openvox_server_package, $master_package]:
          ensure  => purged,
          require => Package[$server_package],
        }
      }
      $master_package: {
        package { [$openvox_server_package, $puppetserver_name]:
          ensure  => purged,
          require => Package[$server_package],
        }
      }
      default: {
        # Other server packages have no known conflicting package set to remove.
      }
    }

    # Disable service
    service { $server_service:
      ensure  => undef,
      enable  => false,
      require => Package[$server_package],
    }

    # Create drop in for services target
    if ($parent_class_declared) {
      basic_settings::systemd::drop_in { "${server_service}_dependency":
        target_unit => "${basic_settings::cluster_id}-system.target",
        unit        => {
          'Wants'   => "${server_service}.service",
        },
        require     => Basic_settings::Systemd::Target["${basic_settings::cluster_id}-system"],
      }
    }

    # Create service check
    if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
      basic_settings::monitoring::service { $puppetserver_name:
        services => [$server_service],
      }
    }

    # Create puppet dirs
    file { $require_dirs:
      ensure  => directory,
      mode    => '0700',
      owner   => $agent_name,
      group   => $agent_name,
      require => Package[$server_package],
    }

    # Create symlink
    file { "${agent_name}_reports_symlink":
      ensure  => 'link',
      owner   => 'root',
      group   => 'root',
      path    => "${server_var_dir}/reports",
      target  => $server_report_dir,
      force   => true,
      require => File[$server_report_dir],
    }

    # Check if we have systemd
    if (defined(Package[$systemd_package])) {
      # Only JVM servers consume this environment; legacy puppet-master has no bootstrap configuration.
      if ($server_jvm) {
        file { "/etc/default/${puppetserver_name}":
          ensure  => file,
          mode    => '0600',
          owner   => $agent_name,
          group   => $agent_name,
          content => template('basic_settings/puppet/environment'),
          require => Package[$server_package],
          notify  => Service[$server_service],
        }
      }

      # Create drop in for puppet x service
      basic_settings::systemd::drop_in { "${server_service}_settings":
        target_unit => "${server_service}.service",
        unit        => {
          'OnFailure' => "${notify_failed}@%i.service",
        },
        service     => {
          'Nice'  => '-8',
          'UMask' => '0077',
        },
      }

      # Create systemd puppet x clean reports service
      basic_settings::systemd::service { "${server_service}-clean-reports":
        description => "Clean ${server_service} reports service",
        service     => {
          'ExecStart'               => "/usr/bin/find ${server_var_dir}/reports/ -type f -name '*.yaml' -ctime +1 -delete", # lint:ignore:140chars Last dir separator (/) very important
          'LockPersonality'         => 'true',
          'MemoryDenyWriteExecute'  => 'true',
          'Nice'                    => '19',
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
          'Type'                    => $oneshot_service_type,
          'UMask'                   => '0077',
          'User'                    => $agent_name,
        },
        unit        => $unit,
      }

      # Schedule server report cleanup through the shared timer infrastructure when available.
      if ($parent_class_declared) {
        # Create systemd puppet x clean reports timer
        basic_settings::systemd::timer { "${server_service}-clean-reports":
          description        => "Clean ${server_service} reports timer",
          monitoring_enable  => $monitoring_enable,
          monitoring_package => $monitoring_package,
          timer              => {
            'OnCalendar' => '*-*-* 10:00',
          },
        }

        # Create drop in for services target
        basic_settings::systemd::drop_in { "${server_service}_clean_reports_dependency":
          target_unit => "${basic_settings::cluster_id}-helpers.target",
          unit        => {
            'BindsTo'   => "${server_service}-clean-reports.timer",
          },
          require     => Basic_settings::Systemd::Target["${basic_settings::cluster_id}-helpers"],
        }
      } else {
        # Create systemd puppet x clean reports timer
        basic_settings::systemd::timer { "${server_service}-clean-reports":
          description        => "Clean ${server_service} reports timer",
          monitoring_enable  => $monitoring_enable,
          monitoring_package => $monitoring_package,
          state              => 'running',
          timer              => {
            'OnCalendar' => '*-*-* 10:00',
          },
        }
      }

      # Create drop in for puppet service
      basic_settings::systemd::drop_in { "${agent_name}_${server_service}_dependency":
        target_unit => "${agent_name}.service",
        unit        => {
          'After'   => "${server_service}.service",
          'BindsTo' => "${server_service}.service",
        },
      }
    }

    # Register the local CA/report inspection after server setup; the existing agent and service checks remain active.
    if ($monitoring_enable and $monitoring_package != 'none') {
      # Add only the tools not already guaranteed by the agent check and server installation.
      $server_monitoring_extra_packages = ['findutils', 'openssl', 'util-linux']
      $server_monitoring_packages = concat($monitoring_packages, $server_monitoring_extra_packages, [$server_package])
      stdlib::ensure_packages($server_monitoring_extra_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Pass server-owned paths and only explicit monitoring overrides as individual shell arguments.
      $server_monitoring_options = {
        '-p' => "${agent_bin_dir}/${agent_name}",
        '-d' => $agent_etc_dir,
        '-v' => $server_var_dir,
        '-s' => "${server_service}.service",
        '-k' => $server_package,
        '-a' => $monitoring_server_stale_seconds,
        '-w' => $monitoring_server_cert_warning_days,
        '-c' => $monitoring_server_cert_critical_days,
        '-r' => $monitoring_server_crl_warning_seconds,
        '-l' => $monitoring_server_output_limit,
      }
      $server_monitoring_arguments = $server_monitoring_options.filter |$option, $value| {
        $value != undef
      }.map |$option, $value| {
        # Escape each value once for the agent's command shell.
        $value_shell = stdlib::shell_escape(String($value))
        "${option} ${value_shell}"
      }.join(' ')

      # Render the existing systemd inspector into one standalone executable; no runtime helper or API is required.
      basic_settings::monitoring::custom { "${agent_name}_server":
        state    => true,
        template => 'basic_settings/monitoring/puppet/check_server',
        cmd      => $server_monitoring_arguments,
        friendly => 'Puppet Server, CA and reports',
        interval => 600,
        timeout  => 90,
        require  => Package[$server_monitoring_packages],
      }
    }

    # Setup audit rules
    if (defined(Package[$auditd_package])) {
      basic_settings::security::audit { $general_audit:
        rules => [
          "-a always,exit -F arch=b32 -F dir=${agent_etc_dir}/ssl -F perm=wa -F key=${agent_name}_ssl",
          "-a always,exit -F arch=b64 -F dir=${agent_etc_dir}/ssl -F perm=wa -F key=${agent_name}_ssl",
          "-a always,exit -F arch=b32 -F dir=${server_code_dir} -F perm=r -F auid!=unset -F key=${agent_name}_code",
          "-a always,exit -F arch=b64 -F dir=${server_code_dir} -F perm=r -F auid!=unset -F key=${agent_name}_code",
          "-a always,exit -F arch=b32 -F dir=${server_code_dir} -F perm=wa -F key=${agent_name}_code",
          "-a always,exit -F arch=b64 -F dir=${server_code_dir} -F perm=wa -F key=${agent_name}_code",
        ],
      }
    }
  } elsif (defined(Package[$auditd_package])) {
    basic_settings::security::audit { $general_audit:
      rules => [
        "-a always,exit -F arch=b32 -F dir=${agent_etc_dir}/ssl -F perm=wa -F key=${agent_name}_ssl",
        "-a always,exit -F arch=b64 -F dir=${agent_etc_dir}/ssl -F perm=wa -F key=${agent_name}_ssl",
      ],
    }
  }
}
