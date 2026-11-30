# @summary Adds vnStat configuration for one ethernet interface.
#
# This defined type appends optional concat fragments to `/etc/vnstat.conf` and `/etc/vnstat-monitoring.conf`. Use it
# for interface-specific configuration that should stay outside the global vnStat defaults, such as a known technical
# speed cap for `MaxBW<interface>` or 95th percentile monitoring thresholds.
#
# @example Configure a known maximum bandwidth for one interface
#   vnstat::ethernet { 'ens192':
#     bandwidth_max => 1000,
#   }
#
# @example Override 95th percentile thresholds for one interface
#   vnstat::ethernet { 'wan-uplink':
#     interface    => 'ens224',
#     p95_critical => 8000,
#     p95_warning  => 6000,
#   }
#
# @param bandwidth_max
#   Optional value for `MaxBW<interface>` in Mbit/s. Set this to the real technical interface speed, not a purchased
#   traffic bundle or alert limit.
#   `undef` omits the interface-specific vnStat bandwidth fragment.
#
# @param ensure
#   Controls whether the concat fragment is emitted. `absent` omits the fragment from the compiled configuration.
#
# @param interface
#   Interface name used in generated vnStat directives. `undef` uses the resource title.
#
# @param order
#   Concat fragment order. The default `50` places interface fragments after the base vnStat configuration.
#
# @param p95_critical
#   Optional 95th percentile critical threshold in Mbit/s for this interface.
#   `undef` inherits the class-level threshold when one is configured. The monitoring fragment uses the effective
#   inherited value when either 95th percentile threshold is configured for the interface or class.
#
# @param p95_warning
#   Optional 95th percentile warning threshold in Mbit/s for this interface.
#   `undef` inherits the class-level threshold when one is configured. The monitoring fragment uses the effective
#   inherited value when either 95th percentile threshold is configured for the interface or class.
#
# @api public
define vnstat::ethernet (
  Optional[Integer[0, 50000]] $bandwidth_max = undef,
  Enum['present', 'absent']   $ensure        = 'present',
  Optional[String[1]]         $interface     = undef,
  String[1]                   $order         = '50',
  Optional[Integer[1]]        $p95_critical  = undef,
  Optional[Integer[1]]        $p95_warning   = undef,
) {
  # Require the vnStat parent before contributing interface and monitoring configuration.
  if (defined(Class['vnstat'])) {
    # Use the resource title as the interface name unless an explicit device was supplied.
    if ($interface == undef) {
      # Use the resource title as the default interface name.
      $interface_correct = $name
    } else {
      # Preserve the caller's explicit interface name.
      $interface_correct = $interface
    }

    # The monitoring config is whitespace-delimited, so interface names must stay single-token.
    if ($interface_correct !~ /\s/) {
      # Check if warning threshold is undefined
      if ($p95_warning == undef) {
        # Inherit the default bandwidth warning threshold from the vnStat class.
        $p95_warning_correct = $vnstat::p95_warning
      } else {
        # Use the interface's explicit bandwidth warning threshold.
        $p95_warning_correct = $p95_warning
      }

      # Check if critical threshold is undefined
      if ($p95_critical == undef) {
        # Inherit the default bandwidth critical threshold from the vnStat class.
        $p95_critical_correct = $vnstat::p95_critical
      } else {
        # Use the interface's explicit bandwidth critical threshold.
        $p95_critical_correct = $p95_critical
      }

      # Write interface settings only for present entries.
      if ($ensure == present) {
        # Override the interface bandwidth only when a limit was supplied.
        if ($bandwidth_max != undef) {
          concat::fragment { "vnstat_ethernet_${name}":
            target  => '/etc/vnstat.conf',
            content => template('vnstat/ethernet.conf'),
            order   => $order,
            require => Concat['/etc/vnstat.conf'],
          }
        }

        # Validate and register percentile monitoring only when at least one threshold is configured.
        if ($p95_warning_correct != undef or $p95_critical_correct != undef) {
          # Keep generated monitoring configuration valid before the check consumes it.
          if ($p95_warning_correct != undef and $p95_critical_correct != undef and $p95_critical_correct < $p95_warning_correct) {
            # Reject thresholds that would report critical before warning.
            $fail_text = 'vnstat p95_critical must be greater than or equal to p95_warning.'
          } else {
            # Allow bandwidth monitoring when the supplied thresholds are ordered correctly.
            $fail_text = undef
          }

          # Share the names used by related resources and their dependencies.
          $etc_vnstat_monitoring_conf_path = '/etc/vnstat-monitoring.conf'

          # Create monitoring configuration from the default template and optional fragments.
          if ($fail_text == undef) {
            concat::fragment { "vnstat_monitoring_ethernet_${name}":
              target  => $etc_vnstat_monitoring_conf_path,
              content => template('vnstat/monitoring.conf'),
              order   => $order,
              require => Concat[$etc_vnstat_monitoring_conf_path],
            }
          } else {
            fail($fail_text)
          }
        }
      }
    } else {
      fail("vnstat::ethernet[${name}] interface names must not contain whitespace.")
    }
  } else {
    fail('The vnstat class must be included before using the vnstat::ethernet defined type.')
  }
}
