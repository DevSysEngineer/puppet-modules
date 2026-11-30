# @summary Deploys the bundled Nextcloud All-in-One (AIO) Docker Compose stack.
#
# This defined type deploys only the AIO mastercontainer through docker::compose. AIO creates and owns its sibling
# containers through the Docker socket, including Apache and the database. Compose prepares the private host
# directory /opt/docker/<title>/backup; select that host path in AIO to use it for local backups. AIO configures
# its Borg backup container itself, without a backup mount or environment setting in the mastercontainer.
# Declare docker first; basic_settings::systemd is needed to start the stack through the shared Compose service.
# The resource title names the managed Compose project. AIO's fixed container and volume names allow only ONE AIO
# installation per Docker daemon, regardless of that title or the chosen ports. Multiple installations require
# separate VMs or Docker daemons, as documented in
# https://github.com/nextcloud/all-in-one/blob/main/multiple-instances.md.
# This wrapper uses the local rootful Docker daemon. Compose monitoring covers the mastercontainer only.
#
# The Compose systemd service starts AIO's containers through /daily-backup.sh with START_CONTAINERS=1 after
# starting the mastercontainer. On stop, STOP_CONTAINERS=1 stops AIO's containers before Compose stops the master.
# Compose uses stop to retain the containers and shared nextcloud-aio network. Neither hook enables DAILY_BACKUP.
# Before initial setup through the AIO interface, the upstream script exits successfully without lifecycle actions.
#
# The application upstream is HTTP on loopback because APACHE_PORT enables AIO's external reverse-proxy mode.
# The admin upstream remains self-signed HTTPS on loopback. Optional server_name and admin_server_name publish these
# endpoints through the shared docker::proxy configuration, with docker::compose::proxy owning the application stack.
# Both public endpoints request deferred, reuseport, so_keepalive on and multipath through nginx::server; its listener
# option contracts define shared-socket behavior and platform requirements.
# Both use backlog 0 to inherit basic_settings::kernel::connection_max when that class is declared.
# The application proxy enables sendfile, aio threads and aio_write at server level; Nginx requires --with-threads.
# Public endpoints require a certificate and key; the certificate must cover every configured public name.
# Without an admin vhost, use an SSH tunnel to the local admin_port to access the admin interface over HTTPS.
# Configure the application domain in AIO after providing its HTTPS reverse proxy; domain validation stays enabled.
# Without server_name, the deployment must provide that HTTPS proxy separately on the same host.
#
# Present stacks always apply this deployment's global OCC defaults (`allow_local_remote_servers`, `default_quota`,
# `default_language`, `default_locale`, `default_phone_region`, `default_app`, `files_max_chunk_size`,
# `skeleton_directory`) through
# `docker::nextcloud::occ`. Puppet only writes on an actual difference. These settings are always managed, with
# configurable values. App Store link visibility, Talk recording settings, SMTP and objectstore selections are optional;
# use `docker::nextcloud::occ` for other settings.
# Until AIO initialization completes, these resources are skipped without writing configuration. Finish setup through
# the admin UI; the first Puppet run with a successful installation check applies any differing settings.
#
# Present stacks query Nextcloud's mimetype migration setup check through docker::nextcloud::occ. The installed OCC
# command must support selecting a setup check by class. The read-only command repeats after the unchanged-state
# guard; only a warning on that read produces a change and refresh.
# A warning notifies the single ${name}_maintenance_repair_expensive OCC resource, which runs all expensive repair
# steps with a one-hour timeout. Other detectors may notify this same resource. It runs only on refresh, still behind
# the installation guard. Success makes no change; a failed or unreadable setup check fails without starting repair.
#
# Optional objectstore selections use the same guarded OCC path. Referenced stores must already exist or be declared
# with docker::nextcloud::s3 and ensure present for this deployment; matching registrations run before selection.
# Selecting primary object storage does not migrate existing files; prepare storage migration and backups first.
#
# Optional Talk bitrates are checked on every Puppet run in nextcloud-aio-talk, independently of OCC installation.
# Both [backend-1] and [mcu] in /conf/signaling.conf must exist exactly once, with one numeric entry per managed key
# in each section. Unexpected configuration or failed reads/writes fail without restarting signaling.
# Missing or stopped Talk containers are skipped without starting them. Guards only read, including during --noop.
# One configuration action notifies one refresh-only `dinitctl --system restart signaling`; a failed restart fails
# the Puppet run. AIO regenerates the configuration on container startup, so overrides return on the next Puppet run.
# Restarting signaling can disrupt active calls; perform the first integration test outside active calls.
# The container image supplies sh, awk, sed with -i support, and dinitctl. No additional packages or scripts are
# installed.
#
# Optional Talk recording settings manage spreed app configuration through the guarded OCC path, without restarting
# containers. AIO owns the Talk app; configure a working recording server and suitable task-processing providers
# separately before enabling transcription or summaries. This wrapper does not install or configure AI providers.
#
# SMTP shares docker::authentik's parameter names, relay fallback and Sensitive password contract. A resolved relay
# manages mail_smtpmode, mail_smtphost, mail_smtpsecure and boolean mail_smtpauth. Port, timeout, sender and credentials
# are only written when supplied. Omitting these optional values does not remove previously stored values, but
# omitting credentials disables authentication. All mail settings use docker::nextcloud::occ with typed JSON guards;
# no config.php content is managed directly. Nextcloud supports implicit SSL or automatic STARTTLS, not enforced
# STARTTLS; tls is rejected. See
# https://docs.nextcloud.com/server/stable/admin_manual/configuration_server/email_configuration.html.
#
# @example Deploy Nextcloud AIO behind Nginx with both endpoints published
#   include basic_settings
#
#   # Install the runtime after declaring the shared host integration.
#   class { 'docker': }
#
#   # Provide the webserver used by the public endpoints.
#   class { 'nginx': }
#
#   # The certificate must include both cloud.example.org and cloud-admin.example.org.
#   docker::nextcloud { 'nextcloud':
#     server_name         => 'cloud.example.org',
#     admin_server_name   => 'cloud-admin.example.org',
#     admin_whitelist_ips => ['192.0.2.10', '2001:db8::/32'],
#     smtp_server         => 'smtp.example.org',
#     ssl_certificate     => '/etc/letsencrypt/live/cloud.example.org/fullchain.pem',
#     ssl_certificate_key => '/etc/letsencrypt/live/cloud.example.org/privkey.pem',
#   }
#
# @param admin_port
#   Local host port bound to the mastercontainer's HTTPS admin UI on 127.0.0.1. Defaults to 8080 and is written as
#   AIO_ADMIN_PORT. Nginx uses the same upstream port when admin_server_name is set. Must differ from port;
#   ports 80 and 443 are unavailable when either Nginx proxy is enabled. The container's own port remains 8080.
#
# @param admin_server_name
#   Optional public Nginx `server_name` for the AIO admin UI. When set, creates an HTTPS vhost on the standard Nginx
#   listeners with upstream `https://127.0.0.1:<admin_port>`. When unset, access remains local or through an SSH tunnel.
#
# @param admin_whitelist_ips
#   IPv4/IPv6 addresses or CIDR networks allowed through the admin vhost when admin_server_name is set. A nonempty
#   list adds allow rules followed by deny all at server level. Defaults to []; an empty list leaves access
#   unrestricted.
#   Uses the client address seen by Nginx. Does not restrict the application vhost or direct access to admin_port.
#
# @param allow_local_remote_servers
#   Allows requests to remote servers with local addresses, such as federated shares and webcal services, when true.
#   Defaults to false, retaining Nextcloud's restriction on these requests. Enable only for required local integrations.
#   Written through OCC `config:system:set allow_local_remote_servers` with `--type=boolean`.
#
# @param appstore_link_shown
#   Optional visibility of the App Store link in the app menu for users without admin rights. False hides the link;
#   true shows it. Defaults to undef: leave the stored value unmanaged, including when a previously supplied value
#   is omitted. Applies only with ensure present after Nextcloud installation, without restarting containers.
#   Writes core appstore_link_shown through OCC `config:app:set` with `--type=boolean` and compares the JSON string
#   returned by `config:app:get`: "1" for true and "0" for false.
#   Requires a Nextcloud version supporting this setting; does not disable the App Store or app installation.
#
# @param default_app
#   Global default app written through OCC `config:system:set defaultapp`.
#
# @param default_language
#   Global default language written through OCC `config:system:set default_language`.
#
# @param default_locale
#   Global default locale written through OCC `config:system:set default_locale`.
#
# @param default_phone_region
#   Global default phone region written through OCC `config:system:set default_phone_region`.
#
# @param default_quota
#   Global default storage quota written through OCC `config:app:set files default_quota`.
#
# @param ensure
#   Defaults to present. Delegates project lifecycle to `docker::compose`. Stop the Compose systemd service to stop
#   AIO's containers and then the mastercontainer, and follow the Compose removal contract. Absent removes the
#   project directory, including its local backup directory; preserve backups elsewhere first. AIO volumes remain.
#
# @param files_max_chunk_size
#   Maximum upload chunk size in bytes, written through OCC `config:app:set files max_chunk_size`.
#   Defaults to 10485760 (10 MiB); 0 disables chunking.
#
# @param image_tag
#   Docker image tag for the mastercontainer, written as `NEXTCLOUD_TAG`. Defaults to `latest`, matching upstream AIO
#   guidance not to pin the mastercontainer image; AIO manages the versions of the containers it spawns separately.
#
# @param monitoring_detail_limit
#   Maximum number of diagnostic characters emitted before the Compose monitoring `Interpretation:` section.
#
# @param monitoring_expected_exited
#   Container names that are allowed to be exited without making the stack critical, such as one-shot migration
#   containers.
#
# @param monitoring_health_required
#   Container names that must have a healthy Docker health state.
#
# @param monitoring_interval
#   Monitoring interval in seconds for the Compose stack check.
#
# @param monitoring_orphan_critical
#   Treats orphaned Compose containers as critical when `true`.
#
# @param monitoring_profiles
#   Compose profiles passed to the monitoring check.
#
# @param monitoring_starting_grace
#   Grace period in seconds before starting containers are considered a problem.
#
# @param monitoring_timeout
#   Timeout in seconds for the Compose stack monitoring check.
#
# @param objectstore_default
#   Named primary objectstore for newly created users, written through OCC `config:system:set objectstore default`.
#   Defaults to undef, leaving the stored selection unmanaged, including when a previously supplied value is omitted.
#   Existing users retain their store mapping; changing this value does not migrate their files.
#
# @param objectstore_root
#   Named primary objectstore for files outside user storage, written through OCC `config:system:set objectstore root`.
#   Defaults to undef, leaving the stored selection unmanaged, including when a previously supplied value is omitted.
#   Nextcloud uses objectstore default when no root selection is stored. Changing this value does not migrate files.
#
# @param port
#   Local HTTP upstream port written as APACHE_PORT and used by Nginx. Defaults to 11000 and binds to 127.0.0.1.
#   Port 443 selects AIO's integrated HTTPS mode and is not supported here. Must differ from admin_port;
#   port 80 is also unavailable when either Nginx proxy is enabled.
#
# @param server_name
#   Optional public hostname for Nextcloud; defaults to undef. Configure this same domain in the AIO interface.
#   When set, also maps this hostname to host-gateway in the mastercontainer through Compose extra_hosts.
#   Present deployments copy that mapping to nextcloud-aio-* siblings listed in the docker_containers fact.
#   Its name-to-properties hash supplies each container's path under the default /var/lib/docker/containers/ root.
#   Each sibling gets a guarded exec after Compose that updates path + hosts in place as root on the Docker host.
#   Missing hosts files are skipped; newly created containers are covered by the next run's fact snapshot.
#   A failed or empty master lookup prevents the write and fails the exec. Only the master needs Docker exec and awk;
#   child containers need no shell or tools and may have a read-only root filesystem. The docker class supplies the
#   host tools. Docker owns the remaining hosts content; Puppet adds no management header or retirement cleanup.
#   Undef omits that mapping and leaves the application proxy to the deployment; a same-host HTTPS proxy is still
#   required.
#
# @param skeleton_directory
#   Global default skeleton directory written through OCC `config:system:set skeletondirectory`. The default is an
#   empty string, matching upstream AIO's own recommendation to disable the sample-content skeleton.
#
# @param smtp_from
#   Optional plain sender address, split into `mail_from_address` and `mail_domain`. Undef or empty leaves both keys
#   unmanaged so Nextcloud supplies its own sender. Display names are not supported.
#
# @param smtp_password
#   Optional Sensitive password written as mail_smtppassword. Undef or empty omits the key. Requires a nonempty
#   smtp_username; newlines are rejected without logging the password. No authentication method
#   is imposed. Commands, guards and output use the protection in docker::nextcloud::occ; credentials remain
#   visible to administrators who can inspect process arguments.
#
# @param smtp_port
#   Optional relay port written as integer `mail_smtpport`. Undef leaves it unmanaged; Nextcloud defaults to 25.
#
# @param smtp_security
#   Transport mode: none writes an empty mail_smtpsecure for automatic STARTTLS when the relay offers it; ssl
#   writes ssl for implicit TLS. Defaults to none. The tls mode is rejected because Nextcloud cannot enforce
#   STARTTLS. Selecting ssl does not change the port; supply the port required by your relay.
#
# @param smtp_server
#   Optional relay written as mail_smtphost. Undef or empty inherits a nonempty
#   basic_settings::smtp_server when that class is declared. A relay selects SMTP mode and manages transport and
#   authentication. Without a relay, mail settings remain unmanaged; additional SMTP options require a relay.
#
# @param smtp_timeout
#   Optional timeout in seconds written as integer `mail_smtptimeout`. Undef leaves it unmanaged;
#   Nextcloud defaults to 10.
#
# @param smtp_username
#   Optional user written as mail_smtpname. Undef or empty omits the key. Authentication requires both a nonempty
#   username and password. With a relay, mail_smtpauth is true for a complete pair and false without credentials.
#   Omitted credential keys are not written or deleted; existing values remain stored but unused.
#
# @param ssl_certificate
#   Public TLS certificate path for the generated Nginx vhosts; required when either public name is set.
#   One certificate is shared by both endpoints and must cover both names when both are published.
#
# @param ssl_certificate_key
#   Public TLS private key path; required when either public name is set.
#
# @param ssl_certificate_trusted
#   Optional trusted certificate path for public OCSP configuration.
#
# @param ssl_verify
#   Verifies only the admin upstream certificate. Defaults to false for AIO's self-signed admin certificate, even
#   after domain setup. True requires a matching proxy_ssl_name and proxy_ssl_trusted_certificate configured through
#   nginx http_directives. The application upstream uses HTTP and does not consume this setting.
#
# @param talk_call_recording_summary
#   Optional automatic summaries of Talk call recordings. True writes yes and false writes no to spreed
#   call_recording_summary with --type=string. Requires working transcription and a text-processing provider.
#   Undef leaves the stored value unmanaged, including when a previously supplied value is omitted.
#   Applies only with ensure present after Nextcloud installation, without restarting containers.
#
# @param talk_call_recording_summary_prompt
#   Optional nonempty instruction for Talk recording summaries, stored as spreed call_recording_summary_prompt.
#   Supply the desired language and reporting instructions from consumer data; no prompt is imposed by this wrapper.
#   Undef preserves the stored prompt, including when a previously supplied value is omitted.
#   Applies only with ensure present after Nextcloud installation, without enabling summaries or restarting containers.
#
# @param talk_call_recording_transcription
#   Optional automatic transcription of Talk call recordings. True writes yes and false writes no to spreed
#   call_recording_transcription with --type=string. Requires a working recording server and audio-to-text provider.
#   Undef leaves the stored value unmanaged, including when a previously supplied value is omitted.
#   Applies only with ensure present after Nextcloud installation, without restarting containers.
#
# @param talk_max_screen_bitrate
#   Optional maximum screen-sharing bitrate in bit/s, as a positive integer. Defaults to undef: leave both stored
#   maxscreenbitrate values untouched, including when a previously managed value is omitted. Only ensure present
#   enables management; both bitrates share one update and one signaling restart when configuration changes.
#
# @param talk_max_stream_bitrate
#   Optional maximum camera bitrate in bit/s, as a positive integer; 10485760 is approximately 10.5 Mbit/s.
#   Defaults to undef: leave both stored maxstreambitrate values untouched, including when a previously managed
#   value is omitted. Only ensure present enables management. With both bitrates undef, no bitrate actions are declared.
#
# @param target
#   `basic_settings::systemd` target suffix that should bind to the generated Compose service. The default is
#   `services`.
#
# @api public
define docker::nextcloud (
  Integer[1, 65535]                     $admin_port                         = 8080,
  Optional[String[1]]                   $admin_server_name                  = undef,
  Array[Stdlib::IP::Address]            $admin_whitelist_ips                = [],
  Boolean                               $allow_local_remote_servers         = false,
  Optional[Boolean]                     $appstore_link_shown                = undef,
  String[1]                             $default_app                        = 'files',
  String[1]                             $default_language                   = 'nl',
  String[1]                             $default_locale                     = 'nl_NL',
  String[1]                             $default_phone_region               = 'NL',
  String[1]                             $default_quota                      = '10 GB',
  Enum['present', 'absent']             $ensure                             = present,
  Integer[0]                            $files_max_chunk_size               = 10485760,
  Pattern[/\A[^\r\n]+\z/]               $image_tag                          = 'latest',
  Integer                               $monitoring_detail_limit            = 6000,
  Array[Pattern[/\A[A-Za-z0-9_.-]+\z/]] $monitoring_expected_exited         = [],
  Array[Pattern[/\A[A-Za-z0-9_.-]+\z/]] $monitoring_health_required         = [],
  Integer                               $monitoring_interval                = 300,
  Boolean                               $monitoring_orphan_critical         = false,
  Array[Pattern[/\A[A-Za-z0-9_.-]+\z/]] $monitoring_profiles                = [],
  Integer                               $monitoring_starting_grace          = 300,
  Integer                               $monitoring_timeout                 = 60,
  Optional[String[1]]                   $objectstore_default                = undef,
  Optional[String[1]]                   $objectstore_root                   = undef,
  Integer[1, 65535]                     $port                               = 11000,
  Optional[String[1]]                   $server_name                        = undef,
  String                                $skeleton_directory                 = '',
  Optional[Pattern[/\A[^\r\n]*\z/]]     $smtp_from                          = undef,
  Optional[Sensitive[String]]           $smtp_password                      = undef,
  Optional[Integer[1, 65535]]           $smtp_port                          = undef,
  Enum['none', 'tls', 'ssl']            $smtp_security                      = 'none',
  Optional[Pattern[/\A[^\r\n]*\z/]]     $smtp_server                        = undef,
  Optional[Integer[1]]                  $smtp_timeout                       = undef,
  Optional[Pattern[/\A[^\r\n]*\z/]]     $smtp_username                      = undef,
  Optional[String]                      $ssl_certificate                    = undef,
  Optional[String]                      $ssl_certificate_key                = undef,
  Optional[String]                      $ssl_certificate_trusted            = undef,
  Boolean                               $ssl_verify                         = false,
  Optional[Boolean]                     $talk_call_recording_summary        = undef,
  Optional[String[1]]                   $talk_call_recording_summary_prompt = undef,
  Optional[Boolean]                     $talk_call_recording_transcription  = undef,
  Optional[Integer[1]]                  $talk_max_screen_bitrate            = undef,
  Optional[Integer[1]]                  $talk_max_stream_bitrate            = undef,
  String                                $target                             = 'services',
) {
  # Nginx is only required when at least one of the two AIO endpoints is published.
  $nginx_required = ($ensure == present and ($server_name != undef or $admin_server_name != undef))

  # Public AIO endpoints need TLS; HTTP upstream and admin ports must be distinct and leave Nginx's listeners free.
  $ports_valid = ($port != 443 and $port != $admin_port
    and (!$nginx_required or !($port in [80, 443] or $admin_port in [80, 443])))
  $tls_valid = (!$nginx_required or ($ssl_certificate != undef and $ssl_certificate != ''
    and $ssl_certificate_key != undef and $ssl_certificate_key != ''))
  if ($ensure == absent or ($ports_valid and $tls_valid)) {
    # Require Docker before creating the Compose stack; a public vhost also needs Nginx.
    if (defined(Class['docker'])) {
      # Require Nginx only when at least one AIO endpoint will get a public vhost.
      if ($nginx_required == false or defined(Class['nginx'])) {
        # Present stacks own deployment and configuration; retirement delegates only removal to Compose.
        if ($ensure == present) {
          # Prepare /opt/docker/<title>/backup through Compose's directory owner; AIO selects the host path in its UI.
          $project_directories = {
            'backup' => {
              'mode' => '0700',
            },
          }

          # Get the IP version from the parent docker class, which inherits it from basic_settings::network or kernel.
          $ip_version = $docker::ip_version

          # Both the Compose listeners and Nginx upstreams receive their ports from this interface.
          $env_content = Sensitive.new(template('docker/nextcloud/nextcloud.env'))

          # AIO owns its sibling containers; use its lifecycle entry point without enabling daily backups.
          $start_post_commands = [
            '/usr/bin/docker exec --env START_CONTAINERS=1 nextcloud-aio-mastercontainer /daily-backup.sh',
          ]
          $stop_pre_commands = [
            '/usr/bin/docker exec --env STOP_CONTAINERS=1 nextcloud-aio-mastercontainer /daily-backup.sh',
          ]

          # Share the names used by related resources and their dependencies.
          $allow_local_remote_servers_name = 'allow_local_remote_servers'
          $default_language_name = 'default_language'
          $default_locale_name = 'default_locale'
          $default_phone_region_name = 'default_phone_region'
          $default_quota_name = 'default_quota'
          $defaultapp = 'defaultapp'
          $files = 'files'
          $maintenance_repair_expensive = 'maintenance_repair_expensive'
          $max_chunk_size = 'max_chunk_size'
          $skeletondirectory = 'skeletondirectory'
          $smtp = 'smtp'
          $ssl = 'ssl'
          $compose_stop_mode = 'stop'
          $system = 'system'
          $tls = 'tls'

          # Use the proxy wrapper only when the Nextcloud application itself is published.
          if ($server_name != undef) {
            docker::compose::proxy { $name:
              ensure                     => $ensure,
              backlog                    => 0,
              client_max_body_size       => '0', # lint:ignore:140chars Nextcloud handles large file uploads itself; do not cap the request body at the proxy.
              compose                    => template('docker/nextcloud/nextcloud.yaml'),
              compose_stop_action        => $compose_stop_mode,
              content_security_policy    => false, # Nextcloud ships its own CSP; avoid a conflicting proxy-level policy.
              deferred                   => true,
              directives                 => ['sendfile on;', 'aio threads;', 'aio_write on;'],
              env                        => $env_content,
              monitoring_detail_limit    => $monitoring_detail_limit,
              monitoring_expected_exited => $monitoring_expected_exited,
              monitoring_health_required => $monitoring_health_required,
              monitoring_interval        => $monitoring_interval,
              monitoring_orphan_critical => $monitoring_orphan_critical,
              monitoring_profiles        => $monitoring_profiles,
              monitoring_starting_grace  => $monitoring_starting_grace,
              monitoring_timeout         => $monitoring_timeout,
              multipath                  => true,
              project_directories        => $project_directories,
              port                       => $port,
              extra_directives           => [
                'proxy_buffering off;',
                'proxy_request_buffering off;',
                'proxy_socket_keepalive on;',
              ],
              read_timeout               => '3610s',
              scheme                     => 'http', # AIO disables application TLS when APACHE_PORT selects external proxy mode.
              reuseport                  => true,
              server_name                => $server_name,
              so_keepalive               => 'on',
              ssl_certificate            => $ssl_certificate,
              ssl_certificate_key        => $ssl_certificate_key,
              ssl_certificate_trusted    => $ssl_certificate_trusted,
              ssl_session_cache          => 'shared:SSL:10m',
              ssl_session_timeout        => '1d',
              start_post_commands        => $start_post_commands,
              stop_pre_commands          => $stop_pre_commands,
              target                     => $target,
              require                    => Class['docker'],
            }

            # Facts describe running containers before this catalog; AIO siblings created later wait for the next run.
            $containers = $facts['docker_containers'] ? {
              undef   => {},
              default => $facts['docker_containers'],
            }
            $aio_child_containers = $containers.filter |String $container, Hash $properties| {
              $container =~ /^nextcloud-aio-/ and $container != 'nextcloud-aio-mastercontainer'
            }

            # Each resource reports failures for one AIO sibling; container discovery remains solely in Facter.
            $aio_child_containers.each |String $container, Hash $properties| {
              # Read Docker's chosen host-gateway from the master, shared by each command and its read-only guard.
              $host_shell = stdlib::shell_escape($server_name)
              $host_address_awk_shell = stdlib::shell_escape('$2 == host { print $1; exit }')
              $host_address_command = join([
                'ADDRESS=$(/usr/bin/docker exec nextcloud-aio-mastercontainer',
                "awk -v host=${host_shell} ${host_address_awk_shell} /etc/hosts) || exit 1",
              ], ' ')

              # A failed or empty master lookup must never produce an empty mapping.
              $host_address_check = '[ -n "$ADDRESS" ] || exit 1'

              # Ignore whitespace differences but reject stale entries even when a correct entry also exists.
              $host_mapping_awk_shell = stdlib::shell_escape(join([
                '$2 == host { if ($1 == ip) { found=1 } else { stale=1 } }',
                'END { exit !(found && !stale) }',
              ], ' '))

              # Docker mounts /etc/hosts separately: buffer the replacement securely, then overwrite the existing inode.
              $host_mapping_script = @(HOSTS_SCRIPT)
                # Resolve host tools supplied by the docker class.
                AWK=$(command -v awk) || exit 1
                MKTEMP=$(command -v mktemp) || exit 1
                CAT=$(command -v cat) || exit 1
                RM=$(command -v rm) || exit 1

                # A replaced container's old path must not be recreated after fact collection.
                [ -f "$2" ] || exit 0

                # Keep cleanup active on success, write failure and handled signals.
                HOSTS_TMP=$($MKTEMP) || exit 1
                trap '$RM -f "$HOSTS_TMP"' 0
                trap 'exit 1' 1 2 15

                # Docker owns this file; replace only the hostname mapping without adding a management header.
                $AWK -v host="$1" '$2 != host { print }' "$2" > "$HOSTS_TMP" &&
                    printf '%s\t%s\n' "$3" "$1" >> "$HOSTS_TMP" &&
                    [ -f "$2" ] &&
                    $CAT "$HOSTS_TMP" > "$2"
                exit $?
                | HOSTS_SCRIPT
              $host_mapping_script_shell = stdlib::shell_escape($host_mapping_script)

              # The fact's directory path ends with a slash and identifies this container instance, not its name.
              $hosts_path = "${properties['path']}hosts"
              $hosts_path_shell = stdlib::shell_escape($hosts_path)
              $host_mapping_command = join([
                $host_address_command,
                $host_address_check,
                "/bin/sh -c ${host_mapping_script_shell} puppet-host-mapping ${host_shell} ${hosts_path_shell} \"\$ADDRESS\"",
              ], "\n")
              $host_mapping_unless = join([
                $host_address_command,
                $host_address_check,
                "/usr/bin/awk -v ip=\"\$ADDRESS\" -v host=${host_shell} ${host_mapping_awk_shell} ${hosts_path_shell}",
              ], "\n")

              exec { "${name}_host_mapping_${container}":
                command  => $host_mapping_command,
                onlyif   => "test -f ${hosts_path_shell}",
                provider => shell,
                unless   => $host_mapping_unless,
                user     => 'root',
                require  => [
                  Class['docker'],
                  Docker::Compose::Proxy[$name],
                ],
              }
            }
          } else {
            docker::compose { $name:
              ensure                     => $ensure,
              compose                    => template('docker/nextcloud/nextcloud.yaml'),
              stop_action                => $compose_stop_mode,
              env                        => $env_content,
              monitoring_detail_limit    => $monitoring_detail_limit,
              monitoring_expected_exited => $monitoring_expected_exited,
              monitoring_health_required => $monitoring_health_required,
              monitoring_interval        => $monitoring_interval,
              monitoring_orphan_critical => $monitoring_orphan_critical,
              monitoring_profiles        => $monitoring_profiles,
              monitoring_starting_grace  => $monitoring_starting_grace,
              monitoring_timeout         => $monitoring_timeout,
              project_directories        => $project_directories,
              start_post_commands        => $start_post_commands,
              stop_pre_commands          => $stop_pre_commands,
              target                     => $target,
              require                    => Class['docker'],
            }
          }

          # Check Talk on each run, even when AIO has regenerated its configuration since the previous run.
          if ($talk_max_stream_bitrate != undef or $talk_max_screen_bitrate != undef) {
            # Empty arguments leave the corresponding key unmanaged, without resetting a previous override.
            $talk_stream_value = $talk_max_stream_bitrate ? {
              undef   => '',
              default => String($talk_max_stream_bitrate),
            }
            $talk_screen_value = $talk_max_screen_bitrate ? {
              undef   => '',
              default => String($talk_max_screen_bitrate),
            }

            # Share validation between the read-only guard and mutation; emit only numeric sed edits, never configuration.
            $talk_bitrate_inspect = @(TALK_INSPECT)
              AWK=$(command -v awk) || exit 1
              EDITS=$($AWK -v stream="$1" -v screen="$2" '
                  BEGIN { wanted["maxstreambitrate"] = stream; wanted["maxscreenbitrate"] = screen }
                  /^[ \t]*\[/ {
                      if ($0 !~ /^[ \t]*\[[^][]+\][ \t]*([#;].*)?$/) bad = 1
                      section = $0
                      sub(/^[ \t]*\[[ \t]*/, "", section)
                      sub(/[ \t]*\].*$/, "", section)
                      sections[section]++
                      next
                  }
                  section == "backend-1" || section == "mcu" {
                      line = $0
                      sub(/^[ \t]*/, "", line)
                      key = line
                      sub(/[^a-zA-Z0-9_].*$/, "", key)
                      if (!(key in wanted) || wanted[key] == "") next
                      seen[section, key]++
                      if (line !~ ("^" key "[ \t]*=[ \t]*[0-9]+[ \t]*([#;].*)?$")) bad = 1
                      sub(/^[^=]*=[ \t]*/, "", line)
                      sub(/[ \t]*([#;].*)?$/, "", line)
                      if ("x" line != "x" wanted[key]) edits = edits NR "s/[0-9][0-9]*/" wanted[key] "/;\n"
                  }
                  END {
                      if (sections["backend-1"] != 1 || sections["mcu"] != 1) bad = 1
                      for (key in wanted)
                          if (wanted[key] != "" && (seen["backend-1", key] != 1 || seen["mcu", key] != 1)) bad = 1
                      if (bad) exit 1
                      printf "%s", edits
                  }
              ' < /conf/signaling.conf) || exit 1
              | TALK_INSPECT

            # Use the same exec titles in refresh and ordering relationships.
            $aio_talk = 'nextcloud-aio-talk'
            $puppet_talk_bitrate = 'puppet-talk-bitrate'
            $signaling = 'signaling'
            $talk_signaling_restart = 'talk_signaling_restart'

            # sed -i stages the replacement; validation must succeed before any write, preserving AIO-owned content and mode.
            $talk_bitrate_write = join([
              $talk_bitrate_inspect,
              'SED=$(command -v sed) || exit 1',
              "[ -z \"\$EDITS\" ] || \$SED -i -e \"\$EDITS\" /conf/${signaling}.conf",
            ], "\n")
            $talk_bitrate_unless = join([$talk_bitrate_inspect, '[ -z "$EDITS" ]'], "\n")

            # A trivial container guard skips unavailable Talk containers without hiding configuration read/write failures.
            docker::compose::exec { "${name}_talk_bitrates":
              command        => [
                '/bin/sh',
                '-c',
                $talk_bitrate_write,
                $puppet_talk_bitrate,
                $talk_stream_value,
                $talk_screen_value,
              ],
              compose_name   => $name,
              container_name => $aio_talk,
              onlyif         => ['/bin/true'],
              unless         => [
                '/bin/sh',
                '-c',
                $talk_bitrate_unless,
                $puppet_talk_bitrate,
                $talk_stream_value,
                $talk_screen_value,
              ],
              notify         => Docker::Compose::Exec["${name}_${talk_signaling_restart}"],
            }

            # Coalesce both bitrate changes into one Dinit service restart and propagate its exit status unchanged.
            docker::compose::exec { "${name}_${talk_signaling_restart}":
              command        => ['dinitctl', '--system', 'restart', $signaling],
              compose_name   => $name,
              container_name => $aio_talk,
              onlyif         => ['/bin/true'],
              refreshonly    => true,
            }
          }

          # Omitted Talk recording options preserve their stored values; AIO owns the spreed app lifecycle.
          $talk_settings = {
            'call_recording_transcription'  => $talk_call_recording_transcription,
            'call_recording_summary'        => $talk_call_recording_summary,
            'call_recording_summary_prompt' => $talk_call_recording_summary_prompt,
          }.filter |$config_key, $config_value| { $config_value != undef }

          # Compare the stored strings so unchanged settings do not trigger another OCC write.
          $talk_settings.each |$config_key, $config_value| {
            # Talk stores automation flags as yes/no strings; keep the supplied prompt unchanged.
            $talk_value = $config_value ? {
              true    => 'yes',
              false   => 'no',
              default => $config_value,
            }

            # Build the related settings from their shared names.
            $spreed = 'spreed'

            # The shared OCC resource preserves argument boundaries and skips an uninitialized Nextcloud instance.
            docker::nextcloud::occ { "${name}_talk_${config_key}":
              command      => [
                'config:app:set',
                $spreed,
                $config_key,
                '--type=string',
                "--value=${talk_value}",
              ],
              compose_name => $name,
              unless       => ['config:app:get', $spreed, $config_key],
              unless_json  => stdlib::to_json($talk_value),
            }
          }

          # All detectors share this event-only repair; Nextcloud may include more than mimetype migrations.
          docker::nextcloud::occ { "${name}_${maintenance_repair_expensive}":
            command      => ['maintenance:repair', '--include-expensive'],
            compose_name => $name,
            refreshonly  => true,
            timeout      => 3600,
          }

          # Only Nextcloud's own warning triggers maintenance; setup errors fail without sending a refresh.
          $mimetype_check = 'OCA\Settings\SetupChecks\MimeTypeMigrationAvailable'
          docker::nextcloud::occ { "${name}_mimetype_migrations":
            command      => ['setupchecks', '', $mimetype_check],
            compose_name => $name,
            command_json => '"warning"',
            json_path    => [$system, $mimetype_check, 'severity'],
            json_returns => [0, 1],
            unless_json  => '"success"',
            notify       => Docker::Nextcloud::Occ["${name}_${maintenance_repair_expensive}"],
          }

          # The OCC wrapper orders guarded updates after the stack; installation must finish in AIO first.
          docker::nextcloud::occ { "${name}_${default_quota_name}":
            command      => [
              'config:app:set',
              $files,
              $default_quota_name,
              '--value',
              $default_quota,
            ],
            compose_name => $name,
            unless       => ['config:app:get', $files, $default_quota_name],
            unless_json  => stdlib::to_json($default_quota),
          }

          # Manage the app menu link only when requested; omission preserves Nextcloud's stored choice.
          if ($appstore_link_shown != undef) {
            # App config reads expose stored booleans as strings even with --output=json.
            $appstore_link_shown_value = $appstore_link_shown ? {
              true  => '1',
              false => '0',
            }

            # Share the names used by related resources and their dependencies.
            $appstore_link_shown_name = 'appstore_link_shown'
            $core = 'core'

            # Keep the boolean write type while comparing the representation returned by OCC.
            docker::nextcloud::occ { "${name}_${appstore_link_shown_name}":
              command      => [
                'config:app:set',
                $core,
                $appstore_link_shown_name,
                "--value=${appstore_link_shown}",
                '--type=boolean',
              ],
              compose_name => $name,
              unless       => ['config:app:get', $core, $appstore_link_shown_name],
              unless_json  => stdlib::to_json($appstore_link_shown_value),
            }
          }

          # Keep local remote requests restricted unless the deployment explicitly enables them.
          docker::nextcloud::occ { "${name}_${allow_local_remote_servers_name}":
            command      => [
              "config:${system}:set",
              $allow_local_remote_servers_name,
              "--value=${allow_local_remote_servers}",
              '--type=boolean',
            ],
            compose_name => $name,
            unless       => ["config:${system}:get", $allow_local_remote_servers_name],
            unless_json  => stdlib::to_json($allow_local_remote_servers),
          }

          # Compare the string stored by config:app:set so an unchanged chunk size does not trigger another write.
          $files_max_chunk_size_string = String($files_max_chunk_size)
          docker::nextcloud::occ { "${name}_${files}_${max_chunk_size}":
            command      => [
              'config:app:set',
              $files,
              $max_chunk_size,
              '--value',
              $files_max_chunk_size_string,
            ],
            compose_name => $name,
            unless       => ['config:app:get', $files, $max_chunk_size],
            unless_json  => stdlib::to_json($files_max_chunk_size_string),
          }

          # Set the default UI language for new sessions.
          docker::nextcloud::occ { "${name}_${default_language_name}":
            command      => [
              "config:${system}:set",
              $default_language_name,
              '--value',
              $default_language,
            ],
            compose_name => $name,
            unless       => ["config:${system}:get", $default_language_name],
            unless_json  => stdlib::to_json($default_language),
          }

          # Set the default locale for number, date and currency formatting.
          docker::nextcloud::occ { "${name}_${default_locale_name}":
            command      => [
              "config:${system}:set",
              $default_locale_name,
              '--value',
              $default_locale,
            ],
            compose_name => $name,
            unless       => ["config:${system}:get", $default_locale_name],
            unless_json  => stdlib::to_json($default_locale),
          }

          # Set the default region for phone numbers entered without a country prefix.
          docker::nextcloud::occ { "${name}_${default_phone_region_name}":
            command      => [
              "config:${system}:set",
              $default_phone_region_name,
              '--value',
              $default_phone_region,
            ],
            compose_name => $name,
            unless       => ["config:${system}:get", $default_phone_region_name],
            unless_json  => stdlib::to_json($default_phone_region),
          }

          # Set the app users land on after login.
          docker::nextcloud::occ { "${name}_${defaultapp}":
            command      => [
              "config:${system}:set",
              $defaultapp,
              '--value',
              $default_app,
            ],
            compose_name => $name,
            unless       => ["config:${system}:get", $defaultapp],
            unless_json  => stdlib::to_json($default_app),
          }

          # Control the sample content copied into new users' file lists; empty disables it.
          docker::nextcloud::occ { "${name}_${skeletondirectory}":
            command      => [
              "config:${system}:set",
              $skeletondirectory,
              '--value',
              $skeleton_directory,
            ],
            compose_name => $name,
            unless       => ["config:${system}:get", $skeletondirectory],
            unless_json  => stdlib::to_json($skeleton_directory),
          }

          # Omitted selections preserve existing storage configuration, including selections managed outside Puppet.
          $objectstore_selections = {
            'default' => $objectstore_default,
            'root'    => $objectstore_root,
          }.filter |$selection, $store| { $store != undef }

          # Each selection changes only its own key and retains the named stores and existing user mappings.
          $objectstore_selections.each |$selection, $store| {
            # Share the names used by related resources and their dependencies.
            $objectstore = 'objectstore'

            docker::nextcloud::occ { "${name}_${objectstore}_${selection}":
              command      => [
                'config:system:set',
                $objectstore,
                $selection,
                '--value',
                $store,
              ],
              compose_name => $name,
              unless       => ['config:system:get', $objectstore, $selection],
              unless_json  => stdlib::to_json($store),
            }

            # Order managed stores before use while allowing stores provisioned outside this catalog.
            Docker::Nextcloud::S3 <| title == $store and compose_name == $name |>
              -> Docker::Nextcloud::Occ["${name}_${objectstore}_${selection}"]
          }

          # AIO's separate HTTPS admin endpoint reuses the same proxy implementation without deploying Compose twice.
          if ($admin_server_name != undef) {
            # A nonempty whitelist restricts every admin proxy location; an empty list preserves unrestricted access.
            $admin_whitelist_ips_correct = $admin_whitelist_ips.map |String $whitelist_ip| { "allow ${whitelist_ip};" }
            $admin_whitelist_directives = $admin_whitelist_ips.empty ? {
              true    => [],
              default => concat($admin_whitelist_ips_correct, ['deny all;']),
            }

            # Apply access rules at server level so the security.txt proxy inherits the same restrictions.
            docker::proxy { "${name}_admin":
              backlog                 => 0,
              content_security_policy => false,
              deferred                => true,
              directives              => $admin_whitelist_directives,
              multipath               => true,
              port                    => $admin_port,
              scheme                  => 'https',
              ssl_verify              => $ssl_verify,
              reuseport               => true,
              server_name             => $admin_server_name,
              so_keepalive            => 'on',
              ssl_certificate         => $ssl_certificate,
              ssl_certificate_key     => $ssl_certificate_key,
              ssl_certificate_trusted => $ssl_certificate_trusted,
              ssl_session_cache       => 'shared:SSL:10m',
              ssl_session_timeout     => '10m',
              require                 => Docker::Compose[$name],
            }
          }

          # An omitted or empty explicit relay inherits the central relay when its owning class is available.
          if ($smtp_server == undef or $smtp_server == '') {
            # Read the relay only from a declared owner with a configured value.
            if (defined(Class['basic_settings']) and $basic_settings::smtp_server != '') {
              # Reuse the deployment's central relay.
              $smtp_server_correct = $basic_settings::smtp_server
            } else {
              # Leave mail settings unmanaged without a relay.
              $smtp_server_correct = undef
            }
          } else {
            # Explicit application settings take precedence over the central relay.
            $smtp_server_correct = $smtp_server
          }

          # Empty credentials are absent; keep a supplied password Sensitive until its protected output is prepared.
          $smtp_username_correct = $smtp_username ? {
            ''      => undef,
            default => $smtp_username,
          }
          $smtp_password_unwrapped = $smtp_password ? {
            undef   => '',
            default => $smtp_password.unwrap,
          }
          $smtp_password_correct = $smtp_password_unwrapped ? {
            ''      => undef,
            default => $smtp_password,
          }

          # Validate credentials without including their values in diagnostic messages.
          if ($smtp_password_unwrapped !~ /\A[^\r\n]*\z/) {
            # Authentik's environment and the shared SMTP interface require a single-line password.
            $smtp_credentials_fail_text = "SMTP ${smtp}_password must not contain newlines."
          } elsif (($smtp_username_correct == undef) != ($smtp_password_correct == undef)) {
            # A partial credential pair cannot establish the requested authentication.
            $smtp_credentials_fail_text = "SMTP authentication requires both ${smtp}_username and a nonempty ${smtp}_password."
          } else {
            # A complete pair enables authentication; an absent pair leaves the relay anonymous.
            $smtp_credentials_fail_text = undef
          }

          # A missing sender keeps Nextcloud's own sender selection intact.
          $smtp_from_correct = $smtp_from ? {
            undef   => undef,
            ''      => undef,
            default => $smtp_from,
          }

          # Nextcloud's mailer cannot enforce STARTTLS; do not silently downgrade a requested transport.
          if ($smtp_credentials_fail_text == undef and $smtp_security != $tls) {
            # Nextcloud stores a plain sender address as separate local-part and domain keys.
            if ($smtp_from_correct == undef or $smtp_from_correct =~ /\A[^@\s]+@[^@\s]+\z/) {
              # Undef sender fields stay out of the OCC resource set.
              $smtp_sender_parts = $smtp_from_correct ? {
                undef   => [undef, undef],
                default => split($smtp_from_correct, '@'),
              }

              # Optional settings are written only when supplied; transport and authentication follow the resolved relay.
              $smtp_options = {
                'mail_smtpport'     => $smtp_port,
                'mail_smtptimeout'  => $smtp_timeout,
                'mail_smtpname'     => $smtp_username_correct,
                'mail_smtppassword' => $smtp_password_correct,
                'mail_from_address' => $smtp_sender_parts[0],
                'mail_domain'       => $smtp_sender_parts[1],
              }.filter |$setting, $value| { $value != undef }

              # A nondefault transport selection cannot activate SMTP without a relay.
              if ($smtp_server_correct != undef or ($smtp_options.empty and $smtp_security == 'none')) {
                # No relay means no SMTP resources, while the existing global OCC defaults remain independent.
                if ($smtp_server_correct != undef) {
                  # None selects automatic STARTTLS; absent credentials explicitly disable previously configured authentication.
                  $smtp_secure_correct = $smtp_security ? {
                    $ssl   => $ssl,
                    default => '',
                  }
                  $smtp_settings = $smtp_options + {
                    'mail_smtpmode'   => $smtp,
                    'mail_smtphost'   => $smtp_server_correct,
                    'mail_smtpsecure' => $smtp_secure_correct,
                    'mail_smtpauth'   => $smtp_username_correct != undef,
                  }

                  # One OCC resource per key preserves unrelated configuration and correct scalar types.
                  $smtp_settings.each |$setting, $value| {
                    # Serialize credentials only inside protected OCC arguments and comparison values.
                    $value_correct = $value ? {
                      Sensitive => $value.unwrap,
                      default   => $value,
                    }
                    $value_json = stdlib::to_json($value_correct)

                    # Typed JSON comparison prevents repeated writes, including for empty strings and false.
                    docker::nextcloud::occ { "${name}_${setting}":
                      command      => [
                        'config:system:set',
                        $setting,
                        '--type=json',
                        Sensitive("--value=${value_json}"),
                      ],
                      compose_name => $name,
                      unless       => ['config:system:get', $setting],
                      unless_json  => Sensitive($value_json),
                    }
                  }
                }
              } else {
                fail("docker::nextcloud SMTP options require ${smtp}_server or a nonempty basic_settings::smtp_server.")
              }
            } else {
              fail("docker::nextcloud ${smtp}_from must be a plain local-part@domain address without a display name.")
            }
          } else {
            # Preserve the specific credential diagnostic before checking Nextcloud's transport limitation.
            $smtp_fail_text = $smtp_credentials_fail_text ? {
              undef   => "docker::nextcloud cannot enforce STARTTLS: ${smtp}_security ${tls} is unsupported; use none or ${ssl}.",
              default => $smtp_credentials_fail_text,
            }
            fail($smtp_fail_text)
          }
        } else {
          docker::compose { $name:
            ensure  => absent,
            require => Class['docker'],
          }
        }
      } else {
        fail('docker::nextcloud requires the nginx class before it can create a reverse proxy vhost.')
      }
    } else {
      fail('docker::nextcloud requires the docker class before it can create the Compose stack.')
    }
  } else {
    fail('docker::nextcloud requires distinct local upstream ports (not 443 or public Nginx ports) and a TLS certificate/key for public endpoints.') # lint:ignore:140chars
  }
}
