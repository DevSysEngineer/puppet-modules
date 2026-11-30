# @summary Installs and configures the Nginx service baseline.
#
# This class installs Nginx, removes Apache, optionally installs the Certbot Nginx plugin, disables vendor service
# enablement under systemd, binds Nginx into the shared target ladder, applies service hardening, manages global Nginx
# configuration and owned config directories, prepares secure SSL/security fallback directories and a static
# unavailable page, and adds monitoring and logrotate integration. An HTTP landing page handles unmatched hosts.
# On managed TLS sockets the default server rejects connections without a matching server name.
#
# @example Install Nginx with default security.txt fallback settings
#   include nginx
#
# @param events_directives
#   Additional raw directives rendered in the `events` context.
#
# @param global_directives
#   Additional raw directives rendered at the global Nginx context.
#
# @param http_directives
#   Additional raw directives rendered in the `http` context.
#
# @param keepalive_requests
#   Value rendered for `keepalive_requests`.
#
# @param keepalive_timeout
#   Value rendered for `keepalive_timeout`.
#
# @param landing_page
#   Self-contained HTML for the HTTP landing page. Pass HTML (including the result of `template()`) or a
#   `puppet:///modules/...` or `puppet:///files/...` source. Include a Puppet management comment in source files.
#   `undef` serves the bundled Dutch and English page. Only `/` serves this file. Additional paths return 404.
#
# @param limit_file
#   `LimitNOFILE` value applied to the Nginx systemd drop-in.
#
# @param nice_level
#   Positive nice value converted to a negative service priority in the systemd drop-in.
#
# @param package
#   Nginx package flavor to install. `nginx` purges `nginx-full`; `nginx-full` installs both package names.
#
# @param run_group
#   Runtime group used for writable/cache paths and group-readable static fallback files.
#
# @param run_user
#   Runtime user used for Nginx log and cache directories.
#
# @param securitytxt_contacts
#   Default security.txt contact list inherited by vhosts when they do not set vhost-specific contacts.
#
# @param securitytxt_enable
#   Global default controlling whether vhosts create a managed security.txt fallback.
#
# @param securitytxt_encryption
#   Optional global Encryption URL inherited by vhosts.
#
# @param securitytxt_expires_days
#   Number of days used to calculate security.txt `Expires` values.
#
# @param securitytxt_policy
#   Optional global Policy URL inherited by vhosts.
#
# @param securitytxt_preferred_languages
#   Optional global Preferred-Languages list inherited by vhosts.
#
# @param server_names_hash_bucket_size
#   Bucket size in bytes for the server-name hash tables in the `http` context. Defaults to 64.
#   Configure this directive only through this parameter to avoid duplicate directives in `http_directives` or includes.
#
# @param ssl_prefer_server_ciphers
#   Value rendered into global SSL configuration.
#
# @param ssl_protocols
#   Default TLS protocol string inherited by vhosts when they do not override it.
#
# @param target
#   `basic_settings::systemd` target suffix that should bind to `nginx.service`.
#
# @param types_hash_max_size
#   Value rendered for `types_hash_max_size`.
#
# @param variables_hash_bucket_size
#   Value rendered for `variables_hash_bucket_size`.
#
# @param variables_hash_max_size
#   Value rendered for `variables_hash_max_size`.
#
# @api public
class nginx (
  Array                       $events_directives               = [],
  Array                       $global_directives               = [],
  Array                       $http_directives                 = [],
  Integer                     $keepalive_requests              = 1000,
  String                      $keepalive_timeout               = '75s',
  Optional[String[1]]         $landing_page                    = undef,
  Integer                     $limit_file                      = 10000,
  Integer                     $nice_level                      = 10,
  Enum['nginx', 'nginx-full'] $package                         = 'nginx',
  String                      $run_group                       = 'www-data',
  String                      $run_user                        = 'www-data',
  Optional[Array]             $securitytxt_contacts            = undef,
  Boolean                     $securitytxt_enable              = true,
  Optional[String]            $securitytxt_encryption          = undef,
  Integer                     $securitytxt_expires_days        = 365,
  Optional[String]            $securitytxt_policy              = undef,
  Optional[Array]             $securitytxt_preferred_languages = ['nl', 'en'],
  Integer                     $server_names_hash_bucket_size   = 64,
  Boolean                     $ssl_prefer_server_ciphers       = true,
  String                      $ssl_protocols                   = 'TLSv1.2 TLSv1.3',
  String                      $target                          = 'services',
  Integer                     $types_hash_max_size             = 2048,
  Integer                     $variables_hash_bucket_size      = 128,
  Integer                     $variables_hash_max_size         = 2048,
) {
  # Set some values
  $monitoring_enable = defined(Class['basic_settings::monitoring'])

  # Share the names used by related resources and their dependencies.
  $apache2_package = 'apache2'
  $coreutils_package = 'coreutils'
  $fastcgi_params = 'fastcgi_params'
  $fastcgi_php = 'fastcgi_php'
  $fastcgi_params_file_title = 'nginx_fastcgi_params'
  $full_package = 'nginx-full'
  $webserver = 'nginx'
  $quic_name = 'nginx_quic'
  $snippets_file_title = 'nginx_snippets'
  $unavailable_name = 'nginx_unavailable'
  $sites_enabled = 'sites-enabled'
  $systemd_daemon_reload_exec = 'systemd_daemon_reload'

  $config = "/etc/${webserver}/conf.d"
  $default_config = "${config}/default.conf"

  # Monitoring shares the service configuration path and uses Nginx binary defaults for the package prefix.
  $config_file = "/etc/${webserver}/${webserver}.conf"

  # Supply shared command tools for vhost cleanup and certificate monitoring.
  stdlib::ensure_packages($coreutils_package, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Remove unnecessary package
  package { $apache2_package:
    ensure => purged,
  }

  # Install Nginx
  case $package {
    $full_package: {
      # Install Nginx package
      package { [$webserver, $full_package]:
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
        require         => Package[$apache2_package],
      }
    }
    default: {
      # Remove unnecessary package
      package { $full_package:
        ensure => purged,
      }

      # Install Nginx package
      package { $webserver:
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
        require         => Package[$apache2_package, $full_package],
      }
    }
  }

  # Check if letsencrypt class is defined
  if (defined(Class['letsencrypt'])) {
    package { 'python3-certbot-nginx':
      ensure          => installed,
      install_options => ['--no-install-recommends', '--no-install-suggests'],
      require         => Package[$apache2_package],
    }
  }

  # Set PID file
  $pid = "/run/${webserver}.pid"

  # Shared targets control startup under systemd; otherwise Puppet enables and starts Nginx directly.
  $systemd_enable = defined(Package['systemd'])
  $service_ensure = $systemd_enable ? { true => undef, default => true }
  $service_enable = $systemd_enable ? { true => false, default => true }

  # Manage the Nginx service after its package is installed.
  service { $webserver:
    ensure  => $service_ensure,
    enable  => $service_enable,
    require => Package[$webserver],
  }

  # Disable service
  if ($systemd_enable) {
    # Use the shared reload for unit changes without containing it in this class.
    include basic_settings::systemd::reload

    # Load changed units before managing this service.
    Exec[$systemd_daemon_reload_exec] -> Service[$webserver]

    # Create drop in for x target
    if (defined(Class['basic_settings::systemd'])) {
      basic_settings::systemd::drop_in { "${webserver}_dependency":
        target_unit => "${basic_settings::systemd::cluster_id}-${target}.target",
        unit        => {
          'BindsTo'   => "${webserver}.service",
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
    basic_settings::systemd::drop_in { "${webserver}_settings":
      target_unit => "${webserver}.service",
      unit        => $unit,
      service     => {
        'LimitNOFILE'             => $limit_file,
        'Nice'                    => "-${nice_level}",
        'PIDFile'                 => $pid,
        'PrivateDevices'          => 'true',
        'PrivateTmp'              => 'true',
        'ProtectClock'            => 'true',
        'ProtectHome'             => 'true',
        'ProtectHostname'         => 'true',
        'ProtectKernelModules'    => 'true',
        'ProtectKernelLogs'       => 'true',
        'ProtectKernelTunables'   => 'true',
        'ProtectControlGroups'    => 'true',
        'ProtectSystem'           => 'full',
        'SystemCallArchitectures' => 'native',
        'UMask'                   => '0077',
      },
      require     => Package[$webserver],
      before      => Exec[$systemd_daemon_reload_exec],
    }

    # Older Linux kernels charge QUIC BPF maps against the service's locked-memory limit.
    @basic_settings::systemd::drop_in { $quic_name:
      target_unit => "${webserver}.service",
      service     => {
        'LimitMEMLOCK' => 'infinity',
      },
      require     => Package[$webserver],
      notify      => Service[$webserver],
    }
  }

  # Create service check
  if ($monitoring_enable and $basic_settings::monitoring::package != 'none') {
    basic_settings::monitoring::service { $webserver: }

    # One executable serves all vhost registrations; only the main daemon configuration is templated.
    $monitoring_cert_packages = [
      'ca-certificates',
      'dash',
      'diffutils',
      'grep',
      'mawk',
      'openssl',
    ]

    stdlib::ensure_packages($monitoring_cert_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Prepare the shared certificate check content and package dependencies.
    $monitoring_cert_required_packages = concat(
      $monitoring_cert_packages,
      [$coreutils_package, $webserver],
    )
    $config_shell = stdlib::shell_escape($config_file)
    $monitoring_cert_content = template('nginx/check_nginx_cert')
    $monitoring_cert_ensure = present
    $monitoring_cert_require = [
      File[$config_file, 'monitoring_location_plugins'],
      Package[$monitoring_cert_required_packages],
    ]
  } else {
    # Remove the shared certificate check when no supported monitoring backend is active.
    $monitoring_cert_content = undef
    $monitoring_cert_ensure = absent
    $monitoring_cert_require = undef
  }

  # Own one executable for all certificate registrations and remove it when monitoring is disabled.
  basic_settings::monitoring::custom { "${webserver}_cert":
    ensure   => $monitoring_cert_ensure,
    check    => $monitoring_cert_content,
    register => false,
    require  => $monitoring_cert_require,
  }

  # Workers own the logs, and the local logrotate wrapper recreates them for this same runtime user.
  file { "/var/log/${webserver}":
    ensure  => directory,
    owner   => $run_user,
    group   => $run_group,
    mode    => '0750',
    require => Package[$webserver],
  }

  # Keep the cache traversable by the configured worker identity without granting access to other users.
  file { "/var/cache/${webserver}":
    ensure  => directory,
    owner   => $run_user,
    group   => $run_group,
    mode    => '0750',
    require => Package[$webserver],
  }

  # The privileged Nginx master loads configuration that may contain private upstream settings.
  file { $config_file:
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    content => template('nginx/global.conf'),
    notify  => Service[$webserver],
    require => Package[$webserver],
  }

  # Reload systemd as well as Nginx when retiring the shared QUIC configuration.
  $quic_notify = $systemd_enable ? {
    true    => [
      Exec[$systemd_daemon_reload_exec],
      Service[$webserver],
    ],
    default => Service[$webserver],
  }

  # Own the configuration directories and purge retired vhosts and unused shared QUIC and connection-upgrade files.
  file { [$config, "/etc/${webserver}/${sites_enabled}"]:
    ensure  => directory,
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    purge   => true,
    force   => true,
    recurse => true,
    notify  => $quic_notify,
    require => Package[$webserver],
  }

  # HTTP/3 vhosts realize this single fragment because quic_bpf is valid only in the main context.
  @file { $quic_name:
    ensure  => file,
    path    => "${config}/0-quic.main",
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    content => "# Managed by puppet\nquic_bpf on;\n",
    notify  => Service[$webserver],
    require => File[$config],
  }

  # Vhosts using $connection_upgrade share one HTTP-context map; the directory purge removes it after the last user.
  @file { "${webserver}_connection_upgrade":
    ensure  => file,
    path    => "${config}/0-connection-upgrade.conf",
    source  => 'puppet:///modules/nginx/connection_upgrade.conf',
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    require => File[$config],
    before  => Service[$webserver],
  }

  # Create snippets directory
  file { $snippets_file_title:
    ensure  => directory,
    path    => "/etc/${webserver}/snippets",
    owner   => 'root',
    group   => 'root',
    mode    => '0700',
    require => Package[$webserver],
  }

  # Keep the default site independent of application files and backends.
  case $landing_page {
    undef: {
      # Embed the bundled outage page's style in the landing page.
      $landing_file = { 'content' => template('nginx/landing.html') }
    }
    /\A\s*</: {
      # Keep a leading DOCTYPE first when marking supplied or rendered HTML as managed.
      $html = regsubst($landing_page, '\A(\s*<!DOCTYPE[^>]*>[ \t]*(?:\r?\n)?)?', "\\1<!-- Managed by puppet -->\n", 'I')
      $landing_file = { 'content' => $html }
    }
    default: {
      # Restrict file delivery to the same Puppet mounts supported for outage pages.
      $source = assert_type(Pattern[/\Apuppet:\/\/[^\/\s\x00-\x1f\x7f]*\/(?:modules|files)\/[^\s\x00-\x1f\x7f]+\z/], $landing_page)
      $landing_file = { 'source' => $source }
    }
  }

  # Workers only need read access to the public landing page.
  file { "/etc/${webserver}/landing.html":
    ensure  => file,
    owner   => 'root',
    group   => $run_group,
    mode    => '0640',
    require => Package[$webserver],
    *       => $landing_file,
  }

  # Keep both address families on HTTP port 80 even when no application is declared.
  $landing_ipv6 = !defined(Class['basic_settings::kernel']) or $basic_settings::kernel::ip_version_v6
  $landing_addresses = $landing_ipv6 ? { true => ['0.0.0.0:80', '[::]:80'], default => ['0.0.0.0:80'] }

  # Each server template receives only the listeners for its protocol.
  $default_servers = Hash(['http', 'https'].map |$scheme| {
    [
      $scheme,
      template('nginx/default.conf'),
    ]
  })

  # The generated File is published after directory purging and before the service can reload.
  nginx_default_config { $default_config:
    baseline => $landing_addresses,
    servers  => $default_servers,
    require  => File[$config, "/etc/${webserver}/landing.html", "/etc/${webserver}/${sites_enabled}"],
    before   => Service[$webserver],
  }

  # Create security directory
  file { "${webserver}_security":
    ensure  => directory,
    path    => "/etc/${webserver}/security",
    owner   => 'root',
    group   => $run_group,
    mode    => '0710',
    require => Package[$webserver],
  }

  # Keep shared error pages readable by workers without granting them write access.
  file { "/etc/${webserver}/errors":
    ensure  => directory,
    owner   => 'root',
    group   => $run_group,
    mode    => '0710',
    require => Package[$webserver],
  }

  # Remove the former standalone stylesheet after installing the self-contained page.
  file { "${unavailable_name}_css":
    ensure  => absent,
    path    => "/etc/${webserver}/errors/unavailable.css",
    require => File[$unavailable_name],
  }

  # Install both languages and their styling as one static HTML file.
  file { $unavailable_name:
    ensure  => file,
    path    => "/etc/${webserver}/errors/unavailable.html",
    source  => 'puppet:///modules/nginx/unavailable.html',
    owner   => 'root',
    group   => $run_group,
    mode    => '0640',
    require => File["/etc/${webserver}/errors"],
    before  => Service[$webserver],
  }

  # Create ssl directory
  file { "${webserver}_ssl":
    ensure  => directory,
    path    => "/etc/${webserver}/ssl",
    owner   => 'root',
    group   => 'root',
    mode    => '0700',
    require => Package[$webserver],
  }

  # Create FastCGI config
  file { $fastcgi_params_file_title:
    ensure => file,
    path   => "/etc/${webserver}/${fastcgi_params}",
    source => 'puppet:///modules/nginx/fastcgi_params',
    owner  => 'root',
    group  => 'root',
    mode   => '0600',
    notify => Service[$webserver],
  }

  # Create FastCGI PHP config
  file { "${webserver}_${fastcgi_php}":
    ensure  => file,
    path    => "/etc/${webserver}/snippets/${fastcgi_php}.conf",
    source  => 'puppet:///modules/nginx/fastcgi_php.conf',
    owner   => 'root',
    group   => 'root',
    mode    => '0600',
    require => File[$fastcgi_params_file_title, $snippets_file_title],
    notify  => Service[$webserver],
  }

  # Remove wrong FastCGI config
  file { [
      "/etc/${webserver}/fastcgi.conf",
      "/etc/${webserver}/snippets/fastcgi-php.conf",
      "/etc/${webserver}/snippets/${fastcgi_params}-php",
    ]:
      ensure  => absent,
      require => File[$snippets_file_title],
  }

  # Check if logrotate package exists
  if (defined(Package['logrotate'])) {
    basic_settings::io::logrotate { $webserver:
      path           => "/var/log/${webserver}/*.log",
      frequency      => 'daily',
      compress_delay => true,
      create_user    => $run_user,
      rotate_post    => "if [ -f /var/run/${webserver}.pid ]; then\n\t\tkill -USR1 \"\$(/usr/bin/cat /var/run/${webserver}.pid)\"\n\tfi",
    }
  }
}
