include basic_settings

class { 'gitlab':
  root_password => $facts['compile_test_password'],
}

# Exercise the native backup upload with credentials from the synthetic host facts.
$backup_credential = Sensitive.new($facts['compile_test_password'])
class { 'gitlab::config':
  back_type       => 's3',
  backup_settings => {
    's3_access_key_id'     => $backup_credential,
    's3_bucket'            => 'backups',
    's3_endpoint'          => 'https://objects.example.org',
    's3_secret_access_key' => $backup_credential,
  },
}
