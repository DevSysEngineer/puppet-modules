# @summary Manages a systemd-networkd `.network` file.
#
# This defined type writes `/etc/systemd/network/<title>.network` from the shared template and notifies a daemon-reload
# exec. It is used for repository-managed DHCP and router-advertisement policy that complements the network module.
#
# @example Disable DHCP for matching interfaces
#   basic_settings::systemd::network { '90-dhcpc':
#     interface => 'ens*',
#     network   => { 'DHCP' => 'no' },
#   }
#
# @param daemon_reload
#   Exec resource title notified after the network file changes. The shared default is declared automatically;
#   a custom exec must be declared by the caller.
#
# @param ensure
#   Controls whether the network file is present or absent.
#
# @param interface
#   Match expression rendered for the networkd interface name.
#
# @param ipv6_accept_ra
#   Key/value settings rendered into the `[IPv6AcceptRA]` section.
#
# @param network
#   Key/value settings rendered into the `[Network]` section.
#
# @api public
define basic_settings::systemd::network (
  String                    $daemon_reload  = 'systemd_daemon_reload',
  Enum['present', 'absent'] $ensure         = present,
  String                    $interface      = 'ens*',
  Hash                      $ipv6_accept_ra = {},
  Hash                      $network        = {},
) {
  # Share the names used by related resources and their dependencies.
  $systemd_name = 'systemd'

  # Check if systemd package is not defined
  if (!defined(Package[$systemd_name])) {
    package { $systemd_name:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  }

  # Provide the shared reload without pulling in the systemd target ladder.
  include basic_settings::systemd::reload

  # Create netwotk config
  file { "/etc/${systemd_name}/network/${title}.network":
    ensure  => $ensure,
    content => template('basic_settings/systemd/network'),
    owner   => 'root',
    group   => 'root',
    mode    => '0644', # See issue https://github.com/systemd/systemd/issues/770
    notify  => Exec[$daemon_reload],
    require => Package[$systemd_name],
  }
}
