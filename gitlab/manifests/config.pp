# @summary Manages `/etc/gitlab/gitlab.rb` for an installed GitLab instance.
#
# This class renders the GitLab omnibus configuration and refreshes `gitlab-ctl reconfigure` when it changes. It depends
# on the main `gitlab` class so it can reuse the resolved server FQDN and installation state.
#
# @example Configure GitLab HTTPS and SSH settings
#   class { 'gitlab::config':
#     https               => true,
#     ssh_host            => 'source.example.org',
#     ssh_port            => 2222,
#     ssl_certificate     => '/etc/gitlab/ssl/fullchain.pem',
#     ssl_certificate_key => '/etc/gitlab/ssl/privkey.pem',
#   }
#
# @param back_type
#   Remote backup type. The default undef keeps archives local. Set 's3' to validate the S3 settings and upload.
#
# @param backup_settings
#   keep_time sets local retention in seconds for every backup type.
#   With back_type set to 's3', supply s3_endpoint (HTTPS origin) and s3_bucket (bucket name only).
#   s3_server_name selects the prefix <server>/gitlab/. It defaults to the host fact FQDN, then hostname.
#   Supply s3_access_key_id and s3_secret_access_key as Sensitive strings. s3_provider defaults to Other.
#   Addressing defaults to path style for Other and virtual-hosted for AWS. Override it with s3_force_path_style.
#   Omit s3_region to use the S3 client's default signing region.
#   s3_multipart_chunk_size sets the part size in bytes. Set s3_server_side_encryption to AES256 to request SSE-S3.
#   Set remote expiry with lifecycle rules on the GitLab prefix.
#
# @param database_shared_buffers
#   PostgreSQL shared buffer setting rendered into `gitlab.rb`.
#
# @param https
#   Enables HTTPS-related GitLab configuration. When certificates are omitted, the template enables Let's Encrypt
#   handling.
#
# @param logrotate_rotate
#   Optional logrotate retention count. `undef` inherits `basic_settings::io::log_rotate` when available, otherwise uses
#   12.
#
# @param puma_max_memory_mb
#   Puma memory limit in megabytes.
#
# @param puma_max_threads
#   Maximum Puma thread count.
#
# @param puma_worker_processes
#   Number of Puma worker processes.
#
# @param sidekiq_concurrency
#   Sidekiq concurrency value rendered into GitLab config.
#
# @param smtp_openssl_verify_mode
#   SMTP OpenSSL verification mode rendered into GitLab config.
#
# @param smtp_server
#   SMTP server. `undef` inherits `basic_settings::smtp_server` or falls back to `127.0.0.1`.
#
# @param ssh_host
#   SSH host advertised by GitLab. `undef` uses the resolved GitLab FQDN.
#
# @param ssh_port
#   SSH port advertised by GitLab.
#
# @param ssl_certificate
#   Optional TLS certificate path rendered into GitLab config.
#
# @param ssl_certificate_key
#   Optional TLS private key path rendered into GitLab config.
#
# @api public
class gitlab::config (
  Optional[Enum['s3']] $back_type                = undef,
  Hash[String, Any]    $backup_settings          = {},
  String               $database_shared_buffers  = '256MB',
  Boolean              $https                    = false,
  Optional[Integer]    $logrotate_rotate         = undef,
  Integer              $puma_max_memory_mb       = 128,
  Integer              $puma_max_threads         = 2,
  Integer              $puma_worker_processes    = 2,
  Integer              $sidekiq_concurrency      = 10,
  Enum['none', 'peer'] $smtp_openssl_verify_mode = 'none',
  Optional[String]     $smtp_server              = undef,
  Optional[String]     $ssh_host                 = undef,
  Integer              $ssh_port                 = 22,
  Optional[String]     $ssl_certificate          = undef,
  Optional[String]     $ssl_certificate_key      = undef,
) {
  # Require the GitLab parent before reading installation settings and rendering configuration.
  if (defined(Class['gitlab'])) {
    # Set variables
    $server_fdqn = $gitlab::server_fdqn_correct

    # Get logrotate rotate
    if ($logrotate_rotate == undef) {
      # Inherit central log retention when available, otherwise use the standalone default.
      if (defined(Class['basic_settings::io'])) {
        # Inherit the central log-retention count.
        $logrotate_rotate_correct = $basic_settings::io::log_rotate
      } else {
        # Keep twelve rotations when no central retention policy is available.
        $logrotate_rotate_correct = 12
      }
    } else {
      # Preserve the caller's log-retention count.
      $logrotate_rotate_correct = $logrotate_rotate
    }

    # Try to get smtp server
    if ($smtp_server == undef) {
      # Use the central SMTP relay when available, otherwise use the local relay.
      if ($gitlab::basic_settings_enable) {
        # Inherit the central SMTP relay.
        $smtp_server_correct = $basic_settings::smtp_server
      } else {
        # Fall back to the local SMTP relay without central settings.
        $smtp_server_correct = '127.0.0.1'
      }
    } else {
      # Use the explicitly supplied SMTP relay.
      $smtp_server_correct = $smtp_server
    }

    # Try to get smtp server
    if ($ssh_host == undef) {
      # Advertise the main server FQDN as the default SSH endpoint.
      $ssh_host_correct = $server_fdqn
    } else {
      # Advertise the caller's explicit SSH endpoint.
      $ssh_host_correct = $ssh_host
    }

    # Check if letsencrypt need to be enabled
    if ($https) {
      # Enable automatic certificate management only when HTTPS has no supplied certificate pair.
      if ($ssl_certificate == undef and $ssl_certificate_key == undef) {
        # Let GitLab obtain a certificate when HTTPS has no supplied certificate pair.
        $letsencrypt = true
      } else {
        # Leave certificate issuance disabled when a certificate is already supplied.
        $letsencrypt = false
      }
    } else {
      # Leave certificate issuance disabled for an HTTP-only frontend.
      $letsencrypt = false
    }

    # Select the remote backend before validating its configuration.
    if ($back_type == 's3') {
      # The selected S3 backend uses the shared validator and Fog's AWS driver for compatible endpoints.
      $s3_settings = assert_type(Gitlab::BackupSettings, $backup_settings)
      $backup = basic_settings::backup_s3($s3_settings + { 's3_enabled' => true })
      $backup_directory = "${$backup['s3_server_name']}/gitlab"
      $backup_credentials = {
        'aws_access_key_id'     => $backup['s3_access_key_id'],
        'aws_secret_access_key' => $backup['s3_secret_access_key'],
      }
    } else {
      # Local archives still use keep_time. Inactive S3 options may come from shared Hiera data.
      $local_settings = $backup_settings.filter |$key, $_value| { $key !~ /\As3_/ }
      $backup = assert_type(Gitlab::BackupSettings, $local_settings)
    }

    # Use the same exec titles in refresh and ordering relationships.
    $reconfigure_exec = 'gitlab_config_reconfigure'

    # Reload source list
    exec { $reconfigure_exec:
      command     => '/usr/bin/gitlab-ctl reconfigure',
      timeout     => 0,
      refreshonly => true,
    }

    # Protect the S3 key pair during rotation and when removing it from an existing configuration.
    file { '/etc/gitlab/gitlab.rb':
      ensure    => file,
      content   => Sensitive.new(template('gitlab/gitlab.rb', 'gitlab/backup.rb.erb')),
      backup    => false,
      show_diff => false,
      owner     => 'root',
      group     => 'root',
      mode      => '0600',
      notify    => Exec[$reconfigure_exec],
    }
  } else {
    fail('Class gitlab is not defined, but is required for gitlab::config')
  }
}
