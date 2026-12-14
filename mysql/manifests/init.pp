# @summary Installs and configures MySQL plus local automated backups.
#
# This class installs the MySQL server package, writes MySQL defaults, manages a root-only grant helper, configures
# `automysqlbackup`, creates a hardened backup service and timer, integrates with `php8::fpm`, Puppet, systemd targets,
# monitoring, logrotate, and audit rules when those local modules are available.
# Backup and root credentials should be supplied from Hiera or profiles as sensitive data.
#
# @example Install MySQL with backups and a root password
#   class { 'mysql':
#     automysqlbackup_password => Sensitive('replace-with-backup-password'),
#     root_password            => Sensitive('replace-with-root-password'),
#   }
#
# @param automysqlbackup_password
#   Password used by the generated automysqlbackup configuration. This value is sensitive because it can decrypt or
#   protect backup material. Supply a Sensitive string without NUL, CR or LF, at most 1023 UTF-8 bytes, because
#   OpenSSL reads a single bounded passphrase line. An empty value preserves the existing unencrypted-backup behavior.
#
# @param automysqlbackup_backupdir
#   Directory where automysqlbackup stores backup output. The default is `/var/lib/automysqlbackup`.
#
# @param automysqlbackup_settings
#   mysql_dump_compression, mysql_dump_single_transaction and mysql_dump_skip_lock_tables configure the export.
#   The separate backup passphrase controls encryption.
#   local_retention_mode selects days or latest per database and period. rotation_daily/weekly/monthly/yearly set
#   positive local days. do_weekly (1–7), do_monthly (1–31) and do_yearly (MM-DD) schedule additional archives;
#   0 disables the respective period. dryrun previews without publishing. s3_enabled enables delivery with rclone.
#   Supply s3_endpoint (HTTPS), s3_bucket and optionally s3_region or s3_server_name (defaults to the system name).
#   Archives and their verification records are stored under `<s3_server_name>/automysqlbackup/` in the bucket.
#   s3_access_key_id and s3_secret_access_key are Sensitive strings for the private profile at s3_credentials_file.
#   s3_provider selects Other (default, path style) or AWS (virtual-hosted). Override either with s3_force_path_style.
#   Set s3_server_side_encryption to AES256 only when the endpoint supports SSE-S3 and uploads should request it.
#   s3_checksum must be md5. s3_retry_count counts extra attempts. s3_rotation_daily/weekly/monthly/yearly set
#   independent positive remote days. s3_migrate_plaintext explicitly permits uploading older unencrypted archives
#   when encryption is active. Failed or pending archives retain their predecessors.
#
# @param nice_level
#   Positive nice value converted to a negative service priority in the MySQL systemd drop-in. The default is 12.
#
# @param package_name
#   Service/package family name used for dependencies. The default is `mysql`.
#
# @param package_version
#   MySQL series used without an enabled `basic_settings::packages::mysql` repository. An enabled repository declared
#   before mysql takes precedence, even when this parameter differs. A disabled or absent helper leaves this choice
#   authoritative. Select 8.0, 8.4 or 9.7; historical versions through 5.7 retain their existing behavior.
#   Other series are rejected. This selects configuration and account behavior, not an exact package version or upgrade.
#
# @param root_authentication
#   Optional explicit authentication for root@localhost on MySQL 8.0, 8.4 or 9.7. `auth_socket` uses the OS root
#   identity over the local Unix socket and ignores root_password; the plugin must already be loaded on the server.
#   `caching_sha2_password` requires root_password and explicitly selects that password plugin.
#   With undef, root_password retains the existing version-dependent behavior; both undef leave root unmanaged.
#   Switching methods requires working administrative access and changes how external root clients authenticate.
#
# @param root_password
#   Optional Sensitive root password managed through `mysql::user`, ignored with root_authentication => auth_socket.
#   Without an explicit root_authentication, undef leaves root unmanaged; automatic parameter lookup can still supply
#   a value when an explicit argument is undef.
#   The existing defaults file must provide working administrative access for initial setup or rotation. Desired
#   credentials are tried first to recover interrupted rotations. No password reset or implicit bootstrap is attempted.
#   The combined server/client configuration remains readable by mysql and OS root, with Puppet backups disabled.
#
# @param settings
#   Hash of MySQL server settings merged over the module defaults and rendered into the MySQL configuration template.
#   MySQL 9.7 omits binlog_format so the server defaults to ROW; older supported series retain MIXED.
#   Explicit settings still override these defaults, including binlog_format.
#   The combined server/client file is managed only when root is managed; otherwise provide that configuration
#   externally. Overrides and included files must be valid for the selected server. Changes do not request a restart.
#
# @api public
class mysql (
  Sensitive[String]                                      $automysqlbackup_password,
  String                                                 $automysqlbackup_backupdir = '/var/lib/automysqlbackup',
  Mysql::BackupSettings                                  $automysqlbackup_settings  = {},
  Integer                                                $nice_level                = 12,
  String                                                 $package_name              = 'mysql',
  Float                                                  $package_version           = 8.0,
  Optional[Enum['auth_socket', 'caching_sha2_password']] $root_authentication       = undef,
  Optional[Sensitive[String]]                            $root_password             = undef,
  Hash                                                   $settings                  = {},
) {
  # Both explicit socket authentication and password management own the administrative configuration.
  $root_managed = $root_authentication != undef or $root_password != undef

  # Reuse the existing baseline selection for systemd settings and the monitoring template.
  $basic_settings_enable = defined(Class['basic_settings'])

  # Share the names used by related resources and their dependencies.
  $bzip2_package = 'bzip2'
  $modern_version_profile = 'modern'
  $profile_without_native_auth = 'modern_without_native'
  $database_engine = 'mysql'
  $systemd_package = 'systemd'

  $systemd_enable = defined(Package[$systemd_package])

  # Resolve backup contact details and backend selection from available monitoring settings.
  $monitoring_enable = defined(Class['basic_settings::monitoring']);
  if ($monitoring_enable) {
    # Reuse the monitoring identity, contact, and backend for database-backup reporting.
    $automysqlbackup_host_friendly = $basic_settings::monitoring::server_fdqn
    $automysqlbackup_mail_address = $basic_settings::monitoring::mail_to
    $monitoring_package = $basic_settings::monitoring::package
  } else {
    # The standalone backup configuration must use the same structured host fact as the shared monitoring class.
    $automysqlbackup_host_friendly = $facts['networking']['fqdn']
    $automysqlbackup_mail_address = 'root'
    $monitoring_package = 'none'
  }

  # Set mysqld default values
  $default_values = {
    'binlog_cache_size'             => '2M',
    'binlog_expire_logs_auto_purge' => 'ON',
    'binlog_expire_logs_seconds'    => 172800, # 2 days
    'innodb_buffer_pool_chunk_size' => '256M', # innodb_buffer_pool_size / innodb_buffer_pool_instances
    'innodb_buffer_pool_instances'  => 1, # innodb_buffer_pool_size <= 1 GiB, then value is 1
    'innodb_buffer_pool_size'       => '256M',
    'innodb_flush_method'           => 1, # O_DSYNC
    'innodb_redo_log_capacity'      => '256M',
    'join_buffer_size'              => '2M',
    'max_allowed_packet'            => '128M',
    'max_binlog_size'               => '1G',
    'max_connections'               => 1000,
    'read_buffer_size'              => '2M',
    'read_rnd_buffer_size'          => '2M',
    'sort_buffer_size'              => '2M',
    'table_open_cache'              => 8000,
    'thread_cache_size'             => 16,
    'thread_stack'                  => '2M',
  }

  # Both profiles share the private directory name and the backup client's package title.
  $automysqlbackup_name = 'automysqlbackup'
  $backup_run_at = '05:00'
  $rclone_package = 'rclone'
  $profile_dir = "/etc/${automysqlbackup_name}"

  # Only these public archive options are written to the shell configuration.
  $archive_defaults = {
    'do_monthly'                    => '01',
    'do_weekly'                     => 6,
    'do_yearly'                     => 0,
    'dryrun'                        => false,
    'local_retention_mode'          => 'days',
    'rotation_daily'                => 7,
    'rotation_monthly'              => 186,
    'rotation_weekly'               => 28,
    'rotation_yearly'               => 1095,
    's3_bucket'                     => '',
    's3_checksum'                   => 'md5',
    's3_credentials_file'           => "${profile_dir}/${rclone_package}.conf",
    's3_enabled'                    => false,
    's3_endpoint'                   => '',
    's3_force_path_style'           => undef,
    's3_migrate_plaintext'          => false,
    's3_region'                     => '',
    's3_retry_count'                => 3,
    's3_rotation_daily'             => 30,
    's3_rotation_monthly'           => 365,
    's3_rotation_weekly'            => 90,
    's3_rotation_yearly'            => 2555,
    's3_server_name'                => '',
  }
  $dump_defaults = {
    'mysql_dump_compression'        => $bzip2_package,
    'mysql_dump_single_transaction' => 'yes',
    'mysql_dump_skip_lock_tables'   => 'yes',
  }

  # Validate the backup target and keep credentials confined to the private rclone profile.
  $backup = basic_settings::backup_s3($archive_defaults + $dump_defaults + $automysqlbackup_settings)
  $s3_enabled = $backup['s3_enabled']
  $s3_profile = $backup['s3_credentials_file']

  # The standalone shell client expects yes/no switches and a numeric dry-run flag.
  $yes_no = { true => 'yes', false => 'no' }
  $archive_settings = $backup.filter |$name, $_value| { $name in $archive_defaults } + {
    'dryrun'               => $backup['dryrun'] in [true, 1, '1'] ? {
      true    => '1',
      default => '0',
    },
    's3_enabled'           => $yes_no[$s3_enabled],
    's3_force_path_style'  => $yes_no[$backup['s3_force_path_style']],
    's3_migrate_plaintext' => $yes_no[$backup['s3_migrate_plaintext'] in [true, 'yes']],
  }

  # Basic variable
  $script_path = "/usr/local/lib/puppet/${database_engine}-grant.sh"
  $user_script_path = "/usr/local/lib/puppet/${database_engine}-user.sh"

  # Only an enabled, previously declared repository owns the effective series.
  if (defined(Class['basic_settings::packages::mysql']) and $basic_settings::packages::mysql::enable) {
    # Use the MySQL version selected by the managed repository.
    $version = $basic_settings::packages::mysql::version
  } else {
    # Use the caller's series when the repository is absent or disabled.
    $version = $package_version
  }

  # Let MySQL 9.7 use ROW without configuring the deprecated option; retain older defaults.
  $binlog_defaults = $version ? {
    9.7     => {},
    default => { 'binlog_format' => 'MIXED' },
  }

  # Apply caller settings after the defaults for the effective server series.
  $mysqld_default = stdlib::merge($default_values, $binlog_defaults, $settings)

  # Classify reviewed series once for root, user authentication and grant rendering.
  $version_profile = $version ? {
    8.0     => $modern_version_profile,
    8.4     => $modern_version_profile,
    9.7     => $profile_without_native_auth,
    5.7     => 'native',
    default => $version < 5.7 ? {
      true    => 'legacy',
      default => undef,
    },
  }

  # OpenSSL reads one bounded passphrase line. Count the UTF-8 bytes consumed by its file descriptor.
  $valid_openssl_input = $automysqlbackup_password.unwrap !~ /[\x00\r\n]/ and
    Binary.new($automysqlbackup_password.unwrap, '%s').length <= 1023
  if ($version_profile != undef and $valid_openssl_input) {
    # Share modern account and grant behavior with every dependent resource and template.
    $modern_accounts = $version_profile in [$modern_version_profile, $profile_without_native_auth]

    # Share the names used by related resources and their dependencies.
    $auth_socket = 'auth_socket'
    $coreutils_package = 'coreutils'
    $dash_package = 'dash'
    $grep_package = 'grep'
    $mawk_package = 'mawk'
    $client_package = 'mysql-client'

    # Account management, grants and backup encryption need these tools independently of monitoring.
    $management_packages = [
      'bash',
      $coreutils_package,
      $dash_package,
      $grep_package,
      $mawk_package,
      $client_package,
      'findutils',
      'jq',
      'openssl',
      'sed',
    ]
    stdlib::ensure_packages($management_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Do only the following steps when package name is mysql
    if ($package_name == $database_engine) {
      # Default file is different than normal install
      $defaults_file = "/etc/${database_engine}/${database_engine}.conf.d/mysqld.cnf"

      # Create list of packages that is suspicious
      $suspicious_packages = ['/usr/bin/mysql']

      # Share the names used by related resources and their dependencies.
      $server_name = 'mysql-server'

      # Install MySQL server
      package { $server_name:
        ensure          => present,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
      }

      # Setup audit rules
      if (defined(Package['auditd'])) {
        basic_settings::security::audit { $database_engine:
          rule_suspicious_packages => $suspicious_packages,
          rule_options             => ['-F auid!=unset'],
        }
      }

      # Enable hugepages
      if ($basic_settings_enable and $basic_settings::kernel_hugepages > 0) {
        # getent and usermod are required independently of the group and server resources.
        $hugetlb_packages = ['libc-bin', 'passwd']
        stdlib::ensure_packages($hugetlb_packages, {
          'ensure'          => 'installed',
          'install_options' => ['--no-install-recommends', '--no-install-suggests'],
        })
        $hugetlb_required_packages = concat($hugetlb_packages, [
          $coreutils_package,
          $dash_package,
          $grep_package,
          $server_name,
        ])

        # Share the names used by related resources and their dependencies.
        $hugetlb_name = 'hugetlb'

        # Add the database user only after its group and command prerequisites are available.
        exec { "${database_engine}_${hugetlb_name}":
          unless  => "/bin/getent group ${hugetlb_name} | /bin/cut -d: -f4 | /bin/grep -q ${database_engine}",
          command => "/usr/sbin/usermod -a -G ${hugetlb_name} ${database_engine}",
          require => [
            Group[$hugetlb_name],
            Package[$hugetlb_required_packages],
          ],
        }
      }

      # Disable automatic MySQL startup only when systemd owns service ordering.
      if ($systemd_enable) {
        # Disable MySQL server service
        service { $database_engine:
          ensure  => undef,
          enable  => false,
          require => Package[$server_name],
        }

        # Use the shared reload for unit changes without containing it in this class.
        include basic_settings::systemd::reload

        # Share the names used by related resources and their dependencies.
        $infinity = 'infinity'
        $dependency_name = 'mysql_dependency'

        # Order the drop-in after its vendor unit, before the shared reload and FPM service management.
        if (defined(Class['php8::fpm'])) {
          basic_settings::systemd::drop_in { "php8_${$php8::minor_version}_${dependency_name}":
            target_unit => "php8.${$php8::minor_version}-fpm.service",
            unit        => {
              'After'   => "${database_engine}.service",
              'BindsTo' => "${database_engine}.service",
            },
            require     => Package["php8.${php8::minor_version}-fpm"],
          }
        } elsif ($basic_settings_enable) {
          # Create drop in for services target
          basic_settings::systemd::drop_in { $dependency_name:
            target_unit => "${basic_settings::cluster_id}-services.target",
            unit        => {
              'BindsTo'   => "${database_engine}.service",
            },
            require     => Basic_settings::Systemd::Target["${basic_settings::cluster_id}-services"],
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
        basic_settings::systemd::drop_in { "${database_engine}_settings":
          target_unit => "${database_engine}.service",
          unit        => $unit,
          service     => {
            'LimitNOFILE'  => $infinity,
            'LimitMEMLOCK' => $infinity,
            'Nice'         => "-${nice_level}",
          },
          require     => Package[$server_name],
        }

        # Create drop in for puppet service
        basic_settings::systemd::drop_in { "puppet_${dependency_name}":
          target_unit => 'puppet.service',
          unit        => {
            'Wants' => "${database_engine}.service",
          },
          require     => Package[$server_name],
        }
      } else {
        # Enable service
        service { $database_engine:
          ensure  => true,
          enable  => true,
          require => Package[$server_name],
        }
      }

      # Create service check
      if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
        # Install the check tools and the selected systemd or process inspection interface.
        $monitoring_packages = concat([$client_package], $systemd_enable ? {
          true    => [$systemd_package],
          default => ['procps'],
        })
        stdlib::ensure_packages($monitoring_packages, {
          'ensure'          => 'installed',
          'install_options' => ['--no-install-recommends', '--no-install-suggests'],
        })
        $monitoring_required_packages = concat($monitoring_packages, [$dash_package, $mawk_package])

        # Register the check after its runtime packages.
        basic_settings::monitoring::custom { $database_engine:
          check   => template('mysql/check_mysql'),
          require => Package[$monitoring_required_packages],
        }
      }

      # Check if logrotate package exists
      if (defined(Package['logrotate'])) {
        basic_settings::io::logrotate { $server_name:
          path        => "/var/log/${database_engine}.log\n/var/log/${database_engine}/*log",
          frequency   => 'daily',
          create_user => $database_engine,
          rotate_post => join([
            'test -x /usr/bin/mysqladmin || exit 0',
            "MYADMIN=\"/usr/bin/mysqladmin --defaults-file=/etc/${database_engine}/debian.cnf\"",
            'if [ -z "$($MYADMIN ping 2>/dev/null)" ]; then',
            "\tif killall -q -s0 -umysql mysqld; then",
            "\t\texit 1",
            "\tfi",
            'else',
            "\t\$MYADMIN flush-logs",
            'fi',
          ], "\n\t"),
        }
      }
    } else {
      # Default file for normal install
      $defaults_file = "/etc/${database_engine}/debian.cnf"
      $suspicious_packages = undef
    }

    # Install package for automysqlbackup
    case $backup['mysql_dump_compression'] {
      'gzip': {
        # Reuse the package titles in installation and dependency declarations.
        $pigz_package = 'pigz'

        # Install package for automysqlbackup
        if (!defined(Package[$pigz_package])) {
          package { $pigz_package:
            ensure          => installed,
            install_options => ['--no-install-recommends', '--no-install-suggests'],
          }
        }
      }
      $bzip2_package: {
        # Reuse the package titles in installation and dependency declarations.
        $pbzip2_package = 'pbzip2'

        # Install package for automysqlbackup
        if (!defined(Package[$pbzip2_package])) {
          package { $pbzip2_package:
            ensure          => installed,
            install_options => ['--no-install-recommends', '--no-install-suggests'],
          }
        }
      }
      default: {
        # Other compression selections do not need an additional parallel compressor.
      }
    }

    # Create script dir
    if (!defined(File['/usr/local/lib/puppet'])) {
      file { '/usr/local/lib/puppet':
        ensure => directory,
        owner  => 'root',
        group  => 'root',
        mode   => '0755' # Important, not only root are executing this rule
      }
    }

    # Create script
    file { $script_path:
      ensure  => file,
      content => template('mysql/grant.sh'), # Keep this file below version and defaults_file variable
      owner   => 'root',
      group   => 'root',
      mode    => '0700',
      require => [
        File['/usr/local/lib/puppet'],
        Package[$management_packages],
      ],
    }

    # Retire the helper's old private inputs and confirmation records without making backups.
    file { "/usr/local/lib/puppet/${database_engine}-users":
      ensure    => absent,
      force     => true,
      backup    => false,
      show_diff => false,
    }

    # The helper reads native MySQL files; its arguments never contain credentials.
    file { $user_script_path:
      ensure  => file,
      source  => 'puppet:///modules/mysql/mysql-user.sh',
      owner   => 'root',
      group   => 'root',
      mode    => '0700',
      require => [
        File['/usr/local/lib/puppet'],
        Package[$management_packages],
      ],
    }

    # Keep the optional S3 client and its credentials ready before the main backup configuration is published.
    if ($s3_enabled) {
      # rclone reads this profile independently of HOME in the hardened service.
      stdlib::ensure_packages([$rclone_package], {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # The module owns its private default directory. Profiles using another directory provide it themselves.
      if ($s3_profile =~ /^\/etc\/automysqlbackup\/[^\/]+$/) {
        file { $profile_dir:
          ensure => directory,
          owner  => 'root',
          group  => 'root',
          mode   => '0700',
        }
      }

      # rclone's INI profile accepts its key pair separately from the public archive configuration.
      $rclone_credentials = {
        'access_key_id'     => $backup['s3_access_key_id'],
        'secret_access_key' => $backup['s3_secret_access_key'],
      }

      # Keep the rendered key pair out of filebucketing and Puppet diffs.
      file { $s3_profile:
        ensure    => file,
        content   => Sensitive.new(template('mysql/rclone.conf')),
        backup    => false,
        show_diff => false,
        owner     => 'root',
        group     => 'root',
        mode      => '0600',
        require   => Package[$rclone_package],
      }
      $s3_require = [
        File[$s3_profile],
      ]
    } else {
      # Retire only a profile carrying this module's identifier. Other files at a custom path belong to their owner.
      $profile_shell = stdlib::shell_escape($s3_profile)
      exec { "retire-${automysqlbackup_name}-${rclone_package}-profile":
        command => "/usr/bin/rm -- ${profile_shell}",
        onlyif  => [
          "/usr/bin/test -f ${profile_shell}",
          "/usr/bin/test ! -L ${profile_shell}",
          "/usr/bin/head -n 2 -- ${profile_shell} | /usr/bin/grep -Fxq '# AutoMySQLBackup S3 profile'",
        ],
        require => Package[$coreutils_package, $grep_package],
      }
      $s3_require = []
    }

    # Set config file
    file { "/etc/default/${automysqlbackup_name}.conf":
      ensure    => file,
      content   => Sensitive.new(template('mysql/automysqlbackup.config')),
      backup    => false,
      show_diff => false,
      owner     => 'root',
      group     => 'root',
      mode      => '0600', # Only root
      require   => $s3_require,
    }

    # Create automysqlbackup script
    file { "/usr/local/sbin/${automysqlbackup_name}":
      ensure  => file,
      source  => 'puppet:///modules/mysql/automysqlbackup',
      owner   => 'root',
      group   => 'root',
      mode    => '0700', # Only root
      require => Package[$management_packages],
    }

    # Register the archive check wherever this module installs the backup, including client-only hosts.
    if ($monitoring_enable and $monitoring_package != 'none') {
      # Without a managed timer only completed calendar days have a known deadline.
      $check_run_at = $systemd_enable ? {
        true    => $backup_run_at,
        default => '',
      }

      # Store automatic database discovery dates in the agent's private state directory.
      basic_settings::monitoring::custom { $automysqlbackup_name:
        template      => 'mysql/check_automysqlbackup',
        template_data => { 'run_at' => $check_run_at },
        friendly      => 'AutoMySQLBackup archives',
        state         => true,
        interval      => 900,
        timeout       => 180,
        require       => [
          File["/etc/default/${automysqlbackup_name}.conf"],
          Package[$management_packages],
        ],
      }
    }

    # Use the same systemd selection for database backups, service settings, and monitoring.
    if ($systemd_enable) {
      # Create systemd service
      basic_settings::systemd::service { $automysqlbackup_name:
        description => 'Automysqlbackup service',
        service     => {
          'ExecStart'               => "/usr/local/sbin/${automysqlbackup_name}",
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
          'Type'                    => 'oneshot',
          'UMask'                   => '0077',
          'User'                    => 'root',
        },
        unit        => {
          'After'   => "${package_name}.service",
          'BindsTo' => "${package_name}.service",
        },
        enable      => false,
        require     => File["/etc/default/${automysqlbackup_name}.conf", "/usr/local/sbin/${automysqlbackup_name}"],
      }

      # Create systemd timer
      $timer_state = $basic_settings_enable ? { true => undef, default => 'running' }

      # The archive check owns the agent registration for this name. Keep the timer for scheduling only.
      basic_settings::systemd::timer { $automysqlbackup_name:
        description        => 'Automysqlbackup timer',
        monitoring_enable  => false,
        monitoring_package => $monitoring_package,
        state              => $timer_state,
        timer              => {
          'OnCalendar' => "*-*-* ${backup_run_at}",
        },
        unit               => {
          'After'   => "${package_name}.service",
          'BindsTo' => "${package_name}.service",
        },
      }

      # Bind the backup timer to the shared services target when that target is available.
      if ($basic_settings_enable) {
        # Create drop in for services target
        basic_settings::systemd::drop_in { "${automysqlbackup_name}_dependency":
          target_unit => "${basic_settings::cluster_id}-services.target",
          unit        => {
            'BindsTo'   => "${automysqlbackup_name}.timer",
          },
          require     => Basic_settings::Systemd::Target["${basic_settings::cluster_id}-services"],
        }
      }
    }

    # Create mysql cnf
    file { "${database_engine}_cnf":
      path    => "/etc/${database_engine}/${database_engine}.cnf",
      owner   => $database_engine,
      group   => $database_engine,
      mode    => '0600',
      content => template('mysql/mysql.cnf'),
    }

    # Manage root when either explicit authentication or the existing password interface requests it.
    if ($root_managed) {
      # Explicit root plugins use the same modern account classification as users and grants.
      if ($root_authentication == undef or $modern_accounts) {
        # Socket authentication needs no password; every managed password mode requires one.
        if ($root_authentication == $auth_socket or $root_password != undef) {
          # Share the option-file encoder with account credential checks without unwrapping in Puppet scope.
          $client_username = 'root'
          $client_password = $root_authentication ? {
            $auth_socket => undef,
            default       => $root_password,
          }

          # Use the same file titles when declaring and referencing managed files.
          $localhost = 'localhost'
          $debian_cnf_name = 'mysql_debian_cnf'

          # Create mysql user
          mysql::user { 'root':
            ensure   => present,
            hostname => $localhost,
            password => $client_password,
            username => 'root',
          }

          # Create config cnf
          file { $debian_cnf_name:
            path      => $defaults_file,
            content   => Sensitive.new(template('mysql/debian.cnf', 'mysql/client.cnf')),
            backup    => false,
            show_diff => false,
            owner     => $database_engine,
            group     => $database_engine,
            mode      => '0600', # Only readably for user mysql
            require   => Mysql::User['root'],
          }

          # Create debian cnf
          if ($package_name == $database_engine) {
            file { "${debian_cnf_name}_extra":
              path    => "/etc/${database_engine}/debian.cnf",
              owner   => $database_engine,
              group   => $database_engine,
              mode    => '0600',
              content => template('mysql/mysql.cnf'),
              require => File[$debian_cnf_name],
            }
          }

          # Set mysql grant for user root
          mysql::grant { 'root_privileges':
            ensure            => present,
            hostname          => $localhost,
            with_grant_option => true,
            username          => 'root',
            require           => File[$debian_cnf_name],
          }
        } else {
          fail('mysql::root_authentication caching_sha2_password requires root_password')
        }
      } else {
        fail("mysql::root_authentication requires MySQL 8.0, 8.4 or 9.7; effective series is ${version}")
      }
    }
  } else {
    # Report the unsupported server series first when both checks fail.
    $configuration_error = $version_profile ? {
      undef   => "mysql::package_version or enabled repository selects unsupported MySQL series ${version}; choose 8.0, 8.4 or 9.7",
      default => 'Backup passphrase must be a single line of at most 1023 bytes without NUL',
    }
    fail($configuration_error)
  }
}
