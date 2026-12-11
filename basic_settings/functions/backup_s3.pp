# @summary Resolves the shared S3 destination and validates active backup uploads.
#
# @param settings
#   Typed backup settings from the calling module. Credentials stay Sensitive until the client file is rendered.
#
# @return [Hash] Settings with an effective provider, addressing mode, upload switch and server name.
function basic_settings::backup_s3(Hash $settings) >> Hash {
  # Generic S3 services use path addressing by default. AWS uses virtual-hosted addressing.
  $defaults = { 's3_provider' => 'Other' }
  $s3 = $defaults + $settings
  $enabled = $s3['s3_enabled'] in [true, 'yes']
  $path_style = $s3['s3_force_path_style'] ? {
    undef   => $s3['s3_provider'] != 'AWS',
    default => $s3['s3_force_path_style'] in [true, 'yes'],
  }

  # An explicit archive identity takes precedence over the machine's FQDN and short name.
  $networking = $facts['networking']
  $names = [
    $s3['s3_server_name'],
    $networking.dig('fqdn'),
    $networking.dig('hostname'),
  ].filter |$name| {
    $name =~ String[1]
  }
  $server = $enabled ? {
    true    => $names[0],
    default => $s3['s3_server_name'],
  }

  # An enabled client must have an HTTPS origin, an isolated prefix and both credentials.
  $error = if ($enabled) {
    # Split the HTTPS origin before checking the host type and the numeric port range.
    $endpoint = $s3['s3_endpoint']
    $origin = /\Ahttps:\/\/(?:([A-Za-z0-9.-]+?)\.?|\[([0-9A-Fa-f:]+)\])(?::([0-9]{1,5}))?\/?\z/
    $valid_endpoint = if ($endpoint =~ String[1] and $endpoint =~ $origin) {
      # Capture the address and port before any further matches.
      $host = $1
      $ipv6 = $2
      $port = $3
      $valid_host = $host =~ Stdlib::Fqdn or $ipv6 =~ Stdlib::IP::Address::V6::Nosubnet
      $valid_host and ($port == undef or Integer($port, 10) =~ Integer[1, 65535])
    } else {
      false
    }

    # The bucket must be a name without an object path.
    $bucket = $s3['s3_bucket']
    $valid_bucket = $bucket =~ Pattern[/\A[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]\z/] and $bucket !~ /\.\./

    # Reject generic host identities that would merge several servers into one backup prefix.
    $valid_server = $server =~ Pattern[/\A[A-Za-z0-9_-][A-Za-z0-9._-]*\z/] and
      $server.downcase !~ /\A(?:localhost|localhost6|ip6-localhost)(?:\.|\z)/

    # Neither client can read an empty or multiline credential from its configuration.
    $valid_keys = [
      $s3['s3_access_key_id'],
      $s3['s3_secret_access_key'],
    ].all |$key| {
      $key =~ Sensitive and $key.unwrap !~ /\A\z|\A\s|\s\z|[[:cntrl:]]/
    }

    # Diagnose the first invalid part without exposing the configured values.
    if (!$valid_endpoint) {
      's3_endpoint must be an HTTPS origin with an optional port from 1 to 65535'
    } elsif (!$valid_bucket) {
      's3_bucket must be a bucket name without a path'
    } elsif (!$valid_server) {
      's3_server_name must identify a unique server for its backup prefix'
    } elsif (!$valid_keys) {
      'S3 uploads require both protected credentials as nonempty single lines without surrounding whitespace'
    } else {
      undef
    }
  } else {
    undef
  }

  # Return effective settings only after successful validation of the active destination.
  if ($error == undef) {
    # Share the effective settings with both backup clients.
    $s3 + {
      's3_enabled'          => $enabled,
      's3_force_path_style' => $path_style,
      's3_server_name'      => $server,
    }
  } else {
    fail($error)
  }
}
