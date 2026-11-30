# Backups require shared systemd; monitoring exposes the Compose monitoring helper.
include basic_settings::systemd
include basic_settings::monitoring

include docker
include nginx

# Use the fixture label for sample data and the Compose title for each Nextcloud integration.
$example_label = 'example'
$nextcloud_name = 'nextcloud'

# The application wrappers instantiate Compose, proxy, backup and command helpers.
docker::authentik { 'authentik':
  database_password => Sensitive($facts['compile_test_password']),
  secret_key        => Sensitive($facts['compile_test_password']),
  server_name       => "auth.${example_label}.test",
}

# Compile the CRM wrapper and its database backup.
docker::twenty { 'twenty':
  database_password => Sensitive($facts['compile_test_password']),
  secret_key        => Sensitive($facts['compile_test_password']),
}

# Compile the runner with its default container settings.
docker::gitlab_runner { 'runner': }

# Provide the application used by the integration classes below.
docker::nextcloud { $nextcloud_name: }

# Enable the OIDC integration for the existing application.
class { 'docker::nextcloud::user_oidc':
  compose_name => $nextcloud_name,
}

# Enable the AI integration for the existing application.
class { 'docker::nextcloud::integration_openai':
  compose_name => $nextcloud_name,
}

# Attach synthetic object storage to the existing application.
docker::nextcloud::s3 { 'archive':
  compose_name => $nextcloud_name,
  bucket       => "compile-${example_label}",
  key          => $facts['compile_test_password'],
  secret       => Sensitive($facts['compile_test_password']),
}

# Compile an inference service with synthetic model identifiers.
docker::vllm { 'text-ai':
  api_key               => Sensitive($facts['compile_test_api_key']),
  llm_image_tag         => 'v0.11.0',
  llm_model             => "${example_label}/model",
  llm_served_model_name => $example_label,
}
