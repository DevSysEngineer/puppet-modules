# @summary Manages one Naemon hostgroup configuration file.
#
# This defined type writes a hostgroup configuration file below the directory prepared by the `naemon` class and
# notifies the `naemon` service.
#
# @example Add a hostgroup
#   naemon::hostgroup { 'webservers':
#     description => 'Web servers',
#   }
#
# @param description
#   Optional hostgroup description. `undef` lets the template choose its default.
#
# @param ensure
#   Controls whether the hostgroup configuration is present or absent.
#
# @api public
define naemon::hostgroup (
  Optional[String]          $description = undef,
  Enum['present', 'absent'] $ensure      = present,
) {
  # Use the service names consistently in configuration and resource references.
  $service_name = 'naemon'

  # Require the Naemon parent before writing a hostgroup into its configuration tree.
  if (defined(Class['naemon'])) {
    # Create host file
    file { "${naemon::config_dir}/10-hostgroup-${name}.cfg":
      ensure  => $ensure,
      owner   => $naemon::webserver_uid,
      group   => $naemon::webserver_gid,
      mode    => '0600',
      content => template('naemon/hostgroup.cfg'),
      notify  => Service[$service_name],
      require => File[$naemon::config_dir],
    }
  } else {
    fail("The ${service_name} class must be included before using the naemon::hostgroup defined type.")
  }
}
