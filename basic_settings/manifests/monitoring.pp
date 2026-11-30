# @summary Prepares shared monitoring plumbing and failure notifications.
#
# This class installs mail tooling for systemd failure notifications, writes the shared monitoring notification helper,
# and, when requested, prepares the OpenITCOCKPIT agent custom-check directory and `customchecks.ini`. Other modules use
# this class as the central source for monitoring package selection, notification mail, and sudoers-directory policy.
# The selected package determines state_dir: the OpenITCOCKPIT agent state directory or /var/cache by default.
#
# @example Enable OpenITCOCKPIT custom checks without installing the agent package
#   class { 'basic_settings::monitoring':
#     package => 'openitcockpit',
#   }
#
# @param mail_package
#   Mail transport service installed and enabled for failure notifications. The default is `postfix`.
#
# @param mail_to
#   Default recipient address for the shared monitoring notification helper and systemd failure notification mail. The
#   default is `root`.
#
# @param package
#   Monitoring integration to configure. `none` retires active Puppet-owned custom checks without deleting plugins;
#   `openitcockpit` writes their configuration. Keep this class declared during retirement; an active systemd agent is
#   restarted to discard cached checks.
#
# @param package_install
#   Installs and wires the `openitcockpit-agent` package when `true` and `package` is `openitcockpit`.
#
# @param server_fdqn
#   Fully qualified host name used in notification subjects. The default comes from Facter.
#
# @param sudoers_dir_enable
#   Mirrors the login sudoers.d ownership policy so generated monitoring sudoers snippets are named consistently with
#   the rest of the host.
#
# @api public
class basic_settings::monitoring (
  String                        $mail_package       = 'postfix',
  String                        $mail_to            = 'root',
  Enum['none', 'openitcockpit'] $package            = 'none',
  Boolean                       $package_install    = false,
  String                        $server_fdqn        = $facts['networking']['fqdn'],
  Boolean                       $sudoers_dir_enable = false,
) {
  # Share the names used by related resources and their dependencies.
  $dash_package = 'dash'
  $grep_package = 'grep'
  $mail_name = 'mail'
  $mailutils_package = 'mailutils'
  $notify_failed = 'notify-failed'
  $openitcockpit = 'openitcockpit'
  $openitcockpit_agent_name = 'openitcockpit-agent'
  $systemd_name = 'systemd'

  # Set some default values
  $systemd_enable = defined(Package[$systemd_name])
  $notify_path = '/usr/local/lib/puppet/monitoring-notify'

  # Escape notification values for the generated helper and systemd shell command.
  $mail_to_shell = stdlib::shell_escape($mail_to)
  $notify_path_shell = stdlib::shell_escape($notify_path)
  $mail_from_shell = stdlib::shell_escape("monitoring@${server_fdqn}")
  $systemd_mail_from_shell = stdlib::shell_escape("${systemd_name}@${server_fdqn}")

  # Pass the systemd instance as $0 so bash can quote it without systemd parsing shell escape sequences.
  $notify_failed_script = join([
    'LC_CTYPE=C systemctl status --full "$0" |',
    "${notify_path_shell} -t ${mail_to_shell}",
    "-r ${systemd_mail_from_shell} \"Service \$0 failed on ${server_fdqn}\"",
  ], ' ')

  # Install package
  package { [$mail_package, $mailutils_package]:
    ensure          => installed,
    install_options => ['--no-install-recommends', '--no-install-suggests'],
  }

  # Create script dir
  if (!defined(File['/usr/local/lib/puppet'])) {
    file { '/usr/local/lib/puppet':
      ensure => directory,
      owner  => 'root',
      group  => 'root',
      mode   => '0755', # Important, not only root are executing this rule
    }
  }

  # The notification helper and registry retirement use the same shell and text tools.
  $command_packages = ['coreutils', $dash_package, $grep_package]
  stdlib::ensure_packages($command_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Create shared monitoring notification helper
  file { $notify_path:
    ensure  => file,
    content => template('basic_settings/monitoring/monitoring-notify'),
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    require => [
      File['/usr/local/lib/puppet'],
      Package[$dash_package, $mailutils_package],
    ],
  }

  # Do thing based on mail package
  case $mail_package {
    'postfix': {
      exec { 'monitoring_newaliases':
        command => '/usr/bin/newaliases',
        creates => '/etc/aliases.db',
        require => Package[$mail_package],
      }
    }
    default: {
      # Other mail implementations do not use the managed aliases database.
    }
  }

  # Enable mail service
  service { $mail_package:
    ensure  => true,
    enable  => true,
    require => Package[$mail_package],
  }

  # Monitoring package 
  case $package {
    $openitcockpit: {
      # Keep this backend's persistent check data inside its agent directory.
      $state_dir = "/etc/${openitcockpit_agent_name}/state"

      # Share the names used by related resources and their dependencies.
      $location_name = 'monitoring_location'
      $service = 'monitoring_service'

      # Check if we can install package
      if ($package_install) {
        # Install OpenITCockpit agent
        package { $openitcockpit_agent_name:
          ensure          => installed,
          install_options => ['--no-install-recommends', '--no-install-suggests'],
        }

        # Check if we have systemd
        if ($systemd_enable) {
          # Disable service
          service { $service:
            ensure  => undef,
            name    => $openitcockpit_agent_name,
            enable  => false,
            require => Package[$openitcockpit_agent_name],
          }

          # Create drop in for x target
          if (defined(Class['basic_settings::systemd'])) {
            basic_settings::systemd::drop_in { "${openitcockpit}_agent_dependency":
              target_unit => "${basic_settings::systemd::cluster_id}-services.target",
              unit        => {
                'BindsTo'   => "${openitcockpit_agent_name}.service",
              },
              require     => Basic_settings::Systemd::Target["${basic_settings::systemd::cluster_id}-services"],
            }
          }

          # Create drop in for ncpa service
          basic_settings::systemd::drop_in { "${openitcockpit}_agent_settings":
            target_unit => "${openitcockpit_agent_name}.service",
            unit        => {
              'OnFailure' => "${notify_failed}@%i.service",
            },
            service     => {
              'PrivateDevices' => 'true',
              'PrivateTmp'     => 'true',
              'ProtectHome'    => 'true',
              'ProtectSystem'  => 'full',
              'ReadWritePaths' => "/etc/${openitcockpit_agent_name}",
              'UMask'          => '0077',
            },
            require     => Package[$openitcockpit_agent_name],
          }
        } else {
          # Enable service
          service { $service:
            ensure  => true,
            name    => $openitcockpit_agent_name,
            enable  => true,
            require => Package[$openitcockpit_agent_name],
          }
        }
      }

      # Create root directory
      file { $location_name:
        ensure => directory,
        path   => "/etc/${openitcockpit_agent_name}",
        mode   => '0755', # Important
        owner  => 'root',
        group  => 'root',
      }

      # Create plugin directory
      file { "${location_name}_plugins":
        ensure  => directory,
        path    => "/etc/${openitcockpit_agent_name}/plugins",
        mode    => '0755', # Important
        owner   => 'root',
        group   => 'root',
        require => File[$location_name],
      }

      # Own the common state parent; monitoring_custom owns each requested check directory.
      file { "${location_name}_state":
        ensure  => directory,
        path    => $state_dir,
        mode    => '0700',
        owner   => 'root',
        group   => 'root',
        require => File[$location_name],
      }

      # Create config config
      concat { "/etc/${openitcockpit_agent_name}/customchecks.ini":
        owner   => 'root',
        group   => 'root',
        mode    => '0600',
        require => File[$location_name],
      }

      # An externally installed agent need not have a Service resource until its owning class is evaluated.
      Concat["/etc/${openitcockpit_agent_name}/customchecks.ini"] ~> Service <| title == $service |>

      # Create fragment 
      concat::fragment { 'monitoring_customchecks_default':
        target  => "/etc/${openitcockpit_agent_name}/customchecks.ini",
        content => "# Managed by puppet\n[default]\n",
        order   => '01',
      }
    }
    default: {
      # Other package selections use the system cache location as their state base.
      $state_dir = '/var/cache'

      # Use the same exec titles in refresh and ordering relationships.
      $retire_customchecks_name = 'monitoring_retire_customchecks'

      # Retire only this repository-owned registry, without creating directories or purging other plugins.
      # An independently declared agent may subsequently rebuild an empty registry through concat.
      exec { $retire_customchecks_name:
        command  => "/usr/bin/printf \"# Managed by puppet\\n[default]\\n\" > /etc/${openitcockpit_agent_name}/customchecks.ini",
        onlyif   => "/usr/bin/grep -qx \"# Managed by puppet\" /etc/${openitcockpit_agent_name}/customchecks.ini && /usr/bin/grep -qx \"enabled = true\" /etc/${openitcockpit_agent_name}/customchecks.ini", # lint:ignore:140chars
        provider => shell,
        require  => Package[$command_packages],
      }
      Exec[$retire_customchecks_name] -> Concat <| title == "/etc/${openitcockpit_agent_name}/customchecks.ini" |>

      # Retirement may follow removal of the agent Service resource, so refresh only an already running systemd backend.
      exec { "${retire_customchecks_name}_reload":
        command     => "/usr/bin/systemctl try-restart ${openitcockpit_agent_name}.service",
        onlyif      => "test -x /usr/bin/systemctl && /usr/bin/systemctl is-active --quiet ${openitcockpit_agent_name}.service",
        provider    => shell,
        refreshonly => true,
        subscribe   => Exec[$retire_customchecks_name],
      }
    }
  }

  # Configure failure notifications and optional configuration monitoring when systemd is managed.
  if ($systemd_enable) {
    # Reuse the package titles in installation and dependency declarations.
    $bash_package = 'bash'

    # The notification unit starts Bash before invoking the shared mail helper.
    stdlib::ensure_packages($bash_package, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Use the shared reload for unit changes without containing it in this class.
    include basic_settings::systemd::reload

    # Create systemd service for notification
    basic_settings::systemd::service { "${notify_failed}@":
      description => "Send ${systemd_name} notifications to ${mail_name}",
      service     => {
        'ExecStart'               => "/usr/bin/bash -c '${notify_failed_script}' %i",
        'LockPersonality'         => 'true',
        'MemoryDenyWriteExecute'  => 'true',
        'NoNewPrivileges'         => 'true',
        'PrivateDevices'          => 'true',
        'PrivateTmp'              => 'true',
        'ProtectClock'            => 'true',
        'ProtectHome'             => 'true',
        'ProtectHostname'         => 'true',
        'ProtectKernelLogs'       => 'true',
        'ProtectKernelModules'    => 'true',
        'ProtectKernelTunables'   => 'true',
        'ProtectSystem'           => 'full',
        'RestrictSUIDSGID'        => 'true',
        'SystemCallArchitectures' => 'native',
        'Type'                    => 'oneshot',
        'UMask'                   => '0077',
      },
      enable      => false,
      require     => [
        Package[$mail_package, $bash_package, $systemd_name],
        File[$notify_path],
      ],
    }

    # Create drop in for notify-failed service
    basic_settings::systemd::drop_in { "${notify_failed}_${mail_package}_dependency":
      target_unit => "${notify_failed}@",
      unit        => {
        'Wants' => "${mail_package}.service",
      },
      require     => [
        Package[$mail_package],
        Basic_settings::Systemd::Service["${notify_failed}@"],
      ],
    }

    # Validate the active systemd configuration from the default target when monitoring is enabled.
    if ($package != 'none') {
      # Install the external commands used by this check.
      $systemd_check_packages = ['findutils', 'mawk']

      stdlib::ensure_packages($systemd_check_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Prepare package names before constructing resource dependencies.
      $systemd_check_required_packages = concat(
        $systemd_check_packages,
        [$dash_package, $grep_package, $systemd_name],
      )

      # Register the check after its runtime packages.
      basic_settings::monitoring::custom { "${systemd_name}_config":
        friendly => 'Systemd config',
        template => 'basic_settings/monitoring/check_systemd_config',
        timeout  => 60,
        require  => Package[$systemd_check_required_packages],
      }
    }
  }

  # Create service check
  basic_settings::monitoring::service { $mail_name:
    services => [$mail_package],
  }
}
