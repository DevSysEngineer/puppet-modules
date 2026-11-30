class { 'mysql':
  automysqlbackup_password => Sensitive($facts['compile_test_password']),
  package_version          => 9.7,
  root_password            => Sensitive($facts['compile_test_password']),
}

# Share the names used by related resources and their dependencies.
$app_name = 'app'
$retired_name = 'retired'

# Exercise modern account SQL without a managed package source.
mysql::user { $app_name:
  ensure   => present,
  username => $app_name,
  password => Sensitive($facts['compile_test_password']),
}

# Retire native accounts without requiring a password or the removed plugin.
mysql::user { $retired_name:
  ensure           => absent,
  username         => $retired_name,
  password_latency => 'authentication_string',
}

# Include the database interface in the standalone series scenario.
mysql::database { $app_name:
  ensure => present,
}

# Compile both directions of privilege management on separate object scopes.
mysql::grant { $app_name:
  ensure   => present,
  username => $app_name,
  database => $app_name,
}

# Keep revocation on a separate scope from the present grant.
mysql::grant { "${retired_name}_scope":
  ensure     => absent,
  username   => $app_name,
  database   => $retired_name,
  privileges => ['SELECT'],
}
