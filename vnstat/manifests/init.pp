# @summary Installs and configures vnStat traffic accounting.
#
# This class installs vnStat, builds `/etc/vnstat.conf` and `/etc/vnstat-monitoring.conf` through concat, and integrates
# the daemon with the local `basic_settings` systemd and logrotate helpers when those helpers are already present in the
# catalog. The default configuration lets vnstatd add newly discovered interfaces automatically so a host receives
# traffic accounting without a per-interface resource.
#
# @example Install vnStat with the default configuration
#   class { 'vnstat': }
#
# @example Configure global bandwidth and 95th percentile monitoring defaults
#   class { 'vnstat':
#     bandwidth_max => 1000,
#     p95_critical  => 900,
#     p95_warning   => 700,
#   }
#
# @param bandwidth_max
#   Global `MaxBandwidth` value in Mbit/s. The default `0` renders `MaxBandwidth 0`, which disables vnStat's global
#   reject limit and prevents the monitoring check from using the global value as a positive capacity fallback. Set a
#   positive value when all monitored interfaces can safely share the same fallback capacity.
#
# @param nice_level
#   Positive nice value rendered as a negative systemd `Nice` setting for `vnstat.service`. The default `8` makes the
#   daemon prefer responsiveness without running at the highest priority.
#
# @param p95_critical
#   Optional global 95th percentile critical threshold in Mbit/s for the monitoring check. `undef` leaves the global
#   critical threshold unset.
#   Interface-specific `vnstat::ethernet` values override this default.
#
# @param p95_warning
#   Optional global 95th percentile warning threshold in Mbit/s for the monitoring check. `undef` leaves the global
#   warning threshold unset.
#   Interface-specific `vnstat::ethernet` values override this default.
#
# @param target
#   `basic_settings::systemd` target suffix that should bind to `vnstat.service` when the shared systemd target ladder
#   is present.
#
# @api public
class vnstat (
  Optional[Integer[0, 50000]] $bandwidth_max = 0,
  Integer                     $nice_level    = 8,
  Optional[Integer[1]]        $p95_critical  = undef,
  Optional[Integer[1]]        $p95_warning   = undef,
  String                      $target        = 'services',
) {
  # Share the names used by related resources and their dependencies.
  $package_name = 'vnstat'

  # Keep generated monitoring configuration valid before the check consumes it.
  if ($p95_warning != undef and $p95_critical != undef and $p95_critical < $p95_warning) {
    # Reject thresholds that would report critical before warning.
    $fail_text = "${package_name} p95_critical must be greater than or equal to p95_warning."
  } else {
    # Allow bandwidth monitoring when the supplied thresholds are ordered correctly.
    $fail_text = undef
  }

  # Build the complete configuration only after validating the supplied settings.
  if ($fail_text == undef) {
    # Share monitoring availability between service notifications and check registration.
    $monitoring_enable = defined(Class['basic_settings::monitoring'])

    # Install vnstat
    package { $package_name:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }

    # Check if we have systemd
    if (defined(Package['systemd'])) {
      # Disable service
      service { $package_name:
        ensure  => undef,
        enable  => false,
        require => Package[$package_name],
      }

      # Use the shared reload for unit changes without containing it in this class.
      include basic_settings::systemd::reload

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

      # Create drop in for vnstat service
      basic_settings::systemd::drop_in { "${package_name}_settings":
        target_unit => "${package_name}.service",
        unit        => $unit,
        service     => {
          'Nice'         => "-${nice_level}",
        },
        require     => Package[$package_name],
      }

      # Create drop in for x target
      if (defined(Class['basic_settings::systemd'])) {
        basic_settings::systemd::drop_in { "${package_name}_dependency":
          target_unit => "${basic_settings::systemd::cluster_id}-${target}.target",
          unit        => {
            'BindsTo'   => "${package_name}.service",
          },
          require     => Basic_settings::Systemd::Target["${basic_settings::systemd::cluster_id}-${target}"],
        }
      }
    } else {
      # Enable service
      service { $package_name:
        ensure  => true,
        enable  => true,
        require => Package[$package_name],
      }
    }

    # Build vnStat configuration from the default template and optional fragments.
    concat { "/etc/${package_name}.conf":
      owner   => 'root',
      group   => 'root',
      mode    => '0600', # Only root
      notify  => Service[$package_name],
      require => Package[$package_name],
    }

    # Use the same suffix for the base daemon and monitoring fragments.
    $default_fragment_suffix = 'config_default'

    # Place the base daemon settings before optional interface configuration fragments.
    concat::fragment { "${package_name}_${default_fragment_suffix}":
      target  => "/etc/${package_name}.conf",
      content => template('vnstat/vnstat.conf'),
      order   => '10',
    }

    # Check if logrotate package exists
    if (defined(Package['logrotate'])) {
      basic_settings::io::logrotate { $package_name:
        path           => "/var/log/${package_name}/${package_name}.log",
        frequency      => 'weekly',
        compress_delay => true,
        create_group   => $package_name,
        create_user    => $package_name,
        rotate_copy    => true,
      }
    }

    # Share the names used by related resources and their dependencies.
    $monitoring_config_path = "/etc/${package_name}-monitoring.conf"

    # Create monitoring configuration from the default template and optional fragments.
    concat { $monitoring_config_path:
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
      require => Package[$package_name],
    }

    # Store monitoring-only defaults separately so vnStat receives only native directives.
    concat::fragment { "${package_name}_monitoring_${default_fragment_suffix}":
      target  => $monitoring_config_path,
      content => template('vnstat/monitoring.conf'),
      order   => '10',
    }

    # Create service check
    if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
      # Install the shell, text tools and JSON parser used to inspect vnStat records.
      $monitoring_packages = ['coreutils', 'dash', 'grep', 'jq', 'mawk', 'sed']

      stdlib::ensure_packages($monitoring_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Prepare package names before constructing resource dependencies.
      $monitoring_required_packages = concat(
        $monitoring_packages,
        [$package_name],
      )

      # Register the check after its configuration and runtime packages are available.
      basic_settings::monitoring::custom { "${package_name}_interfaces":
        ensure   => present,
        template => 'vnstat/check_vnstat_interfaces',
        friendly => 'vnStat interfaces',
        timeout  => 60,
        require  => [
          Concat[$monitoring_config_path],
          Package[$monitoring_required_packages],
        ],
      }
    }
  } else {
    fail($fail_text)
  }
}
