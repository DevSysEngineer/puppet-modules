# @summary Manages RabbitMQ Erlang and server APT repositories.
#
# This private helper writes or removes the RabbitMQ Erlang and RabbitMQ Server package sources and signing keys. It is
# called by `basic_settings` after OS support has been calculated.
# Requires Exec['basic_settings_source_reload'] to refresh APT after removing an alternative source file.
#
# @example Internal use from basic_settings
#   class { 'basic_settings::packages::rabbitmq':
#     deb_version => 'list',
#     enable      => true,
#     os_name     => 'bookworm',
#     os_parent   => 'debian',
#   }
#
# @param deb_version
#   APT source format to manage: `list` or `822`. The alternative format is always removed, including when disabled.
#
# @param enable
#   Creates both repositories and imports keys when `true`; removes them when `false`.
#
# @param os_name
#   Distribution codename used in repository paths and suites.
#
# @param os_parent
#   Distribution family used in repository paths.
#
# @api private
class basic_settings::packages::rabbitmq (
  Enum['list', '822'] $deb_version,
  Boolean             $enable,
  String              $os_name,
  String              $os_parent,
) {
  # Share the names used by related resources and their dependencies.
  $apt_name = 'apt'
  $source_reload_exec = 'basic_settings_source_reload'
  $package_rabbitmq_erlang_source_exec = 'package_rabbitmq_erlang_source'
  $package_rabbitmq_server_source_exec = 'package_rabbitmq_server_source'
  $erlang = 'rabbitmq-erlang'
  $server = 'rabbitmq-server'

  # Provide the shell and source-list tools on both installation and removal paths.
  $source_packages = [$apt_name, 'coreutils', 'dash']
  stdlib::ensure_packages($source_packages, {
    'ensure'          => 'installed',
    'install_options' => ['--no-install-recommends', '--no-install-suggests'],
  })

  # Check if we need newer format for APT
  if ($deb_version == '822') {
    # Use separate deb822 source files for Erlang and RabbitMQ.
    $file_erlang = "/etc/${apt_name}/sources.list.d/${erlang}.sources"
    $file_server = "/etc/${apt_name}/sources.list.d/${server}.sources"
    $alternative = [
      "/etc/${apt_name}/sources.list.d/${erlang}.list",
      "/etc/${apt_name}/sources.list.d/${server}.list",
    ]
  } else {
    # Use separate one-line APT source files for Erlang and RabbitMQ.
    $file_erlang = "/etc/${apt_name}/sources.list.d/${erlang}.list"
    $file_server = "/etc/${apt_name}/sources.list.d/${server}.list"
    $alternative = [
      "/etc/${apt_name}/sources.list.d/${erlang}.sources",
      "/etc/${apt_name}/sources.list.d/${server}.sources",
    ]
  }

  # Keep every source-related exec behind alternative-format cleanup.
  $source_execs = [
    $package_rabbitmq_erlang_source_exec,
    $package_rabbitmq_server_source_exec,
  ]

  # Remove the unused source format on both lifecycle paths before any source exec refreshes APT.
  file { $alternative:
    ensure  => absent,
    require => Package[$source_packages],
    before  => Exec[$source_execs],
    notify  => Exec[$source_reload_exec],
  }

  # Even cleanup without a source exec change must refresh APT after source handling has finished.
  Exec[$source_execs] -> Exec[$source_reload_exec]

  # Set keys
  $key_erlang = "/usr/share/keyrings/${erlang}.gpg"
  $key_server = "/usr/share/keyrings/${server}.gpg"

  # Escape repository paths before using them in exec commands and guards.
  $file_erlang_shell = stdlib::shell_escape($file_erlang)
  $file_server_shell = stdlib::shell_escape($file_server)
  $key_erlang_shell = stdlib::shell_escape($key_erlang)
  $key_server_shell = stdlib::shell_escape($key_server)

  # Install the RabbitMQ and Erlang repositories or remove their managed sources when disabled.
  if ($enable) {
    # Install the download and signing tools only while this repository is enabled.
    $repository_packages = [
      'apt-transport-https',
      'ca-certificates',
      'curl',
      'diffutils',
      'gnupg',
    ]
    stdlib::ensure_packages($repository_packages, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })
    $repository_required_packages = concat($source_packages, $repository_packages)

    # Get source
    if ($deb_version == '822') {
      # Render the Erlang and RabbitMQ repositories with their signing keys in deb822 format.
      $source_erlang  = "Types: deb\\nURIs: https://deb1.rabbitmq.com/${erlang}/${os_parent}/${os_name}\\nSuites: ${os_name}\\nComponents: main\\nSigned-By:${key_erlang}\\n" # lint:ignore:140chars
      $source_server  = "Types: deb\\nURIs: https://deb1.rabbitmq.com/${server}/${os_parent}/${os_name}\\nSuites: ${os_name}\\nComponents: main\\nSigned-By:${key_server}\\n" # lint:ignore:140chars
    } else {
      # Render the Erlang and RabbitMQ repositories with their signing keys in one-line APT format.
      $source_erlang = "deb [signed-by=${key_erlang}] https://deb1.rabbitmq.com/${erlang}/${os_parent}/${os_name} ${os_name} main\\n"
      $source_server = "deb [signed-by=${key_server}] https://deb1.rabbitmq.com/${server}/${os_parent}/${os_name} ${os_name} main\\n"
    }

    # Escape generated repo content as literal newline sequences before the shell writes it.
    $source_erlang_shell = stdlib::shell_escape("# Managed by puppet\\n${source_erlang}")
    $source_server_shell = stdlib::shell_escape("# Managed by puppet\\n${source_server}")

    # Install Rabbitmq erlang repo
    exec { $package_rabbitmq_erlang_source_exec:
      provider => shell,
      command  => "/usr/bin/printf %b ${source_erlang_shell} > ${file_erlang_shell}; /usr/bin/curl -fsSL https://keys.openpgp.org/vks/v1/by-fingerprint/0A9AF2115F4687BD29803A206B73A36E6026DFCA | gpg --dearmor | tee ${key_erlang_shell} >/dev/null; chmod 644 ${key_erlang_shell}; /usr/bin/apt-get update", # lint:ignore:140chars
      unless   => "test -e ${file_erlang_shell} && printf %b ${source_erlang_shell} | /usr/bin/cmp -s - ${file_erlang_shell}", # lint:ignore:140chars
      require  => Package[$repository_required_packages],
    }

    # Install Rabbitmq server repo
    exec { $package_rabbitmq_server_source_exec:
      provider => shell,
      command  => "/usr/bin/printf %b ${source_server_shell} > ${file_server_shell}; /usr/bin/curl -fsSL https://keys.openpgp.org/vks/v1/by-fingerprint/0A9AF2115F4687BD29803A206B73A36E6026DFCA | gpg --dearmor | tee ${key_server_shell} >/dev/null; chmod 644 ${key_server_shell}; /usr/bin/apt-get update", # lint:ignore:140chars
      unless   => "test -e ${file_server_shell} && printf %b ${source_server_shell} | /usr/bin/cmp -s - ${file_server_shell}", # lint:ignore:140chars
      require  => Package[$repository_required_packages],
    }
  } else {
    # Remove Rabbitmq erlang repo
    exec { $package_rabbitmq_erlang_source_exec:
      provider => shell,
      command  => "/usr/bin/rm ${file_erlang_shell} && /usr/bin/apt-get update",
      onlyif   => "test -e ${file_erlang_shell}",
      require  => Package[$source_packages],
    }

    # Remove Rabbitmq server repo
    exec { $package_rabbitmq_server_source_exec:
      provider => shell,
      command  => "/usr/bin/rm ${file_server_shell} && /usr/bin/apt-get update",
      onlyif   => "test -e ${file_server_shell}",
      require  => Package[$source_packages],
    }

    # Remove rabbitmq key
    file { 'package_proxmox_key_erlang':
      ensure => absent,
      path   => $key_erlang,
    }

    # Remove the RabbitMQ server key independently of the Erlang repository key.
    file { 'package_proxmox_key_server':
      ensure => absent,
      path   => $key_server,
    }
  }
}
