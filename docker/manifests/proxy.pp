# @summary Publishes Docker application routes through the shared Nginx proxy configuration.
#
# Declare docker and nginx first. This defined type owns only the vhost; callers own the Compose deployment and
# order this endpoint after it with require. Multiple endpoints can therefore share one Compose stack.
# The title determines the docker_compose_<title> vhost and log names. Removing the resource lets nginx's
# managed configuration directory retire the vhost.
#
# @example Publish a second HTTPS endpoint of an existing Compose project
#   include docker
#
#   # Provide the webserver for this endpoint.
#   include nginx
#
#   # The deployment can order this endpoint after its existing Compose resource.
#   docker::proxy { 'example_admin':
#     port                => 9443,
#     server_name         => 'admin.example.org',
#     ssl_certificate     => '/etc/letsencrypt/live/admin.example.org/fullchain.pem',
#     ssl_certificate_key => '/etc/letsencrypt/live/admin.example.org/privkey.pem',
#   }
#
# @param server_name
#   Public Nginx `server_name` value for the generated vhost.
#
# @param backlog
#   Shared TCP listener backlog passed to `nginx::server`. Defaults to `-1`, which adds no override. Zero inherits
#   the managed kernel limit; see `nginx::server::backlog` for prerequisites and shared-socket behavior.
#
# @param client_max_body_size
#   Optional `client_max_body_size` value for the generated Nginx vhost.
#
# @param content_security_policy
#   CSP header value passed to `nginx::server`.
#
# @param deferred
#   Shared deferred TCP accept setting passed to `nginx::server`. Defaults to `false`, which adds no override.
#   See `nginx::server::deferred` for shared-socket behavior.
#
# @param directives
#   Additional Nginx server-level directives passed to nginx::server. Defaults to an empty list. Use this for access
#   rules that must also cover the separately generated security.txt proxy location.
#
# @param extra_directives
#   Additional directives appended to the generated Nginx proxy location.
#
# @param host
#   Local upstream host used by Nginx for `proxy_pass`. The default is `127.0.0.1`.
#
# @param http2_enable
#   Enables HTTP/2 for the public HTTPS listener when certificates are present.
#
# @param http3_enable
#   Enables HTTP/3 for the public HTTPS listener when certificates are present.
#
# @param http_enable
#   Creates a public HTTP listener.
#
# @param https_force
#   Redirects public HTTP to HTTPS when public certificates are configured.
#
# @param multipath
#   Shared Multipath TCP listener setting passed to `nginx::server`. Defaults to `false`, which adds no override.
#   See `nginx::server::multipath` for platform requirements and shared-socket behavior.
#
# @param port
#   Optional upstream port for location /. Undef returns 404 there. A present proxy needs this or routes.
#
# @param read_timeout
#   Nginx proxy read timeout for long-lived requests and websocket sessions.
#
# @param referrer_policy
#   Referrer-Policy header value passed to `nginx::server`.
#
# @param reuseport
#   Shared TCP and QUIC listener setting passed to `nginx::server`. Defaults to `false`, which adds no override.
#   See `nginx::server::reuseport` for shared-socket behavior.
#
# @param routes
#   Additional literal path prefixes mapped to { port => Integer, uri => Optional path }. Default {} adds none.
#   Keys start with / and exclude the root path; use port for /. Paths accept letters, digits, /, _, ., ~ and -.
#   Omit uri to preserve the request URI; set it to replace the matched prefix, including trailing-slash semantics.
#   All routes share host, scheme, TLS verification, headers, timeouts and extra_directives.
#   No regex locations or variable expansion are supported. Server access rules also cover every route.
#
# @param scheme
#   Upstream scheme used by Nginx. The default is `https` so local proxy traffic is encrypted unless the caller
#   explicitly opts out with `http`.
#
# @param so_keepalive
#   Shared TCP keepalive setting passed unchanged to `nginx::server`. Defaults to `undef`, which adds no override.
#   See `nginx::server::so_keepalive` for accepted strings and shared-socket behavior.
#
# @param ssl_certificate
#   Public TLS certificate path for the generated Nginx vhost.
#
# @param ssl_certificate_key
#   Public TLS private key path for the generated Nginx vhost.
#
# @param ssl_certificate_trusted
#   Optional trusted certificate path for public OCSP configuration.
#
# @param ssl_session_cache
#   TLS session cache value passed to `nginx::server`. Defaults to `shared:SSL:10m`.
#
# @param ssl_session_timeout
#   TLS session timeout passed to `nginx::server`. Defaults to `10m` (ten minutes).
#
# @param ssl_trusted_certificate
#   Optional CA bundle path for verifying HTTPS upstream certificates.
#
# @param ssl_verify
#   Verifies HTTPS upstream certificates when `true`. The default is `false` so locally encrypted upstreams with
#   self-signed certificates keep working.
#
# @param strict_transport_security
#   HSTS header value passed to `nginx::server`.
#
# @param websocket
#   Adds common websocket upgrade directives when `true`.
#
# @param x_content_type_options
#   X-Content-Type-Options header value passed to `nginx::server`.
#
# @param x_frame_options
#   X-Frame-Options header value passed to `nginx::server`.
#
# @api public
define docker::proxy (
  String                      $server_name,
  Integer                     $backlog                   = -1,
  Optional[String]            $client_max_body_size      = undef,
  Variant[Boolean, String]    $content_security_policy   = true,
  Boolean                     $deferred                  = false,
  Array[String]               $directives                = [],
  Array[String]               $extra_directives          = [],
  Pattern[/\A[^\r\n]+\z/]     $host                      = '127.0.0.1',
  Boolean                     $http2_enable              = true,
  Boolean                     $http3_enable              = true,
  Boolean                     $http_enable               = true,
  Boolean                     $https_force               = true,
  Boolean                     $multipath                 = false,
  Optional[Integer[1, 65535]] $port                      = undef,
  Pattern[/\A[^\r\n]+\z/]     $read_timeout              = '86400',
  Variant[Boolean, String]    $referrer_policy           = true,
  Boolean                     $reuseport                 = false,
  Docker::ProxyRoutes         $routes                    = {},
  Enum['http', 'https']       $scheme                    = 'https',
  Optional[String]            $so_keepalive              = undef,
  Optional[String]            $ssl_certificate           = undef,
  Optional[String]            $ssl_certificate_key       = undef,
  Optional[String]            $ssl_certificate_trusted   = undef,
  String                      $ssl_session_cache         = 'shared:SSL:10m',
  String                      $ssl_session_timeout       = '10m',
  Optional[String]            $ssl_trusted_certificate   = undef,
  Boolean                     $ssl_verify                = false,
  Variant[Boolean, String]    $strict_transport_security = true,
  Boolean                     $websocket                 = true,
  Variant[Boolean, String]    $x_content_type_options    = true,
  Variant[Boolean, String]    $x_frame_options           = true,
) {
  # Endpoint configuration needs the same parent classes as the Compose proxy wrapper.
  if (defined(Class['nginx']) and defined(Class['docker'])) {
    # A proxy must publish at least one backend; route-only vhosts intentionally omit the root backend.
    if ($port != undef or !$routes.empty) {
      # Determine correct https_force value based on whether SSL is configured for the public vhost.
      $ssl_enable = ($ssl_certificate != undef and $ssl_certificate_key != undef)
      $https_force_correct = $ssl_enable ? {
        true    => $https_force,
        default => false,
      }

      # Set the Nginx proxy_ssl_verify directive from ssl_verify.
      $ssl_verify_value = $ssl_verify ? {
        true    => 'on',
        default => 'off',
      }

      # Share the names used by related resources and their dependencies.
      $file_basename = 'docker_compose'
      $https = 'https'

      $ssl_verify_directives = $scheme ? {
        $https => ["proxy_ssl_verify ${ssl_verify_value};"],
        default => [],
      }

      # Set the Nginx proxy_ssl_trusted_certificate directive when a certificate is configured for HTTPS.
      if ($scheme == $https and $ssl_trusted_certificate != undef) {
        # Pass the supplied trust store to Nginx for HTTPS upstream verification.
        $ssl_trusted_directives = [
          "proxy_ssl_trusted_certificate ${ssl_trusted_certificate};",
        ]
      } else {
        # Omit upstream trust-store directives when no HTTPS trust store is selected.
        $ssl_trusted_directives = []
      }

      # Determine websocket directives based on the boolean parameter.
      $websocket_directives = $websocket ? {
        true    => [
          'proxy_http_version 1.1;',
          'proxy_set_header Upgrade $http_upgrade;',
          'proxy_set_header Connection $connection_upgrade;',
        ],
        default => [],
      }

      # Base proxy directives are always included; SSL and websocket directives are conditional.
      $location_directives_base = [
        'proxy_set_header Host $host;',
        'proxy_set_header X-Real-IP $remote_addr;',
        'proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;',
        'proxy_set_header X-Forwarded-Host $host;',
        'proxy_set_header X-Forwarded-Proto $scheme;',
        "proxy_read_timeout ${read_timeout};",
      ]

      # Append optional proxy directives in their effective Nginx order.
      $shared_proxy_directives = concat(
        $location_directives_base,
        $ssl_verify_directives,
        $ssl_trusted_directives,
        $websocket_directives,
        $extra_directives,
      )

      # Render root and additional routes through the same upstream and header implementation.
      $root_route = $port ? {
        undef   => {},
        default => { '/' => { 'port' => $port } },
      }
      $upstream_routes = stdlib::merge($root_route, $routes)
      $rendered_routes = Hash($upstream_routes.map |$path, $route| {
        # An absent URI preserves the complete request path; a supplied URI replaces the matched prefix.
        $upstream_uri = $route['uri'] ? { undef => '', default => $route['uri'] }
        $upstream_url = "${scheme}://${host}:${route['port']}${upstream_uri}"
        [
          $path,
          concat(["proxy_pass ${upstream_url};"], $shared_proxy_directives),
        ]
      })

      # Keep unmatched application paths closed when no root backend is selected.
      $location_directives = $port ? {
        undef   => ['return 404;'],
        default => $rendered_routes['/'],
      }
      $locations = $rendered_routes.filter |$path, $route_directives| { $path != '/' }.map |$path, $route_directives| {
        { 'path' => $path, 'location_directives' => $route_directives }
      }

      # Keep access and error diagnostics in separate logs for this proxy.
      $access_log = "/var/log/nginx/${file_basename}_${name}_access.log combined buffer=32k flush=1m"
      $error_log = "/var/log/nginx/${file_basename}_${name}_error.log"

      # Publish the Compose stack with the prepared proxy settings.
      nginx::server { "${file_basename}_${name}":
        access_log                => $access_log,
        backlog                   => $backlog,
        client_max_body_size      => $client_max_body_size,
        content_security_policy   => $content_security_policy,
        deferred                  => $deferred,
        directives                => $directives,
        docroot                   => undef,
        error_log                 => $error_log,
        http2_enable              => $http2_enable,
        http3_enable              => $http3_enable,
        http_enable               => $http_enable,
        https_enable              => $ssl_enable,
        https_force               => $https_force_correct,
        location_directives       => $location_directives,
        locations                 => $locations,
        multipath                 => $multipath,
        php_fpm_enable            => false,
        referrer_policy           => $referrer_policy,
        reuseport                 => $reuseport,
        hostnames                 => $server_name,
        so_keepalive              => $so_keepalive,
        ssl_certificate           => $ssl_certificate,
        ssl_certificate_key       => $ssl_certificate_key,
        ssl_certificate_trusted   => $ssl_certificate_trusted,
        ssl_ocsp                  => $ssl_enable,
        ssl_session_cache         => $ssl_session_cache,
        ssl_session_timeout       => $ssl_session_timeout,
        strict_transport_security => $strict_transport_security,
        try_files                 => false,
        x_content_type_options    => $x_content_type_options,
        x_frame_options           => $x_frame_options,
      }
    } else {
      fail('docker::proxy requires proxy_port or at least one proxy_routes entry.')
    }
  } else {
    fail('docker::proxy requires the docker and nginx classes before creating a reverse proxy vhost.')
  }
}
