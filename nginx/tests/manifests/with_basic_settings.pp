# Compile every Nginx interface after the server baseline.
include basic_settings
include nginx

# Share the names used by related resources and their dependencies.
$app_name = 'app'

# Supply a vhost for the explicit certificate-check registration below.
nginx::server { "${app_name}.example.test":
  docroot             => "/var/www/${app_name}",
  https_enable        => true,
  monitoring_cert     => false,
  php_fpm_enable      => false,
  reuseport           => true,
  hostnames           => "${app_name}.example.test",
  ssl_certificate     => "/etc/ssl/certs/${app_name}.pem",
  ssl_certificate_key => "/etc/ssl/private/${app_name}.key",
}

# Instantiate the helper even when the monitoring backend is inactive.
nginx::monitoring::cert { $app_name:
  config_file => "/etc/nginx/conf.d/${app_name}.example.test.conf",
  server_name => "${app_name}.example.test",
}
