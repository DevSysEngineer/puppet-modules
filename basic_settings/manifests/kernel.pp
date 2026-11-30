# @summary Applies kernel, boot, sysctl, CPU, USB, and hardware hardening settings.
#
# This class manages kernel-related packages and configuration for Debian and Ubuntu servers. It owns sysctl files,
# bootloader configuration, optional hugepage setup, kernel lockdown, MGLRU, TCP tuning, selected hardware tools,
# guest-agent packages, USB monitoring input, and audit rules for kernel-sensitive commands. Several settings directly
# affect boot behavior and should be changed only after validating the target hardware and virtualization platform.
#
# @example Use the default hardened kernel profile
#   include basic_settings::kernel
#
# @example Enable hugepages and use an explicit lockdown mode
#   class { 'basic_settings::kernel':
#     hugepages         => 1024,
#     security_lockdown => 'integrity',
#   }
#
# @param antivirus_package
#   Optional antivirus integration name. Some values loosen lockdown behavior where the antivirus package needs kernel
#   access.
#
# @param bootloader
#   Bootloader family to manage. The default is `grub`; unsupported values skip bootloader-specific management.
#
# @param connection_max
#   Connection backlog value used by sysctl templates and by consumers that inherit kernel connection limits. The
#   default is 4096.
#
# @param cpu_governor
#   CPU governor policy used for physical hosts. The default is `performance`.
#
# @param flavor
#   Selects auto, generic, raspi or nvidia. Auto follows the running suffix: -generic and -raspi select their
#   profiles; every other suffix, including -nvidia, leaves kernel packages unselected. Other kernel-class settings
#   still apply. Explicit choices work before reboot.
#   Generic installs linux-generic and removes raspi metapackages; on Ubuntu other than 26.04 it also installs
#   release-specific generic HWE image and headers. Raspi installs linux-raspi and removes generic metapackages.
#   Nvidia requires Ubuntu 24.04 with Facter architecture arm64 or aarch64; unsupported selection fails compilation.
#   Without version it installs linux-nvidia-hwe-24.04 and linux-tools-nvidia-hwe-24.04 from Ubuntu sources,
#   retaining linux-tools-common and existing generic kernels. This choice supplies no NVIDIA repository,
#   GPU driver, CUDA, boot-entry selection or reboot. Verify boot configuration and reboot manually after checking
#   the package plan.
#   With bootloader => 'grub', the nvidia profile adds initcall_blacklist=tegra234_cbb_init,power_wrap_init to
#   GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub. Changes run update-grub and take effect after a manual reboot.
#   Recovery entries retain their empty extra command line. Other profiles omit the blacklist when managing GRUB.
#
# @param guest_agent_enable
#   Installs the detected VM guest agent when `true`; purges it when `false`.
#
# @param hardware_passthrough
#   Overrides whether firmware and hardware-passthrough tooling is managed.
#   `undef` enables it on physical hosts and disables it on virtual machines.
#
# @param hugepages
#   Number of hugepages to configure. Values greater than zero create the `hugetlb` group and related systemd/sysctl
#   handling.
#
# @param install_options
#   Additional APT options; an empty array adds no caller options. Mandatory no-recommends and no-suggests flags are
#   appended without deduplication so they remain effective.
#
# @param ip_forwarding
#   Enables host unicast forwarding for the families selected by ip_version. The default false disables forwarding.
#   With true, ip_version => 'all' forwards IPv4 and IPv6; ip_version => '4' forwards only IPv4 and omits IPv6 sysctls.
#   Manages net.ipv4.ip_forward and net.ipv4.conf.default.forwarding, plus IPv6 all/default.forwarding, in
#   /etc/sysctl.d/90-network.conf before network hardening. Changes notify the refresh-only
#   Exec['kernel_sysctl_reload']; the existing sysctl boot loader restores the persisted configuration.
#   The consumer owns firewall rules and activation ordering. Forwarding does not grant a firewall permit,
#   enable a disabled IP family or restart Docker. docker_enable and Docker declaration order do not select forwarding.
#   Existing multicast and Router Advertisement policy is retained.
#
# @param ip_ra_enable
#   Controls IPv6 router advertisement handling in generated sysctl and network defaults.
#
# @param ip_ra_learn_prefix
#   Controls whether router-advertised prefixes are learned when RA support is active.
#
# @param ip_regdom
#   Wireless regulatory domain used by kernel templates. The default is `NL`.
#
# @param ip_version
#   Selects IPv4-only (`4`) or dual-stack (`all`) behavior for kernel and network templates.
#
# @param memory_available_profiles
#   Optional MemAvailable threshold profiles for memory-pressure monitoring.
#   `undef` resolves to the built-in RAM profile list. Each profile hash accepts `max_ram`, `warning`, and `critical`;
#   the final profile uses `max_ram => undef` as the open-ended fallback. The generated check validates profile syntax,
#   size values, and threshold ordering at runtime.
#
# @param mglru_enable
#   Controls Multi-Gen LRU. `true` uses the default `min_ttl_ms` of 1000, `false` disables MGLRU, and an integer sets a
#   custom `min_ttl_ms`.
#
# @param mptcp_enable
#   Allows new Multipath TCP sockets when true; false writes net.mptcp.enabled=0 in /etc/sysctl.d/90-network.conf.
#   Changes notify the existing sysctl reload and persist across boot. The setting applies only to Puppet's network
#   namespace; manage other namespaces separately. Existing sockets are not closed and applications are not
#   restarted by this setting. Restart affected applications after disabling MPTCP. Declare this class before Nginx
#   vhosts so they omit multipath when false, including requests from application wrappers.
#
# @param network_mode
#   Kernel network hardening mode consumed by the sysctl templates.
#
# @param ram_disk_package
#   Selects the initramfs implementation to install and retain. Valid values are `initramfs` and `dracut`.
#
# @param security_lockdown
#   Requests kernel lockdown: true selects integrity, false selects none and a string supplies an explicit mode.
#   Secure Boot raises none to integrity. Without Secure Boot, ESET or an enabled detected VM guest agent overrides
#   the request to none. Verify the chosen mode against the host boot and compatibility requirements.
#
# @param swap_free_profiles
#   Optional SwapFree threshold profiles for memory-pressure monitoring. `undef` resolves to the built-in swap profile
#   list. Each profile hash accepts `max_swap`, `warning`, and `critical`; the final profile uses `max_swap => undef` as
#   the open-ended fallback. The generated check validates profile syntax, size values, and threshold ordering at
#   runtime.
#
# @param tcp_congestion_control
#   TCP congestion-control mode. The `bbr` value writes the BBR sysctl snippet when kernel support is present; other
#   values remove that snippet.
#
# @param tcp_fastopen
#   TCP Fast Open sysctl value used by kernel templates and consumers. The default is 3.
#
# @param usb_any_requirements
#   USB monitoring entries where any one matching device satisfies the requirement.
#
# @param usb_expected
#   USB monitoring entries expected to be present.
#
# @param usb_whitelist
#   USB monitoring entries allowed without raising an unauthorized-device alert.
#
# @param version
#   Optional full kernel release, for example 7.0.0-1019-nvidia; used only with flavor        => 'nvidia'.
#   Selects linux-image-<release>, linux-modules-<release>, linux-headers-<release> and linux-tools-<release> instead
#   of the HWE metapackages. All four packages must exist in the configured APT sources; no fallback is used.
#   Undef selects the HWE metapackages. Empty strings are invalid. Existing kernels and HWE metapackages are not
#   removed or held; installed metapackages can still pull in newer kernels. This selects package names, not a
#   Debian package version or a boot entry. Changing or clearing the value retains previously installed packages.
#
# @api public
class basic_settings::kernel (
  Optional[String]                           $antivirus_package         = undef,
  String                                     $bootloader                = 'grub',
  Integer                                    $connection_max            = 4096,
  String                                     $cpu_governor              = 'performance',
  Enum['auto', 'generic', 'raspi', 'nvidia'] $flavor                    = 'auto',
  Boolean                                    $guest_agent_enable        = false,
  Optional[Boolean]                          $hardware_passthrough      = undef,
  Integer                                    $hugepages                 = 0,
  Array                                      $install_options           = [],
  Boolean                                    $ip_forwarding             = false,
  Boolean                                    $ip_ra_enable              = true,
  Boolean                                    $ip_ra_learn_prefix        = true,
  String                                     $ip_regdom                 = 'NL',
  Enum['all', '4']                           $ip_version                = 'all',
  Optional[Array[Hash]]                      $memory_available_profiles = undef,
  Variant[Boolean, Integer[0]]               $mglru_enable              = true,
  Boolean                                    $mptcp_enable              = true,
  String                                     $network_mode              = 'strict',
  Enum['initramfs', 'dracut']                $ram_disk_package          = 'initramfs',
  Variant[Boolean, String]                   $security_lockdown         = true,
  Optional[Array[Hash]]                      $swap_free_profiles        = undef,
  String                                     $tcp_congestion_control    = 'brr',
  Integer                                    $tcp_fastopen              = 3,
  Array                                      $usb_any_requirements      = [],
  Array                                      $usb_expected              = [],
  Array                                      $usb_whitelist             = [],
  Optional[String[1]]                        $version                   = undef,
) {
  # Set variables
  $os_name = $facts['os']['name'];
  $os_version = $facts['os']['release']['major']

  # Share the names used by related resources and their dependencies.
  $resource_prefix = 'kernel'

  # Match the detected kernel and OS against the package selection below.
  $generic_kernel_flavor = 'generic'
  $nvidia_kernel_flavor = 'nvidia'
  $raspi_kernel_flavor = 'raspi'
  $ubuntu_os_name = 'Ubuntu'

  # Detect the currently running kernel without changing legacy automatic behavior.
  $detected_kernel_type = $facts['kernelrelease'] ? {
    /-raspi$/   => $raspi_kernel_flavor,
    /-generic$/ => $generic_kernel_flavor,
    default     => 'other',
  }

  # Use the selected kernel flavor even before the first reboot.
  $selected_flavor = $flavor ? {
    'auto'  => $detected_kernel_type,
    default => $flavor,
  }

  # Apply the profile only when the selected kernel's platform prerequisite is satisfied.
  if ($selected_flavor != $nvidia_kernel_flavor or (
      $os_name == $ubuntu_os_name and $os_version == '24.04' and $facts['os']['architecture'] in ['aarch64', 'arm64']
  )) {
    # Share the names used by related resources and their dependencies.
    $amd_cpu_vendor = 'amd'
    $bbr = 'bbr'
    $coreutils_package = 'coreutils'
    $dash_package = 'dash'
    $dev_hugepages_mount = 'dev-hugepages.mount'
    $dracut_core_package = 'dracut-core'
    $dracut_package = 'dracut'
    $fwupd_name = 'fwupd'
    $fwupd_signed_package = 'fwupd-signed'
    $grub2_common_package = 'grub2-common'
    $hugetlb_group = 'hugetlb'
    $hugetlb_hugepages_drop_in = 'hugetlb_hugepages'
    $initramfs_tools_bin_package = 'initramfs-tools-bin'
    $initramfs_tools_core_package = 'initramfs-tools-core'
    $initramfs_tools_package = 'initramfs-tools'
    $intel_cpu_vendor = 'intel'
    $mglru_name = 'kernel_mglru'
    $sysctl_reload_exec = 'kernel_sysctl_reload'
    $transparent_hugepage_name = 'kernel_transparent_hugepage'
    $libhugetlbfs_bin_package = 'libhugetlbfs-bin'
    $linux_generic_package = 'linux-generic'
    $linux_raspi_package = 'linux-raspi'
    $linux_tools = 'linux-tools'
    $sed_package = 'sed'
    $systemd_boot_package = 'systemd-boot'
    $systemd_package = 'systemd'
    $tcp_congestion_control_name = 'tcp_congestion_control'

    # Detect systemd integration independently of the selected kernel flavor.
    $systemd_enable = defined(Package[$systemd_package])

    # Serialize configured USB filters as literal shell words before rendering the monitoring assignments.
    $usb_whitelist_shell = stdlib::shell_escape(join($usb_whitelist, ' '))
    $usb_expected_shell = stdlib::shell_escape(join($usb_expected, ' '))
    $usb_any_requirements_shell = stdlib::shell_escape(join($usb_any_requirements, ' '))

    # Resolve the built-in MemAvailable profile list only when no caller overrides it.
    $memory_available_profiles_correct = $memory_available_profiles ? {
      undef   => [
        { 'max_ram' => '4GB', 'warning' => '768MB', 'critical' => '384MB' },
        { 'max_ram' => '8GB', 'warning' => '1024MB', 'critical' => '512MB' },
        { 'max_ram' => '16GB', 'warning' => '1536MB', 'critical' => '768MB' },
        { 'max_ram' => '32GB', 'warning' => '2048MB', 'critical' => '1024MB' },
        { 'max_ram' => '64GB', 'warning' => '3072MB', 'critical' => '1536MB' },
        { 'max_ram' => undef, 'warning' => '4096MB', 'critical' => '2048MB' },
      ],
      default => $memory_available_profiles,
    }

    # Serialize profile hashes into a compact shell list; the monitoring check validates sizes and ordering at runtime.
    $memory_available_profile_specs = $memory_available_profiles_correct.map |$profile| {
      # Represent omitted memory-profile limits as empty fields for the check configuration.
      $memory_profile_max = $profile['max_ram'] ? {
        undef   => '',
        default => $profile['max_ram'],
      }
      $memory_profile_warning = $profile['warning'] ? {
        undef   => '',
        default => $profile['warning'],
      }
      $memory_profile_critical = $profile['critical'] ? {
        undef   => '',
        default => $profile['critical'],
      }

      "${memory_profile_max}|${memory_profile_warning}|${memory_profile_critical}"
    }
    $memory_available_profiles_spec = join($memory_available_profile_specs, ',')
    $memory_available_profiles_spec_shell = stdlib::shell_escape($memory_available_profiles_spec)

    # Resolve the built-in SwapFree profile list only when no caller overrides it.
    $swap_free_profiles_correct = $swap_free_profiles ? {
      undef   => [
        { 'max_swap' => '1GB', 'warning' => '128MB', 'critical' => '32MB' },
        { 'max_swap' => '2GB', 'warning' => '256MB', 'critical' => '64MB' },
        { 'max_swap' => '4GB', 'warning' => '512MB', 'critical' => '128MB' },
        { 'max_swap' => undef, 'warning' => '1024MB', 'critical' => '256MB' },
      ],
      default => $swap_free_profiles,
    }

    # Serialize swap profile hashes into a compact shell list; the monitoring check validates sizes and ordering at runtime.
    $swap_free_profile_specs = $swap_free_profiles_correct.map |$profile| {
      # Represent omitted swap-profile limits as empty fields for the check configuration.
      $swap_profile_max = $profile['max_swap'] ? {
        undef   => '',
        default => $profile['max_swap'],
      }
      $swap_profile_warning = $profile['warning'] ? {
        undef   => '',
        default => $profile['warning'],
      }
      $swap_profile_critical = $profile['critical'] ? {
        undef   => '',
        default => $profile['critical'],
      }

      "${swap_profile_max}|${swap_profile_warning}|${swap_profile_critical}"
    }
    $swap_free_profiles_spec = join($swap_free_profile_specs, ',')
    $swap_free_profiles_spec_shell = stdlib::shell_escape($swap_free_profiles_spec)

    # Resolve MGLRU to the default min_ttl_ms, a custom min_ttl_ms, or disabled.
    $mglru_min_ttl_ms_correct = $mglru_enable ? {
      true    => 1000,
      false   => 0,
      default => $mglru_enable,
    }
    $mglru_active = $mglru_enable ? {
      false   => false,
      default => true,
    }

    # Resolve kernel lockdown to the default, an explicit value, or none for opt-out.
    $security_lockdown_default = 'integrity'
    $security_lockdown_requested = $security_lockdown ? {
      true    => $security_lockdown_default,
      false   => 'none',
      default => $security_lockdown,
    }

    # Set monitoring variables
    $monitoring_enable = defined(Class['basic_settings::monitoring'])
    if ($monitoring_enable) {
      # Route unit failures through the configured monitoring notification service.
      $unit_failure = {
        'OnFailure' => 'notify-failed@%i.service',
      }
    } else {
      # Leave unit failure hooks empty when monitoring is unavailable.
      $unit_failure = {}
    }

    # Try to get some settings
    if ($facts['is_virtual']) {
      case $facts['virtual'] {
        'vmware': {
          # Select the guest integration package for VMware.
          $guest_agent_package = 'open-vm-tools'
        }
        default: {
          # Select the guest integration package for QEMU-compatible virtualization.
          $guest_agent_package = 'qemu-guest-agent'
        }
      }

      # Check if we need extra tools for hardware passthrough
      if ($hardware_passthrough == undef) {
        # Keep hardware passthrough disabled by default in a virtual machine.
        $hardware_passthrough_correct = false
      } else {
        # Preserve the explicit hardware-passthrough setting for this guest.
        $hardware_passthrough_correct = $hardware_passthrough
      }
    } else {
      # Allow direct hardware access on physical hosts without a guest-agent package.
      $hardware_passthrough_correct = true
      $guest_agent_package = undef
    }

    # When efi, the minimal lockdown state is integrity
    if (!$facts['secure_boot_enabled']) {
      # Override some settings when we have antivirus or we are virtual machine
      case $antivirus_package {
        'eset': {
          # Relax kernel lockdown for the selected ESET integration.
          $security_lockdown_correct = 'none'
        }
        default: {
          # Relax lockdown for an enabled guest agent that needs the selected platform integration.
          if ($guest_agent_enable and $guest_agent_package != undef) {
            # Relax kernel lockdown for the enabled guest-agent integration.
            $security_lockdown_correct = 'none'
          } else {
            # Retain the requested lockdown mode when no compatibility override is needed.
            $security_lockdown_correct = $security_lockdown_requested
          }
        }
      }
    } elsif ($security_lockdown_requested != 'none') {
      # Retain the requested lockdown mode when no compatibility override is needed.
      $security_lockdown_correct = $security_lockdown_requested
    } else {
      # Keep integrity lockdown when Secure Boot prevents disabling it.
      $security_lockdown_correct = $security_lockdown_default
    }

    # Get IP versions
    case $ip_version {
      '4': {
        # Limit generated network settings to IPv4.
        $ip_version_v4 = true
        $ip_version_v6 = false
      }
      default: {
        # Generate settings for both IPv4 and IPv6.
        $ip_version_v4 = true
        $ip_version_v6 = true
      }
    }

    # Use the same forwarding value for global settings and new interfaces; ip_version controls family availability.
    $ip_forwarding_value = bool2str($ip_forwarding, '1', '0')

    # Render an explicit sysctl value so disabling MPTCP also replaces an earlier enabled setting.
    $mptcp_value = bool2str($mptcp_enable, '1', '0')

    # Supply the interpreters and tools used by kernel commands and their guards.
    $command_packages = [
      'bash',
      $coreutils_package,
      $dash_package,
      'grep',
      'procps',
      $sed_package,
      'util-linux',
    ]
    stdlib::ensure_packages($command_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Retain the other kernel inspection tools without coupling them to command execution.
    stdlib::ensure_packages(['findutils', 'lsb-release', 'lsof', 'kmod', 'usbutils'], {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    $systemd_packages = concat($command_packages, [$systemd_package])

    # Guards run before their command, so the same runtime ordering applies to every kernel exec.
    Exec {
      require => Package[$command_packages],
    }

    # Install extra packages when Ubuntu
    case $selected_flavor {
      $generic_kernel_flavor: {
        # Install generic kernel
        package { $linux_generic_package:
          ensure          => installed,
          install_options => ['--no-install-recommends', '--no-install-suggests'],
        }

        # Remove raspi kernel
        package { [
            $linux_raspi_package,
            'linux-image-raspi',
            'linux-headers-raspi',
          ]:
            ensure  => purged,
            require => Package[$linux_generic_package],
        }

        # Install generic HWE kernel
        if ($os_name == $ubuntu_os_name and $os_version != '26.04') {
          package { [
              "linux-image-generic-hwe-${os_version}",
              "linux-headers-generic-hwe-${os_version}",
            ]:
              ensure          => installed,
              install_options => ['--no-install-recommends', '--no-install-suggests'],
          }
        }
      }
      $raspi_kernel_flavor: {
        # Install raspi kernel
        package { $linux_raspi_package:
          ensure          => installed,
          install_options => ['--no-install-recommends', '--no-install-suggests'],
        }

        # Remove generic kernel
        package { [
            $linux_generic_package,
            'linux-image-generic',
            'linux-headers-generic',
          ]:
            ensure          => purged,
            install_options => ['--no-install-recommends', '--no-install-suggests'],
            require         => Package[$linux_raspi_package],
        }
      }
      $nvidia_kernel_flavor: {
        # Share the selected package names with the caller's APT-refresh ordering.
        $nvidia_kernel_packages = $version ? {
          undef   => [
            "linux-${nvidia_kernel_flavor}-hwe-24.04",
            "${linux_tools}-${nvidia_kernel_flavor}-hwe-24.04",
          ],
          default => [
            "linux-image-${version}",
            "linux-modules-${version}",
            "linux-headers-${version}",
            "${linux_tools}-${version}",
          ],
        }

        # Install the NVIDIA kernel and tools while retaining existing generic kernels for recovery.
        package { $nvidia_kernel_packages:
          ensure          => installed,
          install_options => concat($install_options, ['--no-install-recommends', '--no-install-suggests']),
        }
      }
      default: {
        # Other kernel selections do not require a specialized kernel package.
      }
    }

    # Create group for hugetlb only when hugepages is given
    if ($systemd_enable and $hugepages > 0) {
      # Set variable
      $hugepages_shm_group = 7000

      # Install libhugetlbfs package
      package { $libhugetlbfs_bin_package:
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
      }

      # Remove group
      group { $hugetlb_group:
        ensure  => present,
        gid     => $hugepages_shm_group,
        require => Package[$libhugetlbfs_bin_package],
      }

      # Create drop in for dev-hugepages mount
      basic_settings::systemd::drop_in { $hugetlb_hugepages_drop_in:
        target_unit => $dev_hugepages_mount,
        mount       => {
          'Options' => "mode=1770,gid=${hugepages_shm_group}",
        },
        require     => Group[$hugetlb_group],
      }

      # Use the service names consistently in configuration and resource references.
      $dev_hugepages_shmmax_name = 'dev-hugepages-shmmax'

      # Create systemd service. Keep /dev visible because hugeadm may inspect the hugetlbfs mount at /dev/hugepages.
      basic_settings::systemd::service { $dev_hugepages_shmmax_name:
        description => 'Hugespages recommended shmmax service',
        service     => {
          'ExecStart'               => '/usr/bin/hugeadm --set-recommended-shmmax',
          'LockPersonality'         => 'true',
          'MemoryDenyWriteExecute'  => 'true',
          'NoNewPrivileges'         => 'true',
          'PrivateTmp'              => 'true',
          'ProtectClock'            => 'true',
          'ProtectHome'             => 'true',
          'ProtectHostname'         => 'true',
          'ProtectKernelLogs'       => 'true',
          'ProtectSystem'           => 'full',
          'RestrictSUIDSGID'        => 'true',
          'SystemCallArchitectures' => 'native',
          'Type'                    => 'oneshot',
          'UMask'                   => '0077',
        },
        unit        => stdlib::merge($unit_failure, {
            'Requires' => $dev_hugepages_mount,
            'After'    => $dev_hugepages_mount,
        }),
        install     => {
          'WantedBy' => $dev_hugepages_mount,
        },
      }

      # Reload sysctl deamon
      exec { $sysctl_reload_exec:
        command     => "/usr/bin/bash -c \"/usr/bin/systemctl start ${dev_hugepages_shmmax_name}.service && /usr/sbin/sysctl --system\"",
        refreshonly => true,
        require     => Package[$systemd_packages],
      }
    } else {
      # Set variable
      $hugepages_shm_group = 0

      # Install libhugetlbfs package
      package { $libhugetlbfs_bin_package:
        ensure => purged,
      }

      # Remove group
      group { $hugetlb_group:
        ensure  => absent,
        require => Package[$libhugetlbfs_bin_package],
      }

      # Remove drop in for dev-hugepages mount
      if (defined(Package[$systemd_package])) {
        basic_settings::systemd::drop_in { $hugetlb_hugepages_drop_in:
          ensure      => absent,
          target_unit => $dev_hugepages_mount,
          require     => Group[$hugetlb_group],
        }
      }

      # Reload sysctl deamon
      exec { $sysctl_reload_exec:
        command     => '/usr/sbin/sysctl --system',
        refreshonly => true,
      }
    }

    # Keep the existing package cleanup outside the NVIDIA tool dependency.
    $unnecessary_packages = [
      'apport',
      'installation-report',
      'pemmican-common',
      'plymouth',
      'thermald',
      'upower',
    ]

    # NVIDIA kernel tools require linux-tools-common.
    $unnecessary_kernel_tools = $selected_flavor ? {
      $nvidia_kernel_flavor => [],
      default  => ["${linux_tools}-common"],
    }
    $packages_to_purge = concat($unnecessary_packages, $unnecessary_kernel_tools)

    # Purge the selected cleanup packages without removing NVIDIA tool dependencies.
    package { $packages_to_purge:
      ensure => purged,
    }

    # Create sysctl config
    file { '/etc/sysctl.conf':
      ensure  => file,
      content => template('basic_settings/kernel/sysctl.conf'),
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
      notify  => Exec[$sysctl_reload_exec],
    }

    # Create sysctl config
    file { '/etc/sysctl.d':
      ensure  => directory,
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
      force   => true,
      purge   => true,
      recurse => true,
      notify  => Exec[$sysctl_reload_exec],
    }

    # Create sysctl network config
    file { '/etc/sysctl.d/90-network.conf':
      ensure  => file,
      content => template('basic_settings/kernel/sysctl/network.conf'),
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
      notify  => Exec[$sysctl_reload_exec],
    }

    # Create sysctl memory config
    file { '/etc/sysctl.d/90-memory.conf':
      ensure  => file,
      content => template('basic_settings/kernel/sysctl/memory.conf'),
      owner   => 'root',
      group   => 'root',
      mode    => '0600',
      notify  => Exec[$sysctl_reload_exec],
    }

    # Create symlink
    file { '/etc/sysctl.d/99-sysctl.conf':
      ensure => 'link',
      owner  => 'root',
      group  => 'root',
      target => '/etc/sysctl.conf',
      force  => true,
      notify => Exec[$sysctl_reload_exec],
    }

    # Set apparmor state
    if (defined(Package['apparmor'])) {
      # Enable AppArmor in the kernel command line when its package is declared.
      $apparmor_enable = true
    } else {
      # Disable AppArmor in the kernel command line when its package is not declared.
      $apparmor_enable = false
    }

    # Get CPU processor
    if (empty($facts['processors']['models'])) {
      # Use an empty CPU description when the model fact is unavailable.
      $cpu_processor = ''
    } else {
      # Use the first processor model to identify the CPU family.
      $cpu_processor = $facts['processors']['models'][0]
    }

    # Set CPU manufacturer
    if ($cpu_processor =~ 'AMD') {
      # Select AMD-specific CPU tuning.
      $cpu_manufacturer = $amd_cpu_vendor
    } elsif ($cpu_processor =~ 'Intel') {
      # Select Intel-specific CPU tuning.
      $cpu_manufacturer = $intel_cpu_vendor
    } else {
      # Leave the CPU family unset when no known vendor matches.
      $cpu_manufacturer = undef
    }

    # Set CPU settings
    if (!$facts['is_virtual']) {
      # Get settings
      $cpu_governor_correct = $cpu_governor
      case $cpu_governor_correct {
        'performance': {
          case $cpu_manufacturer {
            $amd_cpu_vendor, $intel_cpu_vendor: {
              # Apply the physical-host performance profile for supported AMD and Intel CPUs.
              $cpu_boost = 1
              $cpu_idle_max_cstate = 1
              $cpu_pstate = 'passive'
            }
            default: {
              # Leave performance overrides unset for an unrecognized CPU family.
              $cpu_boost = undef
              $cpu_idle_max_cstate = undef
              $cpu_pstate = undef
            }
          }
        }
        default: {
          # Leave performance-specific overrides unset for the other CPU governors.
          $cpu_boost = undef
          $cpu_idle_max_cstate = undef
          $cpu_pstate = undef
        }
      }

      # Check if boot value is given
      if ($cpu_boost != undef) {
        # Escape the CPU boost value before embedding it in the guard script.
        $cpu_boost_shell = stdlib::shell_escape($cpu_boost)
        $cpu_boost_check_script = "if [ ! -f /sys/devices/system/cpu/cpufreq/boost ]; then exit 1; fi; if [ \$(/usr/bin/cat /sys/devices/system/cpu/cpufreq/boost) -eq ${cpu_boost_shell} ]; then exit 1; else exit 0; fi" # lint:ignore:140chars

        # Run the POSIX guard and redirection in the resource's shell.
        exec { "${resource_prefix}_cpu_boost":
          provider => shell,
          command  => 'printf "%s\n" 1 > /sys/devices/system/cpu/cpufreq/boost',
          onlyif   => $cpu_boost_check_script,
        }
      }
    } else {
      # Set some settings
      $cpu_governor_corect = undef
      $cpu_boost = undef
      $cpu_idle_max_cstate = undef
      $cpu_pstate = undef
    }

    # Check if we have hardware that is passthrough
    if ($hardware_passthrough_correct) {
      # Install firmware packages
      if ($facts['secure_boot_enabled']) {
        package { [$fwupd_name, $fwupd_signed_package]:
          ensure          => installed,
          install_options => ['--no-install-recommends', '--no-install-suggests'],
        }
      } else {
        package { $fwupd_name:
          ensure          => installed,
          install_options => ['--no-install-recommends', '--no-install-suggests'],
        }
      }

      # Set fwupd-refresh
      service { "${fwupd_name}-refresh.timer":
        ensure  => true,
        enable  => true,
        require => Package[$fwupd_name],
      }
    } else {
      # Remove firmware packages
      package { [$fwupd_name, $fwupd_signed_package, 'rpi-eeprom-update']:
        ensure => purged,
      }
    }

    # Share the dracut package set between installation, rebuild ordering and removal.
    $dracut_packages = [$dracut_package, $dracut_core_package]

    # Install ram disk package
    case $ram_disk_package {
      $dracut_package: {
        # Install packages
        $ram_disk_require = $dracut_packages
        package { $dracut_packages:
          ensure          => installed,
          install_options => ['--no-install-recommends', '--no-install-suggests'],
        }

        # Remove unused packages
        package {[
            $initramfs_tools_package,
            $initramfs_tools_bin_package,
            $initramfs_tools_core_package,
          ]:
            ensure  => purged,
            require => Package[$dracut_core_package],
        }
      }
      'initramfs': {
        # Build the related settings from their shared names.
        $dhcpcd_base = 'dhcpcd-base'

        # Install packages
        if ($os_name == $ubuntu_os_name) {
          # Use the Ubuntu 24.04 initramfs dependency set for that release.
          if ($os_version == '24.04') {
            # Include the split initramfs binary package in Ubuntu 24.04 rebuild ordering.
            $ram_disk_require = [
              $dhcpcd_base,
              $initramfs_tools_package,
              $initramfs_tools_bin_package,
              $initramfs_tools_core_package,
            ]
            package { $ram_disk_require:
              ensure          => installed,
              install_options => ['--no-install-recommends', '--no-install-suggests'],
            }
          } else {
            # Order initramfs rebuilds after the DHCP helper and core initramfs packages.
            $ram_disk_require = [
              $dhcpcd_base,
              $initramfs_tools_package,
              $initramfs_tools_core_package,
            ]
            package { $ram_disk_require:
              ensure          => installed,
              install_options => ['--no-install-recommends', '--no-install-suggests'],
            }
          }
        } else {
          # Order initramfs rebuilds after the DHCP helper and core initramfs packages.
          $ram_disk_require = [
            $dhcpcd_base,
            $initramfs_tools_package,
            $initramfs_tools_core_package,
          ]
          package { $ram_disk_require:
            ensure          => installed,
            install_options => ['--no-install-recommends', '--no-install-suggests'],
          }
        }

        # Remove unused packages
        package { $dracut_packages:
          ensure  => purged,
          require => Package[$initramfs_tools_core_package],
        }
      }
      default: {
        # The public enum restricts this selector to the supported initramfs implementations.
      }
    }

    # Set boot options
    case $selected_flavor {
      $raspi_kernel_flavor: {
        file { '/boot/firmware/config.txt':
          ensure  => file,
          content => template('basic_settings/kernel/boot.txt'),
          owner   => 'root',
          group   => 'root',
          mode    => '0755', # Important
          require => Package[$ram_disk_require],
        }

        # Kernel params
        $ip_version_v6_disable = bool2str($ip_version_v6, '0', '1')
        file { '/boot/firmware/cmdline.txt':
          ensure  => file,
          content => template('basic_settings/kernel/cmdline.txt'),
          owner   => 'root',
          group   => 'root',
          mode    => '0755', # Important
          require => Package[$ram_disk_require],
        }

        # Purge bootloaders
        package { [$grub2_common_package, $systemd_boot_package]:
          ensure => purged,
        }

        # No bootloader
        $bootloader_packages = []
      }
      default: {
        # Use the same file titles when declaring and referencing managed files.
        $grub = 'grub'

        # Setup bootloader
        case $bootloader {
          $grub: {
            # Set boot loader packages
            $bootloader_packages = ["/usr/sbin/update-${grub}"]
            $grub_command_packages = concat($command_packages, [$grub2_common_package])

            # Install package
            package { $grub2_common_package:
              ensure          => installed,
              install_options => ['--no-install-recommends', '--no-install-suggests'],
              require         => Package[$initramfs_tools_core_package],
            }

            # Remove unnecessary packages
            package { $systemd_boot_package:
              ensure  => purged,
              require => Package[$grub2_common_package],
            }

            # Use the same exec titles in refresh and ordering relationships.
            $grub_update_exec = 'kernel_grub_update'

            # Reload sysctl deamon
            exec { $grub_update_exec:
              command     => "/usr/sbin/update-${grub}",
              refreshonly => true,
              require     => Package[$grub_command_packages],
            }

            # Create custom grub config
            file { "/etc/default/${grub}":
              ensure  => file,
              content => template('basic_settings/kernel/grub'),
              owner   => 'root',
              group   => 'root',
              mode    => '0600',
              notify  => Exec[$grub_update_exec],
            }
          }
          default: {
            # Avoid bootloader package dependencies when no supported bootloader is selected.
            $bootloader_packages = []
          }
        }
      }
    }

    # Create list of packages that is suspicious
    $suspicious_packages = flatten($bootloader_packages, [
      '/bin/su',
      '/usr/bin/depmod',
      '/usr/bin/kmod',
      '/usr/bin/lsmod',
      '/usr/bin/lsusb',
      '/usr/bin/usb-devices',
      '/usr/bin/usbhid-dump',
      '/usr/bin/usbreset',
      '/usr/sbin/insmod',
      '/usr/sbin/lsmod',
      '/usr/sbin/modinfo',
      '/usr/sbin/modprobe',
      '/usr/sbin/rmmod',
    ])
    $suspicious_packages_root = ['/usr/bin/kmod']

    # Setup TCP
    case $tcp_congestion_control {
      $bbr: {
        exec { $tcp_congestion_control_name:
          provider => shell,
          command  => "/usr/bin/printf \"net.core.default_qdisc=fq\\nnet.ipv4.${tcp_congestion_control_name}=${bbr}\" > /etc/sysctl.d/20-${tcp_congestion_control_name}.conf; /usr/bin/chmod 600 /etc/sysctl.d/20-${tcp_congestion_control_name}.conf; /usr/sbin/sysctl -p /etc/sysctl.d/20-${tcp_congestion_control_name}.conf", # lint:ignore:140chars
          onlyif   => [
            "test ! -f /etc/sysctl.d/20-${tcp_congestion_control_name}.conf",
            'test 4 -eq $(/usr/bin/cat /boot/config-$(/usr/bin/uname -r) | /usr/bin/grep -c -E \'CONFIG_TCP_CONG_BBR|CONFIG_NET_SCH_FQ\')',
          ], # lint:ignore:140chars
        }
      }
      default: {
        exec { $tcp_congestion_control_name:
          provider => shell,
          command  => "/usr/bin/rm /etc/sysctl.d/20-${tcp_congestion_control_name}.conf",
          onlyif   => "test -e /etc/sysctl.d/20-${tcp_congestion_control_name}.conf",
          notify   => Exec[$sysctl_reload_exec],
        }
      }
    }

    # Improve kernel I/O without storing root-exec state in a predictable /tmp path.
    $io_device_script = 'dev=$(/usr/bin/lsblk -oMOUNTPOINT,PKNAME -P -M | /usr/bin/sed -n "s/^MOUNTPOINT=\"\/\" PKNAME=\"\([^\"]*\)\".*/\1/p" | /usr/bin/sed "s/[0-9]*$//" | /usr/bin/sed -n "1p")' # lint:ignore:140chars
    $io_command_script = "${io_device_script}; [ -n \"\$dev\" ] || exit 0; [ -w \"/sys/block/\${dev}/queue/scheduler\" ] || exit 0; /usr/bin/printf %s none > \"/sys/block/\${dev}/queue/scheduler\"" # lint:ignore:140chars
    $io_check_script = "${io_device_script}; [ -n \"\$dev\" ] || exit 1; [ -r \"/sys/block/\${dev}/queue/scheduler\" ] || exit 1; if /usr/bin/grep -q '\\[none\\]' \"/sys/block/\${dev}/queue/scheduler\"; then exit 1; fi; exit 0" # lint:ignore:140chars

    # The scripts use POSIX syntax; dynamic values are already quoted inside them.
    exec { "${resource_prefix}_io":
      provider => shell,
      command  => $io_command_script,
      onlyif   => $io_check_script,
    }

    # The write and guard for each THP setting address the same sysfs directory.
    $thp_sysfs_dir = "/sys/${resource_prefix}/mm/transparent_hugepage"

    # Activate transparent hugepage modus
    exec { $transparent_hugepage_name:
      provider => shell,
      command  => "printf \"%s\\n\" madvise > ${thp_sysfs_dir}/enabled",
      onlyif   => "if [ \$(/usr/bin/grep -c '\\[madvise\\]' ${thp_sysfs_dir}/enabled) -eq 0 ]; then exit 0; fi; exit 1", # lint:ignore:140chars
    }

    # Activate transparent hugepage defrag
    exec { "${transparent_hugepage_name}_defrag":
      provider => shell,
      command  => "printf \"%s\\n\" madvise > ${thp_sysfs_dir}/defrag",
      onlyif   => "if [ \$(/usr/bin/grep -c '\\[madvise\\]' ${thp_sysfs_dir}/defrag) -eq 0 ]; then exit 0; fi; exit 1", # lint:ignore:140chars
    }

    # Use the kernel Multi-Gen LRU attributes for both state checks and updates.
    $mglru_sysfs_dir = "/sys/${resource_prefix}/mm/lru_gen"
    $mglru_ttl_attribute = 'min_ttl_ms'
    $mglru_ttl_path = "${mglru_sysfs_dir}/${mglru_ttl_attribute}"

    # Kernel Multi-Gen LRU
    if ($mglru_active) {
      exec { $mglru_name:
        provider => shell,
        command  => "printf \"%s\\n\" y > ${mglru_sysfs_dir}/enabled",
        onlyif   => "if [ \$(/usr/bin/grep -c '0x0003\\|0x0007' ${mglru_sysfs_dir}/enabled) -eq 0 ]; then exit 0; fi; exit 1",
      }
    } else {
      exec { $mglru_name:
        provider => shell,
        command  => "printf \"%s\\n\" n > ${mglru_sysfs_dir}/enabled",
        onlyif   => "if [ \$(/usr/bin/grep -c '0x0000' ${mglru_sysfs_dir}/enabled) -eq 0 ]; then exit 0; fi; exit 1",
      }
    }

    # Kernel Multi-Gen LRU thrashing prevention
    # Escape the MGLRU value before writing it and checking the current kernel state.
    $mglru_min_ttl_ms_shell = stdlib::shell_escape($mglru_min_ttl_ms_correct)
    $mglru_min_ttl_ms_check_script = "if [ \$(/usr/bin/grep -c ${mglru_min_ttl_ms_shell} ${mglru_ttl_path}) -eq 0 ]; then exit 0; fi; exit 1" # lint:ignore:140chars

    exec { "${mglru_name}_${mglru_ttl_attribute}":
      provider => shell,
      command  => "printf %s ${mglru_min_ttl_ms_shell} > ${mglru_ttl_path}",
      onlyif   => $mglru_min_ttl_ms_check_script,
      require  => [
        Package[$command_packages],
        Exec[$mglru_name],
      ],
    }

    # Kernel security lockdown
    # Escape lockdown values before writing them and checking the current kernel state.
    $security_lockdown_correct_shell = stdlib::shell_escape($security_lockdown_correct)
    $security_lockdown_pattern_shell = stdlib::shell_escape("\\[${security_lockdown_correct}\\]")
    $security_lockdown_check_script = "if [ \$(/usr/bin/grep -c ${security_lockdown_pattern_shell} /sys/${resource_prefix}/security/lockdown) -eq 0 ]; then exit 0; fi; exit 1" # lint:ignore:140chars

    exec { "${resource_prefix}_security_lockdown":
      provider => shell,
      command  => "printf %s ${security_lockdown_correct_shell} > /sys/${resource_prefix}/security/lockdown",
      onlyif   => $security_lockdown_check_script,
    }

    # Guest agent
    if ($guest_agent_package != undef) {
      # Install or remove the available guest agent according to the requested state.
      if ($guest_agent_enable) {
        # Keep policy flags last even when caller options contain duplicate or conflicting flags.
        package { $guest_agent_package:
          ensure          => installed,
          install_options => concat($install_options, ['--no-install-recommends', '--no-install-suggests']),
        }
      } else {
        package { $guest_agent_package:
          ensure => purged,
        }
      }
    }

    # Setup monitoring
    if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
      # Both checks use awk; coreutils and sed are installed with the kernel tools above.
      $monitoring_packages = ['mawk']
      $monitoring_required_packages = concat([$coreutils_package, $dash_package], $monitoring_packages, [$sed_package])

      stdlib::ensure_packages($monitoring_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Register memory pressure monitoring next to kernel memory tuning.
      basic_settings::monitoring::custom { 'memory_pressure':
        friendly => 'Memory pressure',
        check    => template('basic_settings/monitoring/check_memory_pressure'),
        require  => Package[$monitoring_required_packages],
      }

      # Reegister USB monitoring
      basic_settings::monitoring::custom { 'usb':
        friendly => 'USB',
        check    => template('basic_settings/monitoring/check_usb'),
        require  => Package[$monitoring_required_packages],
      }
    }

    # Create kernel rules
    if (defined(Package['auditd'])) {
      # Exclude executables already covered by the root audit rules.
      $suspicious_filter = $suspicious_packages - $suspicious_packages_root
      basic_settings::security::audit { $resource_prefix:
        rules                    => [
          '# Injection',
          '# These rules watch for code injection by the ptrace facility.',
          '# This could indicate someone trying to do something bad or just debugging',
          '-a always,exit -F arch=b32 -S ptrace -F a0=0x4 -F key=code_injection',
          '-a always,exit -F arch=b64 -S ptrace -F a0=0x4 -F key=code_injection',
          '-a always,exit -F arch=b32 -S ptrace -F a0=0x5 -F key=data_injection',
          '-a always,exit -F arch=b64 -S ptrace -F a0=0x5 -F key=data_injection',
          '-a always,exit -F arch=b32 -S ptrace -F a0=0x6 -F key=register_injection',
          '-a always,exit -F arch=b64 -S ptrace -F a0=0x6 -F key=register_injection',
          '-a always,exit -F arch=b32 -S ptrace -F key=tracing',
          '-a always,exit -F arch=b64 -S ptrace -F key=tracing',
          '# Kernel parameters',
          '-a always,exit -F arch=b32 -F path=/usr/sbin/sysctl -F perm=x -F key=sysctl',
          '-a always,exit -F arch=b64 -F path=/usr/sbin/sysctl -F perm=x -F key=sysctl',
          '-a always,exit -F arch=b32 -F path=/etc/sysctl.conf -F perm=wa -F key=sysctl',
          '-a always,exit -F arch=b64 -F path=/etc/sysctl.conf -F perm=wa -F key=sysctl',
          '-a always,exit -F arch=b32 -F path=/etc/sysctl.d -F perm=wa -F key=sysctl',
          '-a always,exit -F arch=b64 -F path=/etc/sysctl.d -F perm=wa -F key=sysctl',
          '# Kernel modules',
          "-a always,exit -F arch=b32 -S init_module -S delete_module -F key=${resource_prefix}_modules",
          "-a always,exit -F arch=b64 -S init_module -S delete_module -F key=${resource_prefix}_modules",
          '# Modprobe configuration',
          '-a always,exit -F arch=b32 -F path=/etc/modprobe.conf -F perm=wa -F key=modprobe',
          '-a always,exit -F arch=b64 -F path=/etc/modprobe.conf -F perm=wa -F key=modprobe',
          '-a always,exit -F arch=b32 -F path=/etc/modprobe.d -F perm=wa -F key=modprobe',
          '-a always,exit -F arch=b64 -F path=/etc/modprobe.d -F perm=wa -F key=modprobe',
        ],
        rule_suspicious_packages => $suspicious_filter,
        order                    => 15,
      }

      # Retain login attribution when auditing privileged kernel tools.
      basic_settings::security::audit { "${resource_prefix}-root":
        rule_suspicious_packages => $suspicious_packages_root,
        rule_options             => ['-F auid!=unset'],
        order                    => 10,
      }

      # Ignore current working directory records
      basic_settings::security::audit { "${resource_prefix}-cwd":
        rules => ['-a always,exclude -F msgtype=CWD'], # Special case, don't use never,exit
        order => 1,
      }
    }
  } else {
    fail("NVIDIA DGX Spark ${resource_prefix} requires ${ubuntu_os_name} 24.04 ARM64")
  }
}
