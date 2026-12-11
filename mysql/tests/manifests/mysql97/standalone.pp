$backup_credential = Sensitive.new($facts['compile_test_password'])
class { 'mysql':
  automysqlbackup_settings => {
    'do_yearly'                 => '02-29',
    'local_retention_mode'      => 'latest',
    's3_access_key_id'          => $backup_credential,
    's3_bucket'                 => 'test-backups',
    's3_enabled'                => true,
    's3_endpoint'               => 'https://storage.example.test',
    's3_provider'               => 'AWS',
    's3_secret_access_key'      => $backup_credential,
    's3_server_name'            => 'catalog-db',
    's3_server_side_encryption' => 'AES256',
  },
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
