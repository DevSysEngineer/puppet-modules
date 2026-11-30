# @summary Manages storage utilities, log rotation support, and IO audit rules.
#
# This class installs common storage and compression utilities, removes packages that are not expected on the target
# server profile, optionally manages LVM, multipath, and NFS server packages, disables floppy support, and tunes
# journald output through a systemd drop-in when systemd is present. It also adds audit coverage for storage and
# logrotate tooling when auditd is managed.
#
# @example Use the default IO profile
#   include basic_settings::io
#
# @example Enable multipath support
#   class { 'basic_settings::io':
#     multipath_enable => true,
#   }
#
# @param log_rotate
#   Default rotation count used by `basic_settings::io::logrotate` when that defined type does not receive an explicit
#   `rotate` value. The default is 14.
#
# @param lvm_enable
#   Installs and audits LVM tooling when `true`; purges the `lvm2` package when `false`.
#
# @param multipath_enable
#   Installs multipath tooling, manages `/etc/multipath.conf`, enables the `multipathd` service, and adds monitoring
#   when available. `false` purges the multipath packages.
#
# @param nfs_server_enable
#   Installs `nfs-kernel-server` and `rpcbind` when `true`; purges them when `false`.
#
# @api public
class basic_settings::io (
  Integer $log_rotate        = 14,
  Boolean $lvm_enable        = true,
  Boolean $multipath_enable  = false,
  Boolean $nfs_server_enable = false,
) {
  # Create list of packages that is suspicious
  $default_packages = [
    '/usr/bin/rsync',
    '/usr/sbin/fdisk',
    '/usr/sbin/parted',
    '/usr/bin/lsblk',
  ]
  $default_packages_root = ['/usr/bin/lsblk']

  # Share the names used by related resources and their dependencies.
  $logrotate_name = 'logrotate'
  $lvm2_package = 'lvm2'
  $multipath_tools_boot_package = 'multipath-tools-boot'
  $systemd_name = 'systemd'

  # Install default development packages
  package { [
      'fuse',
      $logrotate_name,
      'pbzip2',
      'pigz',
      'rsync',
      'unzip',
      'xz-utils',
    ]:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
  }

  # Remove package for connection with Windows environment / device
  package { ['ntfs-3g', 'smbclient']:
    ensure => purged,
  }

  # Check if we need LVM
  if ($lvm_enable) {
    # Install LVM2 package
    package { $lvm2_package:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }

    # Set suspicious packages
    $suspicious_packages = flatten($default_packages, [
      '/usr/sbin/fsadm',
      '/usr/sbin/lvchange',
      '/usr/sbin/lvconvert',
      '/usr/sbin/lvcreate',
      '/usr/sbin/lvdisplay',
      '/usr/sbin/lvextend',
      '/usr/sbin/lvm',
      '/usr/sbin/lvmconfig',
      '/usr/sbin/lvmdiskscan',
      '/usr/sbin/lvmdump',
      '/usr/sbin/lvmpolld',
      '/usr/sbin/lvmsadc',
      '/usr/sbin/lvmsar',
      '/usr/sbin/lvreduce',
      '/usr/sbin/lvremove',
      '/usr/sbin/lvrename',
      '/usr/sbin/lvresize',
      '/usr/sbin/lvs',
      '/usr/sbin/lvscan',
      '/usr/sbin/pvchange',
      '/usr/sbin/pvck',
      '/usr/sbin/pvcreate',
      '/usr/sbin/pvdisplay',
      '/usr/sbin/pvmove',
      '/usr/sbin/pvremove',
      '/usr/sbin/pvresize',
      '/usr/sbin/pvs',
      '/usr/sbin/pvscan',
      '/usr/sbin/vgcfgbackup',
      '/usr/sbin/vgcfgrestore',
      '/usr/sbin/vgchange',
      '/usr/sbin/vgck',
      '/usr/sbin/vgconvert',
      '/usr/sbin/vgcreate',
      '/usr/sbin/vgdisplay',
      '/usr/sbin/vgexport',
      '/usr/sbin/vgextend',
      '/usr/sbin/vgimport',
      '/usr/sbin/vgimportclone',
      '/usr/sbin/vgmerge',
      '/usr/sbin/vgmknodes',
      '/usr/sbin/vgreduce',
      '/usr/sbin/vgremove',
      '/usr/sbin/vgrename',
      '/usr/sbin/vgs',
      '/usr/sbin/vgscan',
      '/usr/sbin/vgsplit',
    ])
    $suspicious_packages_root = $default_packages_root
  } else {
    package { $lvm2_package:
      ensure => purged,
    }
    $suspicious_packages = $default_packages
    $suspicious_packages_root = $default_packages_root
  }

  # Share package sets between installation and removal.
  $multipath_packages = ['multipath-tools', $multipath_tools_boot_package]
  $nfs_server_packages = ['nfs-kernel-server', 'rpcbind']

  # Check if we need multipatp
  if ($multipath_enable) {
    # Install multipath
    package { $multipath_packages:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Exec['multipath_cmdline'],
    }

    # Use the service names consistently in configuration and resource references.
    $multipathd_service = 'multipathd'

    # Enable multipathd service
    service { $multipathd_service:
      ensure  => true,
      enable  => true,
      require => Package[$multipath_tools_boot_package],
    }

    # Create service check
    if (defined(Class['basic_settings::monitoring']) and $basic_settings::monitoring::package != 'none') {
      basic_settings::monitoring::service { $multipathd_service: }
    }

    # Create multipart config
    file { '/etc/multipath.conf':
      ensure => file,
      source => 'puppet:///modules/basic_settings/io/multipath.conf',
      owner  => 'root',
      group  => 'root',
      mode   => '0600',
      notify => Service[$multipathd_service],
    }
  } else {
    # Remove multipath
    package { $multipath_packages:
      ensure => purged,
    }
  }

  # Check if we need NFS server
  if ($nfs_server_enable) {
    package { $nfs_server_packages:
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
    }
  } else {
    package { $nfs_server_packages:
      ensure => purged,
    }
  }

  # Disable floppy
  file { '/etc/modprobe.d/blacklist-floppy.conf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    content => "# Managed by puppet\nblacklist floppy\n",
    require => Package['kmod'],
  }

  # Register the unit reload only when the systemd package dependency exists.
  if (defined(Package[$systemd_name])) {
    # Use the shared reload for unit changes without containing it in this class.
    include basic_settings::systemd::reload

    # Create drop in for systemd journal service
    basic_settings::systemd::drop_in { 'journald_settings':
      target_unit => 'journald.conf',
      path        => "/etc/${systemd_name}",
      journal     => {
        'MaxLevelSyslog'  => 'warning',
        'MaxLevelConsole' => 'warning',
      },
      require     => Package[$systemd_name],
    }
  }

  # Setup audit rules
  if (defined(Package['auditd'])) {
    basic_settings::security::audit { $logrotate_name:
      rules => [
        '-a never,exit -F arch=b32 -F exe=/usr/sbin/logrotate -F auid=unset',
        '-a never,exit -F arch=b64 -F exe=/usr/sbin/logrotate -F auid=unset',
      ],
      order => 2,
    }
    $suspicious_filter = $suspicious_packages - $suspicious_packages_root

    # Share the names used by related resources and their dependencies.
    $audit_key = 'io'

    basic_settings::security::audit { $audit_key:
      rule_suspicious_packages => $suspicious_filter,
    }

    # Audit privileged I/O tools only when an originating login identity is available.
    basic_settings::security::audit { "${audit_key}-root":
      rule_suspicious_packages => $suspicious_packages_root,
      rule_options             => ['-F auid!=unset'],
      order                    => 20,
    }
  }
}
