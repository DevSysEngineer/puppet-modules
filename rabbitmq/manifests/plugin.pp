# @summary Enables a RabbitMQ plugin idempotently.
#
# This defined type requires `rabbitmq`, enables the named plugin with `rabbitmq-plugins`, can notify another resource
# after enablement, and preserves RabbitMQ's enabled plugin file with service notification.
#
# @example Enable the management plugin
#   rabbitmq::plugin { 'rabbitmq_management': }
#
# @param notify_target
#   Optional resource reference notified when the plugin enable command runs.
#
# @api public
define rabbitmq::plugin (
  Optional[Type] $notify_target = undef,
) {
  # Build the related settings from their shared names.
  $rabbitmq = 'rabbitmq'

  # Require the RabbitMQ parent before enabling broker plugins.
  if (defined(Class['rabbitmq'])) {
    # Escape the plugin name before building the enable command and guard.
    $name_shell = stdlib::shell_escape($name)

    # Escape the complete enable script before passing it to bash -c.
    $enable_script_shell = stdlib::shell_escape("(umask 133 && /usr/sbin/rabbitmq-plugins --quiet enable ${name_shell})")

    # Share the names used by related resources and their dependencies.
    $plugin = 'rabbitmq_plugin'
    $enable_file_title = 'rabbitmq_plugin_enable'
    $server_name = 'rabbitmq-server'

    # Setup the plugin
    exec { "${plugin}_${name}":
      command => "/usr/bin/bash -c ${enable_script_shell}", # Important for rabbitmq to keep unmask 133
      unless  => "/usr/sbin/rabbitmq-plugins --quiet is_enabled ${name_shell}",
      notify  => $notify_target,
      require => Package[$server_name],
    }

    # Create enabled plugins file
    if (!defined(File[$enable_file_title])) {
      file { $enable_file_title:
        ensure  => file,
        path    => "/etc/${rabbitmq}/enabled_plugins",
        owner   => $rabbitmq,
        group   => $rabbitmq,
        mode    => '0600',
        replace => false,
        notify  => Service[$server_name],
        require => Exec["${plugin}_${name}"],
      }
    }
  } else {
    fail("The ${rabbitmq} class must be included before using the rabbitmq::plugin defined type.")
  }
}
