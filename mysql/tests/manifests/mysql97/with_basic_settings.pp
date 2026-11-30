class { 'basic_settings':
  mysql_enable  => true,
  mysql_version => 9.7,
}

# The active repository overrides the unchanged package_version default.
class { 'mysql':
  automysqlbackup_password => Sensitive($facts['compile_test_password']),
  root_authentication      => 'caching_sha2_password',
  root_password            => Sensitive($facts['compile_test_password']),
}

# Share the names used by related resources and their dependencies.
$app_name = 'app'

# Include all public defined types in the combined series scenario.
mysql::database { $app_name:
  ensure => present,
}

# Create an ordinary user after selecting the explicit root policy.
mysql::user { $app_name:
  ensure   => present,
  username => $app_name,
  password => Sensitive($facts['compile_test_password']),
}

# Use the repository-selected series for database-scoped grants.
mysql::grant { $app_name:
  ensure   => present,
  username => $app_name,
  database => $app_name,
}
