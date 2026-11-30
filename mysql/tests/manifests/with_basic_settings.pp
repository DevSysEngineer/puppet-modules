class { 'basic_settings':
  mysql_enable  => true,
  mysql_version => 8.4,
}

# Preserve the existing LTS path through an enabled repository.
class { 'mysql':
  automysqlbackup_password => Sensitive($facts['compile_test_password']),
}

# Share the names used by related resources and their dependencies.
$app_name = 'app'

# Create the database referenced by the grant below.
mysql::database { $app_name:
  ensure => present,
}

# Create the account referenced by the grant below.
mysql::user { $app_name:
  ensure   => present,
  username => $app_name,
  password => Sensitive($facts['compile_test_password']),
}

# Grant the synthetic account access to its database.
mysql::grant { $app_name:
  ensure   => present,
  username => $app_name,
  database => $app_name,
}
