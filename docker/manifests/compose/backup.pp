# @summary Schedules PostgreSQL exports for a managed Compose project.
#
# Called only for enabled backups. Uses the shared Docker tools and systemd wrappers; the host's central directory
# management removes undeclared units. The timer runs exports independently of Puppet and Compose monitoring.
#
# @example Schedule a managed project with explicit effective settings
#   docker::compose::backup { 'example':
#     service           => 'db',
#     on_calendar       => '*-*-* 05:00:00',
#     project_directory => '/opt/docker/example',
#     retention_days    => 7,
#   }
#
# @param on_calendar
#   Effective local-time systemd calendar expression, supplied by docker::compose.
#
# @param project_directory
#   Existing root-owned project directory, supplied by docker::compose.
#
# @param retention_days
#   Effective positive retention in days, supplied by docker::compose.
#
# @param service
#   Explicit Compose service name supplied by docker::compose. The runner selects its single running container.
#
# @api private
define docker::compose::backup (
  Pattern[/\A[^\r\n]+\z/]                                  $on_calendar,
  Pattern[/\A\/opt\/docker\/[A-Za-z0-9][A-Za-z0-9_.-]*\z/] $project_directory,
  Integer[1]                                               $retention_days,
  Pattern[/\A[A-Za-z0-9_.-]+\z/]                           $service,
) {
  # Enabled backups require the shared runtime and systemd integration.
  if (defined(Class['docker']) and $name =~ /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/
    and defined(Class['basic_settings::systemd'])) {
    # Build the related settings from their shared names.
    $file_basename = 'docker-compose'

    # Use existing failure notifications; the timer wrapper inherits the configured monitoring backend.
    $unit_name = "${file_basename}-${name}-backup"
    $monitoring = $docker::monitoring_enable and $basic_settings::monitoring::package != 'none'
    $failure = $monitoring ? { true => { 'OnFailure' => 'notify-failed@%i.service' }, default => {} }

    # Pass the caller's explicit service name to the shared backup runner.
    $command = "/usr/local/lib/puppet/${file_basename}-backup ${name} ${project_directory} ${service} ${retention_days}"

    # Docker socket access is privileged; host writes stay within this project's private backup directory.
    basic_settings::systemd::service { $unit_name:
      description => "Docker Compose backup ${name}",
      enable      => false,
      install     => {},
      unit        => stdlib::merge($failure, { 'After' => 'docker.service' }),
      service     => {
        'ExecStart'               => $command,
        'Type'                    => 'oneshot',
        'User'                    => 'root',
        'WorkingDirectory'        => $project_directory,
        'TimeoutStartSec'         => '3600',
        'TimeoutStopSec'          => '30',
        'KillMode'                => 'mixed',
        'UMask'                   => '0077',
        'NoNewPrivileges'         => 'true',
        'PrivateTmp'              => 'true',
        'PrivateDevices'          => 'true',
        'ProtectHome'             => 'true',
        'ProtectSystem'           => 'strict',
        'ReadWritePaths'          => "${project_directory}/backup",
        'ProtectKernelTunables'   => 'true',
        'ProtectKernelModules'    => 'true',
        'ProtectControlGroups'    => 'true',
        'RestrictSUIDSGID'        => 'true',
        'LockPersonality'         => 'true',
        'SystemCallArchitectures' => 'native',
      },
      require     => [
        Class['docker'],
        File["${project_directory}/backup"],
      ],
    }

    # Only the timer is monitored: an idle oneshot service is healthy between runs.
    basic_settings::systemd::timer { $unit_name:
      description       => "Docker Compose backup ${name}",
      monitoring_enable => $monitoring,
      state             => running,
      timer             => { 'OnCalendar' => $on_calendar, 'Persistent' => 'true' },
      require           => Basic_settings::Systemd::Service[$unit_name],
    }

    # Load changed units before activation and restart the timer when its schedule changes.
    Service <| title == "${unit_name}.timer" |> {
      require   +> Exec['systemd_daemon_reload'],
      subscribe +> File["/etc/systemd/system/${unit_name}.timer"],
    }
  } else {
    fail('docker::compose::backup requires docker, basic_settings::systemd and a valid Compose project name.')
  }
}
