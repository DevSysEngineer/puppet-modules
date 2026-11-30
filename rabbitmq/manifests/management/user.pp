# @summary Manages a RabbitMQ user and tags.
#
# This defined type requires `rabbitmq::management`. It creates or deletes a RabbitMQ user, optionally generates and
# stores a password in a matching managed local user's home directory, and reconciles RabbitMQ tags.
#
# @example Create a monitoring user
#   rabbitmq::management::user { 'monitoring':
#     password => lookup('rabbitmq::monitoring_password'),
#     tags     => ['monitoring'],
#   }
#
# @param ensure
#   Creates the user when `present`; deletes it when `absent`.
#
# @param password
#   Optional user password. `undef` generates a password when a matching `basic_settings::login::user` resource exists.
#
# @param tags
#   RabbitMQ user tags assigned to the account. The default is `['monitoring']`.
#
# @api public
define rabbitmq::management::user (
  Enum['present', 'absent'] $ensure   = present,
  Optional[String]          $password = undef,
  Array                     $tags     = ['monitoring'],
) {
  # Require the management interface before managing its broker accounts.
  if (defined(Class['rabbitmq::management'])) {
    # Escape the RabbitMQ username before building user commands and guards.
    $name_shell = stdlib::shell_escape($name)

    # Set commands
    $find = "/usr/sbin/rabbitmqctl --quiet list_user_limits --user ${name_shell}"

    # Use the same exec titles in refresh and ordering relationships.
    $exec_title_prefix = 'rabbitmq_management_user'

    case $ensure {
      'present': {
        # Require a local account only when its home must store a generated broker password.
        if ($password != undef or defined(Resource['basic_settings::login::user', $name])) {
          # Share the names used by related resources and their dependencies.
          $plugin = 'rabbitmq_management'

          # Generate a password for a managed local account when none was supplied.
          if ($password == undef) {
            # Set defualt values
            $home = getparam(Resource['basic_settings::login::user', $name], 'home')
            $prerequisites = [
              Package['pwgen'],
              Rabbitmq::Plugin[$plugin],
            ]

            # Escape password file path and ownership before writing the generated password.
            $password_file_shell = stdlib::shell_escape("${home}/.rabbitmq.password")
            $chown_spec_shell = stdlib::shell_escape("${name}:${name}")

            # Important, don't use --quiet here
            $add_script = "TMPPASS=\$(/usr/bin/pwgen -s 26 1); /usr/bin/printf %s \"\$TMPPASS\" > ${password_file_shell}; /usr/bin/chown ${chown_spec_shell} ${password_file_shell}; /usr/bin/chmod 600 ${password_file_shell}; /usr/bin/printf %s \"\$TMPPASS\" | /usr/sbin/rabbitmqctl add_user ${name_shell}" # lint:ignore:140chars

            # Escape the complete add-user script before passing it to bash -c.
            $add_script_shell = stdlib::shell_escape($add_script)
            $addd = "/usr/bin/bash -c ${add_script_shell}"
          } else {
            # Escape the supplied password before passing it to rabbitmqctl.
            $password_shell = stdlib::shell_escape($password)
            $addd = Sensitive.new("/usr/sbin/rabbitmqctl add_user ${name_shell} ${password_shell}") # Important, don't use --quiet here

            # Wait for the management plugin before creating the broker user.
            $prerequisites = Rabbitmq::Plugin[$plugin]
          }

          # Create user
          exec { "${exec_title_prefix}_${name}":
            command => $addd,
            unless  => $find,
            require => $prerequisites,
          }

          # Set tags
          if ($tags != undef) {
            # Escape tag names before building the tag command and grep chain.
            $tags_shell = $tags.map |$tag| { stdlib::shell_escape($tag) }
            $tags_join = join($tags_shell, ' ')
            $tags_search = join($tags_shell, ' | /usr/bin/grep ')
            exec { "${exec_title_prefix}_${name}_tags":
              command => "/usr/sbin/rabbitmqctl --quiet set_user_tags ${name_shell} ${tags_join}",
              unless  => "/usr/sbin/rabbitmqctl --quiet list_users --no-table-headers | /usr/bin/grep ${name_shell} | /usr/bin/cut -f2 | /usr/bin/grep ${tags_search}", # lint:ignore:140chars
              require => [
                Package['coreutils', 'grep'],
                Exec["${exec_title_prefix}_${name}"],
              ],
            }
          }
        } else {
          fail("User ${name} not present")
        }
      }
      'absent': {
        # Delete user
        exec { "${exec_title_prefix}_${name}":
          onlyif  => $find,
          command => "/usr/sbin/rabbitmqctl --quiet delete_user ${name_shell}",
        }
      }
      default: {
        fail('Unknown ensure: $ensure, must be present or absent')
      }
    }
  } else {
    fail('The rabbitmq::management class must be included before using the rabbitmq::management::user defined type.')
  }
}
