# @summary Manages firewall, DHCP, systemd-networkd, DNS resolver, `/etc/hosts`, LLDP, and network audit policy.
#
# This class installs the selected firewall package, removes competing firewall stacks when requested, manages DHCP
# client behavior, optional `/etc/hosts` ownership, optional netplan and wireless packages, systemd-networkd/resolved
# drop-ins, networkd-dispatcher hooks, LLDP identity, monitoring checks, and audit rules for network tooling.
# It reads kernel and monitoring state from `basic_settings` components when they are present.
#
# @example Manage the default nftables-based network profile
#   class { 'basic_settings::network':
#     firewall_package => 'nftables',
#   }
#
# @param firewall_package
#   Firewall implementation to install and manage. Valid values are `nftables`, `iptables`, and `firewalld`.
#
# @param antivirus_package
#   Optional antivirus integration name. Some firewall package combinations are adjusted for antivirus compatibility.
#
# @param capabilities
#   LLDP capabilities advertised by the host. The default is `['station']`.
#
# @param communication_name
#   Optional hostname advertised through LLDP. `undef` builds a name from the OS and environment.
#
# @param configurator_package
#   Network configuration frontend to install. `netplan.io` installs netplan; `none` purges it.
#
# @param dhcp_enable
#   Enables DHCP client configuration when `true`. When `false`, the class can still retain DHCP tooling if the
#   kernel/initramfs setup needs it.
#
# @param dns_dnssec
#   DNSSEC mode rendered into the systemd-resolved drop-in.
#
# @param dns_fallback
#   Fallback DNS server list rendered into the systemd-resolved drop-in.
#
# @param environment
#   Environment label used in LLDP descriptions. The default is `production`.
#
# @param firewall_path
#   Path to the iptables restore file used by the networkd-dispatcher hook when `firewall_package` is `iptables`.
#
# @param firewall_remove
#   Purges competing firewall packages when `true`.
#
# @param hosts_enable
#   Enables ownership of `/etc/hosts` through concat using the short hostname and `server_fdqn`.
#
# @param hosts_localhost_aliases
#   Additional host aliases appended to the `127.0.0.1 localhost` record when hosts management is enabled.
#
# @param install_options
#   Additional APT options; an empty array adds no caller options. Mandatory no-recommends and no-suggests flags are
#   appended without deduplication so they remain effective.
#
# @param interfaces
#   Interface name patterns used for systemd-networkd DHCP and router advertisement drop-ins.
#
# @param server_fdqn
#   Fully qualified host name used by generated monitoring output.
#
# @param wireless_enable
#   Installs `wpasupplicant` when `true`; purges it when `false`.
#
# @api public
class basic_settings::network (
  Enum['nftables', 'iptables', 'firewalld'] $firewall_package,
  Optional[String]                          $antivirus_package       = undef,
  Array[String]                             $capabilities            = ['station'],
  Optional[String]                          $communication_name      = undef,
  Enum['none', 'netplan.io']                $configurator_package    = 'none',
  Boolean                                   $dhcp_enable             = true,
  Enum['allow-downgrade', 'no']             $dns_dnssec              = 'allow-downgrade',
  Array                                     $dns_fallback            = [
    '8.8.8.8',
    '8.8.4.4',
    '2001:4860:4860::8888',
    '2001:4860:4860::8844',
  ],
  String                                    $environment             = 'production',
  String                                    $firewall_path           = '/etc/firewall.conf',
  Boolean                                   $firewall_remove         = true,
  Boolean                                   $hosts_enable            = false,
  Array[String[1]]                          $hosts_localhost_aliases = [],
  Array                                     $install_options         = [],
  Array                                     $interfaces              = ['eth*', 'ens*', 'wlan*'],
  String                                    $server_fdqn             = $facts['networking']['fqdn'],
  Boolean                                   $wireless_enable         = false,
) {
  # Set some default values
  $kernel_enable = defined(Class['basic_settings::kernel'])
  $monitoring_enable = defined(Class['basic_settings::monitoring'])

  # Share the names used by related resources and their dependencies.
  $coreutils_package = 'coreutils'
  $dash_package = 'dash'
  $dhcpcd_base_package = 'dhcpcd-base'
  $dhcpcd_name = 'dhcpcd'
  $firewalld_name = 'firewalld'
  $ifupdown_package = 'ifupdown'
  $iptables_name = 'iptables'
  $lldpd_name = 'lldpd'
  $mawk_package = 'mawk'
  $audit_key = 'network'
  $nftables_package = 'nftables'
  $systemd_name = 'systemd'
  $wpasupplicant_package = 'wpasupplicant'

  $systemd_enable = defined(Package[$systemd_name])

  # Format the interface list for the network configuration templates.
  $interfaces_str = join($interfaces, ' ')

  # Get IP data
  if ($kernel_enable) {
    # Inherit the IP-family selection from the kernel configuration.
    $ip_version = $basic_settings::kernel::ip_version

    # Enable DHCPv6 only when both IPv6 and DHCP are allowed.
    if ($basic_settings::kernel::ip_version_v6 and $dhcp_enable) {
      # Allow DHCPv6 for automatic address configuration with IPv6 available.
      $ip_dhcp_v6 = true

      # Carry the kernel's router-advertisement policy into network configuration.
      if ($basic_settings::kernel::ip_ra_enable) {
        # Enable router advertisements according to the kernel's IPv6 policy.
        $ip_ra_enable = true
      } else {
        # Keep router advertisements disabled according to the kernel's IPv6 policy.
        $ip_ra_enable = false
      }
    } else {
      # Disable IPv6 autoconfiguration when either IPv6 or DHCP is unavailable.
      $ip_dhcp_v6 = false
      $ip_ra_enable = false
    }
  } else {
    # Allow both IP families when no kernel configuration selects one.
    $ip_version = 'all'

    # Use DHCP to choose standalone IPv6 autoconfiguration defaults.
    if ($dhcp_enable) {
      # Enable DHCPv6 and router advertisements for standalone automatic configuration.
      $ip_dhcp_v6 = true
      $ip_ra_enable = true
    } else {
      # Disable DHCPv6 and router advertisements without automatic address configuration.
      $ip_dhcp_v6 = false
      $ip_ra_enable = false
    }
  }

  # Get LLDP data
  $lldp_capabilities = join($capabilities, ' ')
  $lldp_platform = $facts['os']['name']
  $lldp_description = "${lldp_platform} ${environment} server"

  # Derive the advertised hostname unless a communication name was supplied.
  if ($communication_name == undef) {
    # Identify the advertised host by platform and environment.
    $communication_hostname = "${lldp_platform.downcase()}-${environment}"
  } else {
    # Normalize the supplied discovery name into a lowercase token without whitespace.
    $communication_hostname = regsubst($communication_name.downcase, '\s+', '-', 'G')
  }

  # Delegate hosts-file ownership to the dedicated hosts class while preserving the configured FQDN.
  if ($hosts_enable) {
    class { 'basic_settings::hosts':
      localhost_aliases => $hosts_localhost_aliases,
      server_fdqn       => $server_fdqn,
    }
  }

  # Default suspicious packages
  $default_packages = [
    '/usr/bin/ip',
    '/usr/bin/mtr',
    '/usr/bin/nc',
    '/usr/bin/netcat',
    '/usr/bin/ping',
    '/usr/bin/ping4',
    '/usr/bin/ping6',
    '/usr/bin/tcptraceroute',
    '/usr/bin/tcpdump',
    '/usr/bin/telnet',
    '/usr/sbin/arp',
    '/usr/sbin/route',
    '/usr/sbin/traceroute',
  ]
  $default_packages_root = [
    '/usr/bin/ip',
    '/usr/bin/ping',
    '/usr/bin/ping4',
    '/usr/bin/ping6',
  ]

  # Based on firewall package do special commands
  case $firewall_package {
    $nftables_package: {
      # Leave legacy firewall restore commands empty for this firewall backend.
      $firewall_command = ''

      # Remove competing firewall implementations only when migration cleanup is requested.
      if ($firewall_remove) {
        package { [$iptables_name, $firewalld_name]:
          ensure => purged,
        }

        # Remove unnecessary files
        file { "/etc/${firewalld_name}":
          ensure  => absent,
          recurse => true,
          force   => true,
          require => Package[$firewalld_name],
        }
      }

      # Create list of packages that is suspicious
      $suspicious_packages = flatten($default_packages, ['/usr/sbin/nft'])
      $suspicious_packages_root = flatten($default_packages_root, ['/usr/sbin/nft'])
    }
    $iptables_name: {
      # Restore the configured rules through the selected iptables backend.
      $firewall_command = "${iptables_name}-restore < ${firewall_path}"

      # Remove competing firewall implementations only when migration cleanup is requested.
      if ($firewall_remove) {
        package { [$nftables_package, $firewalld_name]:
          ensure => purged,
        }
      }

      # Create list of packages that is suspicious
      $suspicious_packages = flatten($default_packages, ['/usr/sbin/iptables'])
      $suspicious_packages_root = $default_packages_root
    }
    $firewalld_name: {
      # Leave legacy firewall restore commands empty for this firewall backend.
      $firewall_command = ''
      case $antivirus_package {
        'eset': {
          # Remove the old iptables package only when firewall cleanup is requested.
          if ($firewall_remove) {
            package { $iptables_name:
              ensure => purged,
            }
          }

          # Keep nftables available for the ESET firewall even when the previous firewall package is removed.
          package { $nftables_package:
            ensure          => installed,
            install_options => ['--no-install-recommends', '--no-install-suggests'],
          }

          # Create list of packages that is suspicious
          $suspicious_packages = flatten($default_packages, ['/usr/bin/firewall-cmd', '/usr/sbin/nft'])
          $suspicious_packages_root = $default_packages_root
        }
        default:  {
          # Remove competing firewall implementations only when migration cleanup is requested.
          if ($firewall_remove) {
            package { [$nftables_package, $iptables_name]:
              ensure => purged,
            }
          }

          # Create list of packages that is suspicious
          $suspicious_packages = flatten($default_packages, ['/usr/bin/firewall-cmd'])
          $suspicious_packages_root = $default_packages_root
        }
      }
    }
    default: {
      # Other firewall selections do not need these implementation-specific resources.
    }
  }

  # Install package
  # Keep policy flags last even when caller options contain duplicate or conflicting flags.
  package { $firewall_package:
    ensure          => installed,
    install_options => concat($install_options, ['--no-install-recommends', '--no-install-suggests']),
  }

  # Remove unnecessary packages
  package { [
      $ifupdown_package,
      'iw',
      'netcat-traditional',
      'wireless-tools',
    ]:
      ensure => purged,
  }

  # Install package
  package { [
      'dnsutils',
      'ethtool',
      'iputils-ping',
      $lldpd_name,
      'mtr-tiny',
      'netcat-openbsd',
      'net-tools',
      'telnet',
      'tcpdump',
      'iproute2',
      'tcptraceroute',
      'traceroute',
    ]:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Package[$ifupdown_package],
  }

  # Check if dhcpc is needed on this server
  $dhcp_state = ($dhcp_enable or ($kernel_enable and $basic_settings::kernel::ram_disk_package == 'initramfs'))
  if ($dhcp_state) {
    # Install dhcpcd-base
    if (!defined(Package[$dhcpcd_base_package])) {
      package { $dhcpcd_base_package:
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
      }
    }

    # Install dhcpcd
    package { [$dhcpcd_name]:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Package[$dhcpcd_base_package, $ifupdown_package],
    }

    # Enable dhcpcd service
    service { $dhcpcd_name:
      ensure  => true,
      enable  => true,
      require => Package[$dhcpcd_name],
    }

    # Setup DHCP config
    if ($dhcp_enable) {
      # DHCP is enabled
      file { "/etc/${dhcpcd_name}.conf":
        ensure  => file,
        owner   => 'root',
        group   => 'root',
        mode    => '0600',
        content => template('basic_settings/network/dhcpcd.conf'),
        notify  => Service[$dhcpcd_name],
      }
    } elsif ($kernel_enable) {
      # DHCP is disabled, but we need dhcpd package because kernel package
      file { "/etc/${dhcpcd_name}.conf":
        ensure  => file,
        owner   => 'root',
        group   => 'root',
        mode    => '0600',
        content => "# Managed by puppet\ndenyinterfaces *\n",
        notify  => Service[$dhcpcd_name],
      }
    }
  } else {
    # Purge dhcpcd
    package { [$dhcpcd_name, $dhcpcd_base_package]:
      ensure  => purged,
      require => Package[$ifupdown_package],
    }
  }

  # Try to get network configurator
  case $configurator_package {
    'netplan.io': {
      package { 'netplan.io':
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
      }
    }
    default: {
      package { 'netplan.io':
        ensure => purged,
      }
    }
  }

  # Check if we need to install wireless packages
  if ($wireless_enable) {
    package { $wpasupplicant_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  } else {
    package { $wpasupplicant_package:
      ensure => purged,
    }
  }

  # Include the shared reload for direct unit-file notifications.
  if (defined(Class['basic_settings::systemd']) or $monitoring_enable) {
    include basic_settings::systemd::reload
  }

  # Check which firewall we have
  if ($firewall_package == $nftables_package or $firewall_package == $firewalld_name) {
    # Start service 
    service { $firewall_package:
      ensure  => running,
      enable  => true,
      require => Package[$firewall_package],
    }

    # Add firewall checks and failure notifications only with monitoring integration.
    if ($monitoring_enable) {
      # Share the names used by related resources and their dependencies.
      $firewall_name = 'firewall'

      # Create service check
      if ($basic_settings::monitoring::package != 'none') {
        # Use a service check for firewalld and the configuration-aware check for nftables.
        if ($firewall_package == $nftables_package) {
          # Install tools for loaded rules and the selected systemd loader inspection.
          $firewall_monitoring_packages = concat([$coreutils_package, $dash_package, 'jq', $mawk_package], $systemd_enable ? {
            true    => [$systemd_name],
            default => [],
          })
          stdlib::ensure_packages($firewall_monitoring_packages, {
            'ensure'          => 'installed',
            'install_options' => ['--no-install-recommends', '--no-install-suggests'],
          })

          # Include the firewall package after preparing the check's tool dependencies.
          $firewall_monitoring_required_packages = concat(
            $firewall_monitoring_packages,
            [$nftables_package],
          )

          # Register the check after its runtime packages.
          basic_settings::monitoring::custom { $firewall_name:
            check   => template("basic_settings/monitoring/check_${firewall_package}"),
            require => Package[$firewall_monitoring_required_packages],
          }
        } else {
          basic_settings::monitoring::service { $firewall_name:
            services => [$firewall_package],
          }
        }
      }

      # Attach firewall failure notifications only when systemd integration is available.
      if ($systemd_enable) {
        # Create drop in for firewall service
        basic_settings::systemd::drop_in { "${firewall_package}_notify_failed":
          target_unit => "${firewall_package}.service",
          unit        => {
            'OnFailure' => 'notify-failed@%i.service',
          },
          require     => Package[$firewall_package],
        }
      }
    }
  }

  # Create RX buffer script
  file { '/usr/local/sbin/rxbuffer':
    ensure => file,
    source => 'puppet:///modules/basic_settings/network/rxbuffer',
    owner  => 'root',
    group  => 'root',
    mode   => '0755', # High important
  }

  # Apply DHCP and router-advertisement policy through managed systemd network files.
  if ($systemd_enable) {
    # Apply interface policy when interfaces are selected; otherwise remove both managed network files.
    if ($interfaces_str != '') {
      # If DHCP is disabled, force system not to use DHCP
      if (!$dhcp_enable) {
        basic_settings::systemd::network { '90-dhcpc':
          interface => $interfaces_str,
          network   => {
            'DHCP' => 'no',
          },
        }
      } else {
        basic_settings::systemd::network { '90-dhcpc':
          ensure => absent,
        }
      }

      # Configure learned IPv6 prefixes when router advertisements are allowed.
      if ($ip_ra_enable) {
        # Translate the kernel's prefix-learning policy into a networkd boolean.
        $ip_learn_prefix = bool2str($basic_settings::kernel::ip_ra_learn_prefix, 'yes', 'no')
        basic_settings::systemd::network { '90-router-advertisement':
          interface      => $interfaces_str,
          ipv6_accept_ra => {
            'UseAutonomousPrefix' => $ip_learn_prefix,
            'UseOnLinkPrefix'     => $ip_learn_prefix,
          },
          network        => {
            'IPv6AcceptRA'        => 'yes',
            'LinkLocalAddressing' => 'ipv6',
          },
        }
      } else {
        basic_settings::systemd::network { '90-router-advertisement':
          interface => $interfaces_str,
          network   => {
            'IPv6AcceptRA'        => 'no',
            'LinkLocalAddressing' => 'no',
          },
        }
      }
    } else {
      basic_settings::systemd::network { ['90-dhcpc', '90-router-advertisement']:
        ensure => absent,
      }
    }

    # Share the names used by related resources and their dependencies.
    $dbus_name = 'dbus'
    $firewall_networkd_dispatcher_file_title = 'firewall_networkd_dispatcher'
    $networkd_dispatcher_name = 'networkd-dispatcher'
    $resolved_settings_drop_in = 'resolved_settings'
    $systemd_networkd = 'systemd-networkd'
    $systemd_resolved_name = 'systemd-resolved'

    # Set networkd rules
    $networkd_rules = [
      "-a always,exit -F arch=b32 -F path=/etc/${networkd_dispatcher_name} -F perm=wa -F key=${audit_key}",
      "-a always,exit -F arch=b64 -F path=/etc/${networkd_dispatcher_name} -F perm=wa -F key=${audit_key}",
    ]

    # Install package
    package { $networkd_dispatcher_name:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Package[$ifupdown_package],
    }

    # Set script that's set the firewall
    if ($firewall_command != '') {
      file { $firewall_networkd_dispatcher_file_title:
        ensure  => file,
        path    => "/etc/${networkd_dispatcher_name}/routable.d/${firewall_package}",
        owner   => 'root',
        group   => 'root',
        mode    => '0755',
        content => "#!/bin/sh\n\ntest -r ${firewall_path} && ${firewall_command}\n\nexit 0\n",
        require => Package[$firewall_package],
      }
    } else {
      # Remove firewall package
      case $firewall_package {
        $nftables_package, $firewalld_name: {
          file { $firewall_networkd_dispatcher_file_title:
            ensure  => absent,
            path    => "/etc/${networkd_dispatcher_name}/routable.d/${iptables_name}",
            require => Package[$firewall_package],
          }
        }
        default: {
          # Other firewall selections do not need these implementation-specific resources.
        }
      }
    }

    # Create RX buffer script
    file { "/etc/${networkd_dispatcher_name}/routable.d/rxbuffer":
      ensure  => file,
      content => template('basic_settings/network/rxbuffer'),
      owner   => 'root',
      group   => 'root',
      mode    => '0755', # High important,
      require => [
        Package[$networkd_dispatcher_name],
        File['/usr/local/sbin/rxbuffer'],
      ],
    }

    # Check if systemd resolved package exists
    case $facts['os']['name'] {
      'Ubuntu': {
        # Select the separate systemd-resolved package for Ubuntu 24.04.
        $os_version = $facts['os']['release']['major']
        if ($os_version == '24.04') {
          # Manage the separate resolver package on Ubuntu 24.04.
          $systemd_resolved_package = true
        } else {
          # Omit the separate resolver package on the other Ubuntu release paths.
          $systemd_resolved_package = false
        }
      }
      default: {
        # Manage the separate resolver package on the default distribution path.
        $systemd_resolved_package = true
      }
    }

    # Set settings
    $systemd_resolved_settings = {
      'Cache'         => 'yes',
      'DNSOverTLS'    => 'opportunistic',
      'DNSSEC'        => $dns_dnssec,
      'FallbackDNS'   => join($dns_fallback, ' '),
      'LLMNR'         => 'no',
      'MulticastDNS'  => 'no',
      'ReadEtcHosts'  => 'yes',
    }

    # Manage the same services for both resolver package layouts.
    $networkd_services = [
      "${systemd_networkd}.service",
      "${systemd_resolved_name}.service",
      "${networkd_dispatcher_name}.service",
    ]

    # Check if we need to install a systemd resolved package or if it's all built-in
    if ($systemd_resolved_package) {
      # Share the names used by related resources and their dependencies.
      $dns_root_data_package = 'dns-root-data'
      $dnssec_trust_anchors = 'dnssec-trust-anchors'

      # Keep policy flags last even when caller options contain duplicate or conflicting flags.
      package { [$dns_root_data_package, $systemd_resolved_name]:
        ensure          => installed,
        install_options => concat($install_options, ['--no-install-recommends', '--no-install-suggests']),
      }

      # Ensure that networkd services is always running
      service { $networkd_services:
        ensure  => running,
        enable  => true,
        require => Package[$networkd_dispatcher_name, $systemd_name, $systemd_resolved_name],
      }

      # Create drop in for systemd resolved service
      basic_settings::systemd::drop_in { $resolved_settings_drop_in:
        target_unit => 'resolved.conf',
        path        => "/etc/${systemd_name}",
        resolve     => $systemd_resolved_settings,
        require     => Package[$systemd_resolved_name],
      }

      # Preserve the trust-anchor recovery permissions while allowing the resolver to traverse the directory.
      file { "/etc/${dnssec_trust_anchors}.d":
        ensure => directory,
        owner  => 'root',
        group  => 'root',
        mode   => '0775',
        notify => Service["${systemd_resolved_name}.service"],
      }

      # Follow the package-owned trust anchors without managing their contents.
      file { "/etc/${dnssec_trust_anchors}.d/root.positive":
        ensure  => link,
        owner   => 'root',
        group   => 'root',
        target  => '/usr/share/dns/root.ds',
        require => [
          Package[$dns_root_data_package],
          File["/etc/${dnssec_trust_anchors}.d"],
        ],
        notify  => Service["${systemd_resolved_name}.service"],
      }
    } else {
      # Ensure that networkd services is always running
      service { $networkd_services:
        ensure  => running,
        enable  => true,
        require => Package[$networkd_dispatcher_name, $systemd_name],
      }

      # Create drop in for systemd resolved service
      basic_settings::systemd::drop_in { $resolved_settings_drop_in:
        target_unit => 'resolved.conf',
        path        => "/etc/${systemd_name}",
        resolve     => $systemd_resolved_settings,
      }
    }

    # Get service list
    if ($dhcp_state) {
      # Include the DHCP client in the services required for automatic network configuration.
      $services = [
        $dhcpcd_name,
        $lldpd_name,
        $systemd_networkd,
        $systemd_resolved_name,
        $networkd_dispatcher_name,
      ]
    } else {
      # Monitor network services without a DHCP client for static configuration.
      $services = [
        $lldpd_name,
        $systemd_networkd,
        $systemd_resolved_name,
        $networkd_dispatcher_name,
      ]
    }

    # Create symlink to network service
    if (defined(Package[$dbus_name])) {
      file { "/usr/lib/${systemd_name}/system/${dbus_name}-org.freedesktop.network1.service":
        ensure  => 'link',
        owner   => 'root',
        group   => 'root',
        target  => "/usr/lib/${systemd_name}/system/${systemd_networkd}.service",
        notify  => Exec["${systemd_name}_daemon_reload"],
        require => Package[$dbus_name],
      }
    }
  } else {
    # Keep legacy network services without networkd audit rules when systemd is unavailable.
    $networkd_rules = []
    $services = [$dhcpcd_name, $lldpd_name]
  }

  # Enable lldpd service
  service { $lldpd_name:
    ensure  => true,
    enable  => true,
    require => Package[$lldpd_name],
  }

  # Create lldpd config file
  file { "/etc/${lldpd_name}.conf":
    ensure  => file,
    content => template('basic_settings/network/lldpd'),
    owner   => "_${lldpd_name}",
    group   => "_${lldpd_name}",
    mode    => '0600',
    notify  => Service[$lldpd_name],
    require => Package[$lldpd_name],
  }

  # Create service check
  if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
    # Select the process inspector used by the rendered check.
    $monitoring_packages = concat([
      $coreutils_package,
      $dash_package,
      'grep',
      $mawk_package,
      'sed',
    ], $systemd_enable ? {
      true    => [$systemd_name],
      default => ['procps'],
    })
    stdlib::ensure_packages($monitoring_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Escape the selected service list as one argument for the network check.
    $service_str = join($services, ' ')

    # The monitoring template inserts these lists as shell words without evaluating their contents.
    $service_str_shell = stdlib::shell_escape($service_str)
    $interfaces_str_shell = stdlib::shell_escape($interfaces_str)
    basic_settings::monitoring::custom { $audit_key:
      check    => template('basic_settings/monitoring/check_network'),
      interval => 600, # 10 minutes
      require  => Package[$monitoring_packages],
    }
  }

  # Setup audit rules
  if (defined(Package['auditd'])) {
    # Exclude executables already covered by the root audit rules.
    $suspicious_filter = $suspicious_packages - $suspicious_packages_root
    basic_settings::security::audit { $audit_key:
      rules                    => $networkd_rules,
      rule_suspicious_packages => $suspicious_filter,
      order                    => 20,
    }

    # Retain login attribution when auditing privileged network tools.
    basic_settings::security::audit { "${audit_key}-root":
      rule_suspicious_packages => $suspicious_packages_root,
      rule_options             => ['-F auid!=unset'],
      order                    => 20,
    }
  }
}
