include basic_settings

# A disabled repository helper must not override the externally selected series.
class { 'mysql':
  automysqlbackup_password => Sensitive($facts['compile_test_password']),
  package_version          => 9.7,
  root_authentication      => 'auth_socket',
}

# Share the names used by related resources and their dependencies.
$app_name = 'app'

# Include all public defined types while root uses the explicit socket policy.
mysql::database { $app_name:
  ensure => present,
}

# Exercise ordinary password users alongside the socket-authenticated root account.
mysql::user { $app_name:
  ensure   => present,
  username => $app_name,
  password => Sensitive($facts['compile_test_password']),
}

# Use modern privilege comparison with an externally managed package source.
mysql::grant { $app_name:
  ensure   => present,
  username => $app_name,
  database => $app_name,
}
