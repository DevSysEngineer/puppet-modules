# @summary Enables RabbitMQ management and manages local admin access.
#
# This class requires `rabbitmq`, enables the management plugin, optionally creates the `guest` administrator account,
# writes management listener configuration, installs `rabbitmqadmin`, creates the default vhost, and adds monitoring and
# audit coverage. TLS for the management listener can be supplied directly or inherited from `rabbitmq::tcp`.
#
# @example Enable management with a non-default admin password
#   class { 'rabbitmq::management':
#     admin_password     => lookup('rabbitmq::admin_password'),
#     default_queue_type => 'quorum',
#   }
#
# @param admin_config_path
#   Path to the generated `rabbitmqadmin` config file.
#
# @param admin_enable
#   Creates the `guest` admin user, permissions, config file, and CLI when `true`; removes the CLI when `false`.
#
# @param admin_password
#   Password assigned to the generated `guest` admin account; looked up from Hiera when admin_enable is true.
#
# @param default_queue_type
#   Default queue type configured for the `/` vhost.
#
# @param port
#   Plain HTTP management listener port.
#
# @param ssl_ca_certificate
#   Optional CA certificate path for the HTTPS management listener.
#
# @param ssl_certificate
#   Optional certificate path for the HTTPS management listener.
#
# @param ssl_certificate_key
#   Optional private key path for the HTTPS management listener.
#
# @param ssl_ciphers
#   Optional TLS cipher configuration for the HTTPS management listener.
#
# @param ssl_port
#   HTTPS management listener port.
#
# @param ssl_protocols
#   Optional TLS protocol list for the HTTPS management listener.
#
# @api public
class rabbitmq::management (
  String           $admin_config_path   = '/etc/rabbitmq/rabbitmqadmin.conf',
  Boolean          $admin_enable        = true,
  String           $admin_password      = $admin_enable ? {
    true    => lookup('rabbitmq::management::admin_password'),
    default => '',
  },
  String           $default_queue_type  = 'classic',
  Integer          $port                = 15672,
  Optional[String] $ssl_ca_certificate  = undef,
  Optional[String] $ssl_certificate     = undef,
  Optional[String] $ssl_certificate_key = undef,
  Optional[String] $ssl_ciphers         = undef,
  Integer          $ssl_port            = 15671,
  Optional[String] $ssl_protocols       = undef,
) {
  # Share the names used by related resources and their dependencies.
  $broker_name = 'rabbitmq'

  # Require the RabbitMQ parent before configuring its management interface.
  if (defined(Class['rabbitmq'])) {
    # Share the names used by related resources and their dependencies.
    $guest_name = 'guest'
    $python3_package = 'python3'
    $admin_cli_exec = 'rabbitmq_management_admin_cli'
    $plugin_name = 'rabbitmq_management'
    $plugin_guest_exec = 'rabbitmq_management_plugin_guest'
    $server_name = 'rabbitmq-server'

    # Delete guest user
    exec { $plugin_guest_exec:
      command     => "/usr/sbin/rabbitmqctl --quiet delete_user ${guest_name}",
      refreshonly => true,
    }

    # Setup the plugin
    rabbitmq::plugin { $plugin_name:
      notify_target => Exec[$plugin_guest_exec],
    }

    # Set some values
    $systemd_enable = $rabbitmq::systemd_enable

    # Check if all cert variables are given
    if ($ssl_ca_certificate != undef and $ssl_certificate != undef and $ssl_certificate_key != undef) {
      # Enable management HTTPS with the complete explicitly supplied certificate set.
      $https_allow = true
      $ssl_ca_certificate_correct = $ssl_ca_certificate
      $ssl_certificate_correct = $ssl_certificate
      $ssl_certificate_key_correct = $ssl_certificate_key
    } elsif (defined(Class['rabbitmq::tcp'])
      and $rabbitmq::tcp::ssl_ca_certificate != undef
      and $rabbitmq::tcp::ssl_certificate != undef
    and $rabbitmq::tcp::ssl_certificate_key != undef) {
      # Enable management HTTPS using the complete certificate set from the TCP listener.
      $https_allow = true
      $ssl_ca_certificate_correct = $rabbitmq::tcp::ssl_ca_certificate
      $ssl_certificate_correct = $rabbitmq::tcp::ssl_certificate
      $ssl_certificate_key_correct = $rabbitmq::tcp::ssl_certificate_key
    } else {
      # Disable management HTTPS when neither source supplies a complete certificate set.
      $https_allow = false
      $ssl_ca_certificate_correct = undef
      $ssl_certificate_correct = undef
      $ssl_certificate_key_correct = undef
    }

    # Check if https is active
    if ($https_allow) {
      # Set SSL protocols
      if ($ssl_protocols == undef) {
        # Inherit AMQP TLS protocols when configured, otherwise retain an empty override.
        if ($rabbitmq::tcp::ssl_protocols == undef) {
          # Leave the inherited TLS protocol list empty when the TCP listener has no override.
          $ssl_protocols_correct = []
        } else {
          # Reuse the TCP listener's TLS protocol list for management HTTPS.
          $ssl_protocols_correct = $rabbitmq::tcp::ssl_protocols
        }
      } else {
        # Use the explicit management HTTPS protocol list.
        $ssl_protocols_correct = $ssl_protocols
      }

      # Set SSL ciphers
      if ($ssl_ciphers == undef) {
        # Inherit AMQP TLS ciphers when configured, otherwise retain an empty override.
        if ($rabbitmq::tcp::ssl_ciphers == undef) {
          # Leave the inherited TLS cipher list empty when the TCP listener has no override.
          $ssl_ciphers_correct = []
        } else {
          # Reuse the TCP listener's TLS cipher list for management HTTPS.
          $ssl_ciphers_correct = $rabbitmq::tcp::ssl_ciphers
        }
      } else {
        # Use the explicit management HTTPS cipher list.
        $ssl_ciphers_correct = $ssl_ciphers
      }
    } else {
      # Empty SSL ciphers
      $ssl_ciphers_correct = []
    }

    # Create management config file
    file { "/etc/${broker_name}/conf.d/management.conf":
      ensure  => file,
      content => template('rabbitmq/management.conf'),
      owner   => $broker_name,
      group   => $broker_name,
      mode    => '0600',
      notify  => Service[$server_name],
      require => File["${broker_name}_config_dir"],
    }

    # Create default vost
    rabbitmq::management::vhost { '/':
      type => $default_queue_type,
    }

    # Check if we need to install admin plugin
    if ($admin_enable) {
      # The downloaded rabbitmqadmin CLI uses Python 3.
      $admin_packages = ['curl', $python3_package]

      stdlib::ensure_packages($admin_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Enable guest account
      rabbitmq::management::user { $guest_name:
        password => $admin_password,
        tags     => ['administrator'],
        require  => Rabbitmq::Plugin[$plugin_name],
      }

      # Grant the management account access to the default vhost after creating the account.
      rabbitmq::management::user::permissions { "${guest_name}_default":
        user => $guest_name,
      }

      # Use the same file titles when declaring and referencing managed files.
      $admin_config_file_title = 'rabbitmq_management_admin_config'

      # Create admin config file
      file { $admin_config_file_title:
        ensure  => file,
        path    => $admin_config_path,
        content => Sensitive.new(template('rabbitmq/rabbitmqadmin.conf')),
        owner   => $broker_name,
        group   => $broker_name,
        mode    => '0600',
      }

      # Install admin plugin
      # Escape the local rabbitmqadmin URL before passing it to curl.
      $admin_cli_url_shell = stdlib::shell_escape("http://127.0.0.1:${port}/cli/rabbitmqadmin")
      exec { $admin_cli_exec:
        provider => shell,
        command  => "/usr/bin/curl -fsSL ${admin_cli_url_shell} -o /usr/sbin/rabbitmqadmin && /usr/bin/chmod +x /usr/sbin/rabbitmqadmin",
        unless   => 'test -e /usr/sbin/rabbitmqadmin',
        require  => [
          Package[$admin_packages],
          File[$admin_config_file_title],
        ],
      }

      # Create list of packages that is suspicious
      $suspicious_packages = ['/usr/sbin/rabbitmqctl', '/usr/sbin/rabbitmqadmin']
    } else {
      # Create list of packages that is suspicious
      $suspicious_packages = ['/usr/sbin/rabbitmqctl']

      # Remove unnecessary files
      file { '/usr/sbin/rabbitmqadmin':
        ensure => absent,
      }
    }

    # Create service check
    if ($rabbitmq::monitoring_enable and $basic_settings::monitoring::package != 'none') {
      # Order optional management inspection after the CLI installation.
      $monitoring_admin_require = $admin_enable ? {
        true    => [
          Exec[$admin_cli_exec],
          Package[$python3_package],
        ],
        default => [],
      }

      # Preserve the configured path as data at the rendered shell assignment boundary.
      $admin_config_path_shell = stdlib::shell_escape($admin_config_path)

      # Install the broker inspection tools and the selected service-manager interface.
      $monitoring_packages = concat(['mawk'], $systemd_enable ? {
        true    => ['systemd'],
        default => ['procps'],
      })
      stdlib::ensure_packages($monitoring_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Include the broker before combining package references with optional admin dependencies.
      $monitoring_required_packages = concat(
        $monitoring_packages,
        [$server_name],
      )

      # Register the check after its runtime packages.
      basic_settings::monitoring::custom { $broker_name:
        ensure   => present,
        check    => template('rabbitmq/check_rabbitmq'),
        friendly => 'RabbitMQ',
        require  => concat(
          Package[$monitoring_required_packages],
          $monitoring_admin_require,
        ),
      }
    }

    # Setup audit rules
    if (defined(Package['auditd'])) {
      basic_settings::security::audit { $plugin_name:
        rule_suspicious_packages => $suspicious_packages,
        rule_options             => ['-F auid!=unset'],
      }
    }
  } else {
    fail("The ${broker_name} class must be included before using the rabbitmq::management class.")
  }
}
