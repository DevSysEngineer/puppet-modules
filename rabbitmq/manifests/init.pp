# @summary Installs RabbitMQ Server and applies service integration defaults.
#
# This class installs Erlang and RabbitMQ, disables vendor enablement under systemd, binds `rabbitmq-server.service`
# into the shared target ladder, applies systemd hardening, creates the owned `/etc/rabbitmq/conf.d` tree, renders
# deprecated feature configuration, and prepares a root-owned TLS directory.
#
# @example Install RabbitMQ in the services target
#   include rabbitmq
#
# @param deprecated_features
#   RabbitMQ deprecated feature names rendered into `/etc/rabbitmq/conf.d/deprecated_features.conf`.
#
# @param limit_file
#   `LimitNOFILE` value applied to the RabbitMQ systemd drop-in.
#
# @param nice_level
#   Positive nice value converted to a negative service priority in the systemd drop-in.
#
# @param target
#   `basic_settings::systemd` target suffix that should bind to `rabbitmq-server.service`.
#
# @api public
class rabbitmq (
  Array   $deprecated_features = ['transient_nonexcl_queues'],
  Integer $limit_file          = 10000,
  Integer $nice_level          = 12,
  String  $target              = 'services',
) {
  # Set some values
  $systemd_enable = defined(Package['systemd'])
  $monitoring_enable = defined(Class['basic_settings::monitoring'])

  # Broker administration and its guards share these interpreters and text tools.
  $command_packages = ['bash', 'coreutils', 'dash', 'grep', 'sed']
  stdlib::ensure_packages($command_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Share the names used by related resources and their dependencies.
  $erlang_base_package = 'erlang-base'
  $rabbitmq = 'rabbitmq'
  $config_dir_file_title = 'rabbitmq_config_dir'
  $server_name = 'rabbitmq-server'

  $required_packages = concat($command_packages, [$erlang_base_package])

  # Install erlang
  package { $erlang_base_package:
    ensure          => installed,
    install_options => ['--no-install-recommends', '--no-install-suggests'],
  }

  # Install rabbitmq
  package { $server_name:
    ensure          => installed,
    install_options => ['--no-install-recommends', '--no-install-suggests'],
    require         => Package[$required_packages],
  }

  # Disable service
  if ($systemd_enable) {
    # Disable service
    service { $server_name:
      ensure  => undef,
      enable  => false,
      require => Package[$server_name],
    }

    # Use the shared reload for unit changes without containing it in this class.
    include basic_settings::systemd::reload

    # Create drop in for x target
    if (defined(Class['basic_settings::systemd'])) {
      basic_settings::systemd::drop_in { "${rabbitmq}_dependency":
        target_unit => "${basic_settings::systemd::cluster_id}-${target}.target",
        unit        => {
          'BindsTo'   => "${server_name}.service",
        },
        require     => Basic_settings::Systemd::Target["${basic_settings::systemd::cluster_id}-${target}"],
      }
    }

    # Get unit
    if ($monitoring_enable) {
      # Route unit failures through the configured monitoring notification service.
      $unit = {
        'OnFailure' => 'notify-failed@%i.service',
      }
    } else {
      # Leave unit failure hooks empty when monitoring is unavailable.
      $unit = {}
    }

    # Create drop in for nginx service
    basic_settings::systemd::drop_in { "${rabbitmq}_settings":
      target_unit => "${server_name}.service",
      unit        => $unit,
      service     => {
        'LimitNOFILE'             => $limit_file,
        'Nice'                    => "-${nice_level}",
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
        'SystemCallArchitectures' => 'native',
        'UMask'                   => '0077',
      },
      require     => Package[$server_name],
    }
  } else {
    # Enable service
    service { $server_name:
      ensure  => true,
      enable  => true,
      require => Package[$server_name],
    }
  }

  # Create config directory
  file { $config_dir_file_title:
    ensure  => directory,
    path    => "/etc/${rabbitmq}/conf.d",
    purge   => true,
    force   => true,
    recurse => true,
    owner   => $rabbitmq,
    group   => $rabbitmq,
    mode    => '0600',
    require => Package[$server_name],
  }

  # Create deprecated_features conf
  file { "/etc/${rabbitmq}/conf.d/deprecated_features.conf":
    ensure  => file,
    content => template('rabbitmq/deprecated_features.conf'),
    owner   => $rabbitmq,
    group   => $rabbitmq,
    mode    => '0600',
    notify  => Service[$server_name],
    require => File[$config_dir_file_title],
  }

  # Create ssl directory
  file { "${rabbitmq}_ssl":
    ensure  => directory,
    path    => "/etc/${rabbitmq}/ssl",
    owner   => $rabbitmq,
    group   => $rabbitmq,
    mode    => '0700',
    require => Package[$server_name],
  }
}
