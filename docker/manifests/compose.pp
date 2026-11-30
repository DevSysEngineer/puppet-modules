# @summary Deploys and monitors one Docker Compose project as a systemd service.
#
# This defined type creates a root-only project directory under `/opt/docker`, manages optional `.env` content and
# project-local directories, validates rendered Compose content or a file from an HTTPS, local file, or Puppet
# file-server source, and creates a `docker-compose-<title>.service` when the shared systemd wrapper is available.
# It also registers a stack-level monitoring check so container health can be evaluated separately from the
# orchestration unit.
# Declare `docker` before managing a project, including removal; the class owns all shared Compose tools.
# Puppet leaves the service's running state unmanaged. Start a new stack explicitly or through its systemd target;
# a stopped stack stays stopped during Puppet runs, including when its Compose or environment file changes.
# Changes to those files restart an already running service after systemd has reloaded the unit and target binding.
# Direct boot enablement is disabled because the selected host target owns startup.
#
# @example Deploy a Compose stack from a Puppet file source
#   docker::compose { 'example':
#     compose => 'puppet:///modules/profile/example/docker-compose.yml',
#   }
#
# @example Deploy a stack with sensitive environment content
#   docker::compose { 'example':
#     compose => 'file:///srv/puppet/example/docker-compose.yml',
#     env     => lookup('profile::example::environment', Sensitive[String]),
#   }
#
# @param backup_database_on_calendar
#   Local-time systemd schedule, default daily at 05:00. Used only when backup_database_type is set.
#
# @param backup_database_retention_days
#   Positive retention in days, default 7. Cleanup follows a successful export and always retains that new backup.
#
# @param backup_database_type
#   Optional database action: undef disables it; postgresql exports the selected PostgreSQL database and globals.
#   Requires basic_settings::systemd and backup_service. Credentials and database identity come from the running
#   container.
#
# @param backup_service
#   Compose service name to back up, not a container name. Defaults to undef; required for a present stack with
#   backup_database_type set. The service must have exactly one running container. Unused when backups are disabled.
#   PostgreSQL must listen on container-local TCP port 5432 with password authentication. The container needs sh,
#   cat, date, mkdir, rmdir, pg_dump, pg_dumpall and timeout. External databases are not supported.
#   The database comes from POSTGRES_DB, falling back to POSTGRES_USER and then postgres; the user comes from
#   POSTGRES_USER or postgres. Supply a nonempty password through either POSTGRES_PASSWORD or POSTGRES_PASSWORD_FILE,
#   not both. POSTGRES_USER_FILE, POSTGRES_DB_FILE and POSTGRES_HOST_AUTH_METHOD=trust are not supported.
#   The export contains cluster globals followed by the selected database with all schemas and CREATE DATABASE.
#   Application connection settings are not checked; ensure the selected database is the one the application uses.
#   Initialization variables do not update existing database contents or roles; apply identity and password changes
#   to PostgreSQL itself as well.
#
# @param checksum
#   Optional SHA256 checksum for a Compose file source. Unavailable with inline or rendered content.
#   This is most useful for HTTPS sources where unexpected upstream changes should fail the Puppet run.
#
# @param compose
#   Compose document as inline text, including the result of template() or epp(), or a file source starting with
#   https://, file:///, or puppet:///. URI schemes are case-insensitive; other URI schemes are rejected.
#   Local files use file:/// with an absolute agent-side path. Supply this parameter for a present stack.
#   Source files and inline documents must include their own management comment.
#
# @param ensure
#   Defaults to present. Absent deletes the entire project directory, including database backups and project-local
#   bind-mount data. Copy required data elsewhere and stop and disable the backup timer and service before removal.
#   It does not stop application containers. Central directory management owns undeclared systemd files;
#   Docker named volumes remain. Back up required data, stop the stack and reload systemd when retiring its units.
#
# @param env
#   Optional .env input as inline text, rendered template output, Sensitive[String], or an https://, file:///, or
#   puppet:/// source. URI schemes are case-insensitive; other URI schemes are rejected. Local files use file:///.
#   Plain inline strings are wrapped in Sensitive; Sensitive values always remain inline content without unwrapping.
#   An empty string manages an empty file; undef leaves the environment file unmanaged. Include a management comment
#   in supplied content and source files.
#
# @param monitoring_detail_limit
#   Optional diagnostic character limit. `undef` omits -l and uses the environment value or script default.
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
#   Optional orphan severity. True passes -O, false passes -o; undef uses the environment value or script default.
#
# @param monitoring_profiles
#   Compose profiles passed to the monitoring check.
#
# @param monitoring_starting_grace
#   Optional startup grace in seconds. `undef` omits -g and uses the environment value or script default.
#
# @param monitoring_timeout
#   Timeout in seconds for the Compose stack monitoring check.
#
# @param project_directories
#   Optional single-segment directories created below the Compose project directory before the systemd service starts.
#   Values may override owner, group, and mode. Only the directory entry is managed; contents remain unmanaged.
#   With database backups enabled, backup is reserved with root:root ownership and mode 0700, overriding caller values.
#
# @param pull
#   Image pull policy passed to `docker compose up --pull` for every service in the stack. Defaults to `missing`:
#   downloads images absent from the local cache and also refreshes latest tags. `always` pulls the configured image
#   tags on each Compose service start. With `never`, images must be available locally or startup fails.
#   The CLI policy overrides pull_policy in the Compose file. Pull failures fail startup; there is no periodic update.
#   Changing this parameter reloads the systemd unit; an already active stack uses it on its next service start.
#
# @param start_post_commands
#   Ordered systemd ExecStartPost command lines after Compose starts. Defaults to [], omitting ExecStartPost.
#   Each command must be nonempty and single-line, using systemd command syntax without an implicit shell.
#   Commands run as root under the Compose service's hardening and timeouts. Callers must supply and order any
#   extra executables or files before the stack. Do not include secrets: the unit is publicly readable.
#
# @param stop_action
#   Compose action after stop_pre_commands. Defaults to down, which runs `down --remove-orphans`; stop retains
#   containers and networks by running `stop`. Used only by the generated systemd service.
#
# @param stop_pre_commands
#   Ordered systemd ExecStop command lines before the Compose stop action. Defaults to [], adding no commands.
#   Uses the same syntax, execution context and prerequisite contract as start_post_commands. A command failure
#   skips the remaining ExecStop commands, including Compose; failures are not ignored.
#
# @param systemd_service
#   Overrides for the generated [Service] section, merged over Compose defaults. Empty preserves existing behavior.
#   Each supplied directive replaces its complete default value, including arrays. Use strings for scalar values.
#   Keep the Compose commands, oneshot lifecycle, working directory and required privileges when overriding them.
#   Unit files are world-readable; do not include secrets. Changes reload systemd and take effect on the next start.
#
# @param systemd_unit
#   Overrides for the generated [Unit] section, merged over Compose defaults. Empty preserves existing behavior.
#   Replacing After, Requires, Wants or OnFailure replaces the complete value; retain required dependencies and
#   monitoring hooks. The separate target binding remains managed by target. Requires basic_settings::systemd.
#
# @param target
#   `basic_settings::systemd` target suffix that should bind to the generated Compose service. The default is
#   `services`.
#
# @api public
define docker::compose (
  Pattern[/\A[^\r\n]+\z/]                      $backup_database_on_calendar    = '*-*-* 05:00:00',
  Integer[1]                                   $backup_database_retention_days = 7,
  Optional[Enum['postgresql']]                 $backup_database_type           = undef,
  Optional[Pattern[/\A[A-Za-z0-9_.-]+\z/]]     $backup_service                 = undef,
  Optional[Pattern[/\A[0-9a-fA-F]{64}\z/]]     $checksum                       = undef,
  Optional[String]                             $compose                        = undef,
  Enum['present', 'absent']                    $ensure                         = present,
  Optional[Variant[String, Sensitive[String]]] $env                            = undef,
  Optional[Integer[1]]                         $monitoring_detail_limit        = undef,
  Array[Pattern[/\A[A-Za-z0-9_.-]+\z/]]        $monitoring_expected_exited     = [],
  Array[Pattern[/\A[A-Za-z0-9_.-]+\z/]]        $monitoring_health_required     = [],
  Integer                                      $monitoring_interval            = 300,
  Optional[Boolean]                            $monitoring_orphan_critical     = undef,
  Array[Pattern[/\A[A-Za-z0-9_.-]+\z/]]        $monitoring_profiles            = [],
  Optional[Integer[0]]                         $monitoring_starting_grace      = undef,
  Integer                                      $monitoring_timeout             = 60,
  Hash[Pattern[/\A[A-Za-z0-9_.-]+\z/], Struct[{
        Optional[owner] => String[1],
        Optional[group] => String[1],
        Optional[mode]  => Pattern[/\A[0-7]{4}\z/],
  }]]                                          $project_directories            = {},
  Enum['always', 'missing', 'never']           $pull                           = 'missing',
  Array[Pattern[/\A[^\r\n]+\z/]]               $start_post_commands            = [],
  Enum['down', 'stop']                         $stop_action                    = 'down',
  Array[Pattern[/\A[^\r\n]+\z/]]               $stop_pre_commands              = [],
  Hash                                         $systemd_service                = {},
  Hash                                         $systemd_unit                   = {},
  String                                       $target                         = 'services',
) {
  # Reuse the package titles in installation and dependency declarations.
  $engine_name = 'docker'

  # Validate the compose name to avoid issues with file paths and systemd unit names.
  if ($name =~ /\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/ and defined(Class['docker'])) {
    # Name the Compose file and the resource aliases exposed to callers.
    $file_basename = 'docker-compose'
    $resource_prefix = 'docker_compose'

    # Keep the Compose and environment files inside this project's directory.
    $project_directory = "/opt/${engine_name}/${name}"

    $file = "${project_directory}/${file_basename}.yml"
    $env_file = "${project_directory}/.env"

    # Give callers stable resource aliases for this project's files.
    $project_directory_alias = "${resource_prefix}_${name}_project_directory"
    $file_alias = "${resource_prefix}_${name}_compose_file"
    $env_file_alias = "${resource_prefix}_${name}_env_file"

    # Check if ensure is present to determine if the compose stack should be deployed or removed.
    if ($ensure == present) {
      # Deployment needs one Compose source or rendered document.
      if ($compose != undef) {
        # Treat URI-shaped input as a source so unsupported transports cannot become literal file content.
        if ($compose =~ /(?i:\A[a-z][a-z0-9+.-]*:\/\/)/) {
          # A source supplies the complete Compose document.
          $source = $compose
          $content = undef
        } else {
          # Rendered or literal content is already available at compilation.
          $source = undef
          $content = $compose
        }

        # Only plain strings can select a source; Sensitive environment values remain opaque.
        if ($env =~ String and $env =~ /(?i:\A[a-z][a-z0-9+.-]*:\/\/)/) {
          # Preserve a source URL for transport validation below.
          $env_source = $env
        } else {
          # Ordinary text and Sensitive values supply inline content.
          $env_source = undef
        }

        # Keep inline content undefined whenever a source was selected.
        if ($env_source == undef) {
          case $env {
            String: {
              # Hide plain environment content in ordinary Puppet reports.
              $env_file_content = Sensitive.new($env)
            }
            default: {
              # Preserve Sensitive content and an omitted environment unchanged.
              $env_file_content = $env
            }
          }
        } else {
          # A file source owns the complete environment file.
          $env_file_content = undef
        }

        # Accept either rendered content or a trusted source; downloaded checksums apply only to sources.
        if (($source == undef and $content != undef and $checksum == undef)
          or ($content == undef and $source =~ /(?i:\A(?:https:\/\/|file:\/\/\/|puppet:\/\/\/))/)) {
          # Validate an optional environment source before creating any part of the Compose project.
          if ($env_source == undef or $env_source =~ /(?i:\A(?:https:\/\/|file:\/\/\/|puppet:\/\/\/))/) {
            # Create a directory for docker-compose
            file { $project_directory:
              ensure => directory,
              alias  => $project_directory_alias,
              path   => $project_directory,
              owner  => 'root',
              group  => 'root',
              mode   => '0700',
            }

            # Reserve backup with private permissions and merge it once with caller-supplied project directories.
            $backup_enabled = $backup_database_type != undef
            $project_directories_correct = $backup_enabled ? {
              true    => stdlib::merge($project_directories, { 'backup' => { 'owner' => 'root', 'group' => 'root', 'mode' => '0700' } }),
              default => $project_directories,
            }

            # Create requested bind-mount source directories while leaving their contents unmanaged.
            $project_directory_resources = $project_directories_correct.map |$directory_name, $directory_settings| {
              # Resolve each managed subdirectory beneath the Compose project directory.
              $managed_directory = "${project_directory}/${directory_name}"
              file { $managed_directory:
                ensure  => directory,
                owner   => pick($directory_settings['owner'], 'root'),
                group   => pick($directory_settings['group'], 'root'),
                mode    => pick($directory_settings['mode'], '0700'),
                require => File[$project_directory],
              }
              File[$managed_directory]
            }

            # Manage the environment file for the compose stack if either a source or content is provided.
            if ($env != undef) {
              # Source detection keeps inline content and file sources mutually exclusive.
              file { $env_file:
                ensure  => file,
                path    => $env_file,
                alias   => $env_file_alias,
                content => $env_file_content,
                source  => $env_source,
                owner   => 'root',
                group   => 'root',
                mode    => '0600',
                require => File[$project_directory],
              }
              $env_command = " --env-file ${env_file}"
              $project_prerequisite = File[$env_file]
              $env_monitoring = $env_file
            } else {
              # Run Compose without an environment-file argument or environment-file monitoring dependency.
              $env_command = ''
              $project_prerequisite = File[$project_directory]
              $env_monitoring = undef
            }

            # Normalize the compose checksum to lowercase if provided, otherwise leave it as undef.
            $checksum_value = $checksum ? {
              undef   => undef,
              default => $checksum.downcase(),
            }

            # Validate Compose content with the project's effective environment before publishing the file.
            $config_command = "/usr/bin/docker compose --project-directory ${project_directory}${env_command} --file % config --quiet" # lint:ignore:140chars

            # Reuse the package titles in installation and dependency declarations.
            $plugin_package = 'docker-compose-plugin'

            # Validate sourced or rendered Compose content before it is promoted into the project directory.
            file { $file:
              ensure         => file,
              path           => $file,
              alias          => $file_alias,
              content        => $content,
              source         => $source,
              checksum       => 'sha256',
              checksum_value => $checksum_value,
              validate_cmd   => $config_command,
              owner          => 'root',
              group          => 'root',
              mode           => '0600',
              require        => [
                $project_prerequisite,
                Package[$plugin_package],
              ],
            }

            # Use the parent class's monitoring decision for service checks and failure notifications.
            if ($docker::monitoring_enable) {
              # Inherit the monitoring backend and attach its unit-failure notification hook.
              $monitoring_package = $basic_settings::monitoring::package
              $unit_failure = {
                'OnFailure' => 'notify-failed@%i.service',
              }
            } else {
              # Disable monitoring registration and failure hooks without a monitoring class.
              $monitoring_package = 'none'
              $unit_failure = {}
            }

            # Create the Compose unit only when the shared systemd class is available.
            if (defined(Class['basic_settings::systemd'])) {
              # Keep the orchestration commands with the service that starts and stops the stack.
              $service_name = "${file_basename}-${name}"
              $service_packages = [$engine_name, $plugin_package]
              $up_command = "/usr/bin/docker compose --project-name ${name} --project-directory ${project_directory}${env_command} --file ${file} up --detach --remove-orphans --pull ${pull}" # lint:ignore:140chars

              $stop_arguments = $stop_action ? {
                'stop'  => $stop_action,
                default => 'down --remove-orphans',
              }
              $stop_command = "/usr/bin/docker compose --project-name ${name} --project-directory ${project_directory}${env_command} --file ${file} ${stop_arguments}" # lint:ignore:140chars
              $exec_stop_commands = concat($stop_pre_commands, [$stop_command])

              # Omit the directive entirely unless the caller needs actions after Compose starts.
              $service_start_post = $start_post_commands.empty ? {
                true    => {},
                default => { 'ExecStartPost' => $start_post_commands },
              }

              # Subscribe to the managed project files using the array required by the shared service wrapper.
              if ($env == undef) {
                # Refresh an active stack when its Compose file changes and no environment file is configured.
                $service_require_base = [
                  Package[$service_packages],
                  File[$file],
                ]
                $service_subscribe = [
                  File[$file],
                ]
              } else {
                # Refresh an active stack only after both Compose and environment files are managed.
                $service_require_base = [
                  Package[$service_packages],
                  File[$env_file, $file],
                ]
                $service_subscribe = File[$env_file, $file]
              }
              $service_require = concat($service_require_base, $project_directory_resources)

              # Use the shared reload for unit changes without containing it in this class.
              include basic_settings::systemd::reload

              # Order the service after the same network target that it requests.
              $network_online_target = 'network-online.target'

              # Manage the compose stack as a root-run orchestration service for the Docker daemon.
              basic_settings::systemd::service { $service_name:
                description        => "Docker Compose stack ${name}",
                monitoring_enable  => $docker::monitoring_enable,
                monitoring_package => $monitoring_package,
                subscriptions      => $service_subscribe,
                service            => stdlib::merge($service_start_post, {
                  'ExecStart'               => $up_command,
                  'ExecStop'                => $exec_stop_commands,
                  'LockPersonality'         => 'true',
                  'MemoryDenyWriteExecute'  => 'true',
                  'NoNewPrivileges'         => 'true',
                  'PrivateDevices'          => 'true',
                  'PrivateTmp'              => 'true',
                  'ProtectClock'            => 'true',
                  'ProtectHostname'         => 'true',
                  'ProtectControlGroups'    => 'true',
                  'ProtectKernelLogs'       => 'true',
                  'ProtectKernelModules'    => 'true',
                  'ProtectKernelTunables'   => 'true',
                  'ProtectSystem'           => 'full',
                  'RemainAfterExit'         => 'yes',
                  'RestrictSUIDSGID'        => 'true',
                  'SystemCallArchitectures' => 'native',
                  'TimeoutStartSec'         => '300',
                  'TimeoutStopSec'          => '300',
                  'Type'                    => 'oneshot',
                  'UMask'                   => '0077',
                  'User'                    => 'root',
                  'WorkingDirectory'        => $project_directory,
                }, $systemd_service),
                unit               => stdlib::merge($unit_failure, {
                    'After'    => ["${engine_name}.service", $network_online_target],
                    'Requires' => "${engine_name}.service",
                    'Wants'    => $network_online_target,
                }, $systemd_unit),
                enable             => false,
                require            => $service_require,
              }

              # Bind the stack to the requested host target.
              basic_settings::systemd::drop_in { "${service_name}_dependency":
                target_unit => "${basic_settings::systemd::cluster_id}-${target}.target",
                unit        => {
                  'BindsTo' => "${service_name}.service",
                },
                require     => Basic_settings::Systemd::Target["${basic_settings::systemd::cluster_id}-${target}"],
              }

              # Preserve manual stops while loading the unit and target binding before refreshing an active stack.
              Service <| title == $service_name |> {
                require +> Exec['systemd_daemon_reload'],
              }
            }

            # Schedule enabled database backups for the validated Compose project.
            if ($backup_enabled) {
              docker::compose::backup { $name:
                service           => $backup_service,
                on_calendar       => $backup_database_on_calendar,
                project_directory => $project_directory,
                retention_days    => $backup_database_retention_days,
              }
            }

            # Register a monitoring check for the Compose stack if the monitoring class is available.
            if ($docker::monitoring_enable) {
              # Register stack health independently of the orchestration service's enablement.
              docker::compose::monitoring { $name:
                project_directory              => $project_directory,
                backup_database_type           => $backup_database_type,
                backup_database_retention_days => $backup_database_retention_days,
                compose_files                  => [$file],
                detail_limit                   => $monitoring_detail_limit,
                env_file                       => $env_monitoring,
                expected_exited                => $monitoring_expected_exited,
                health_required                => $monitoring_health_required,
                interval                       => $monitoring_interval,
                orphan_critical                => $monitoring_orphan_critical,
                package                        => $monitoring_package,
                profiles                       => $monitoring_profiles,
                project_name                   => $name,
                starting_grace                 => $monitoring_starting_grace,
                timeout                        => $monitoring_timeout,
                require                        => File[$file],
              }
            }
          } else {
            fail('docker::compose env sources must start with https://, file:///, or puppet:///')
          }
        } else {
          fail('docker::compose requires inline compose without a checksum, or a source starting with https://, file:///, or puppet:///') # lint:ignore:140chars
        }
      } else {
        fail('docker::compose requires compose when ensure is present.')
      }
    } else {
      # The operator stops containers and backup units before removing all project-local data.
      file { $project_directory:
        ensure => absent,
        force  => true,
      }
    }
  } else {
    fail("docker::compose requires the ${engine_name} class and a title starting with a letter or digit, using letters, digits, dots, underscores or hyphens.") # lint:ignore:140chars
  }
}
