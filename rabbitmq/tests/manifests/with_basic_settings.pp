include basic_settings

include rabbitmq

# Exercise MQTT and AMQP with the same synthetic certificate paths.
class { 'rabbitmq::tcp':
  ssl_ca_certificate  => '/etc/rabbitmq/ssl/ca.pem',
  ssl_certificate     => '/etc/rabbitmq/ssl/cert.pem',
  ssl_certificate_key => '/etc/rabbitmq/ssl/key.pem',
}

# Management also declares its plugin, default vhost, user and permissions.
class { 'rabbitmq::management':
  admin_password => $facts['compile_test_password'],
}

# MQTT reuses the TLS options and creates its vhost through management, so it follows both.
# Enable the optional plain listener to cover both listener branches across the scenarios.
class { 'rabbitmq::mqtt':
  tcp_enable => true,
}

# Share the names used by related resources and their dependencies.
$app_name = 'app'

# Create the exchange used by the binding below.
rabbitmq::management::exchange { $app_name: }

# Create the queue used by the binding below.
rabbitmq::management::queue { $app_name: }

# Bind the synthetic exchange to its queue.
rabbitmq::management::binding { $app_name:
  destination => $app_name,
  source      => $app_name,
}
