class { 'basic_settings':
  mysql_enable  => true,
  mysql_version => 8.4,
}

# Preserve the existing LTS path through an enabled repository.
class { 'mysql':
  automysqlbackup_s3_access_key_id     => Sensitive($facts['compile_test_password']),
  automysqlbackup_s3_secret_access_key => Sensitive($facts['compile_test_password']),
  automysqlbackup_settings             => {
    's3_enabled'           => true,
    's3_endpoint'          => 'https://storage.example.test',
    's3_bucket'            => 'test-backups',
    's3_server_name'       => 'catalog-db',
    'local_retention_mode' => 'latest',
    'do_yearly'            => '02-29',
  },
  automysqlbackup_password             => Sensitive($facts['compile_test_password']),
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
