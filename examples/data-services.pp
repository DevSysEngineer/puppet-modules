# Data service examples for MySQL, RabbitMQ, and vnStat.
# Replace passwords, certificate paths, database names, and interface names with environment data.
# Configure convert_to: Sensitive for these MySQL lookup keys in Hiera data, as shown in the README migration guide.

node 'database.example.org' {
  class { 'basic_settings':
    monitoring_package         => 'openitcockpit',
    monitoring_package_install => true,
    mysql_enable               => true,
    mysql_version              => 8.0,
  }

  # The enabled source above selects the MySQL series; use 9.7 only with a validated installation and restore plan.
  # Configure the database service and encrypted backups after preparing its package source.
  class { 'mysql':
    automysqlbackup_backupdir => '/var/lib/automysqlbackup',
    automysqlbackup_password  => lookup('examples::data_services::automysqlbackup_password', Sensitive[String]),
    automysqlbackup_settings  => {
      'mysql_dump_compression'        => 'bzip2',
      'mysql_dump_single_transaction' => 'yes',
    },
    nice_level                => 12,
    package_name              => 'mysql',
    root_password             => lookup('mysql::root_password', Sensitive[String]),
    settings                  => {
      'innodb_buffer_pool_size' => '1G',
      'max_connections'         => 500,
    },
    require                   => Class['basic_settings'],
  }

  # Share the names used by related resources and their dependencies.
  $app_name = 'app'
  $localhost = 'localhost'
  $utf8mb4 = 'utf8mb4'

  # Initialize the application schema from an existing SQL import.
  mysql::database { $app_name:
    ensure  => present,
    charset => $utf8mb4,
    collate => "${utf8mb4}_unicode_ci",
    import  => "/root/imports/${app_name}.sql",
    require => Class['mysql'],
  }

  # Keep the application account local to this database host.
  mysql::user { $app_name:
    ensure           => present,
    hostname         => $localhost,
    password         => lookup('mysql::app_password', Sensitive[String]),
    password_latency => 'password',
    username         => $app_name,
    require          => Class['mysql'],
  }

  # Grant data access without allowing the application to delegate permissions.
  mysql::grant { "${app_name}_rw":
    ensure            => present,
    database          => $app_name,
    with_grant_option => false,
    hostname          => $localhost,
    privileges        => ['SELECT', 'INSERT', 'UPDATE', 'DELETE'],
    table             => '*',
    username          => $app_name,
    require           => [
      Mysql::Database[$app_name],
      Mysql::User[$app_name],
    ],
  }
}

node 'rabbitmq.example.org' {
  class { 'basic_settings':
    monitoring_package         => 'openitcockpit',
    monitoring_package_install => true,
    rabbitmq_enable            => true,
  }

  # Place RabbitMQ in the shared services target after preparing its packages.
  class { 'rabbitmq':
    deprecated_features => ['transient_nonexcl_queues'],
    limit_file          => 20000,
    nice_level          => 12,
    target              => 'services',
    require             => Class['basic_settings'],
  }

  # Require TLS for client connections and disable the plain TCP listener.
  class { 'rabbitmq::tcp':
    ssl_ca_certificate  => '/etc/letsencrypt/live/rabbitmq.example.org/ca_cert.pem',
    ssl_certificate     => '/etc/letsencrypt/live/rabbitmq.example.org/cert.pem',
    ssl_certificate_key => '/etc/letsencrypt/live/rabbitmq.example.org/privkey.pem',
    ssl_port            => 5671,
    ssl_protocols       => ['tlsv1.3', 'tlsv1.2'],
    enabled             => false,
    port                => 5672,
  }

  # Share the names used by related resources and their dependencies.
  $database_account_name = 'app'
  $failure_exchange = 'failure_exchange'
  $failure_messages_queue = 'failure_messages'
  $quorum = 'quorum'

  # Prepare the management API and CLI used by the application resources below.
  class { 'rabbitmq::management':
    admin_config_path  => '/etc/rabbitmq/rabbitmqadmin.conf',
    admin_enable       => true,
    admin_password     => lookup('rabbitmq::admin_password'),
    default_queue_type => $quorum,
    port               => 15672,
    ssl_port           => 15671,
    require            => Class['rabbitmq::tcp'],
  }

  # Keep application messaging resources in a dedicated vhost.
  rabbitmq::management::vhost { $database_account_name:
    ensure  => present,
    type    => $quorum,
    require => Class['rabbitmq::management'],
  }

  # Route failed messages through a dedicated direct exchange.
  rabbitmq::management::exchange { $failure_exchange:
    ensure  => present,
    type    => 'direct',
    vhost   => $database_account_name,
    require => Rabbitmq::Management::Vhost[$database_account_name],
  }

  # Preserve failed messages in a durable quorum queue.
  rabbitmq::management::queue { $failure_messages_queue:
    ensure  => present,
    durable => true,
    type    => $quorum,
    vhost   => $database_account_name,
    require => Rabbitmq::Management::Exchange[$failure_exchange],
  }

  # Send rejected result messages to the failure exchange and routing key.
  rabbitmq::management::queue { 'result_messages':
    ensure    => present,
    arguments => {
      'x-dead-letter-exchange'    => $failure_exchange,
      'x-dead-letter-routing-key' => $failure_messages_queue,
    },
    durable   => true,
    type      => $quorum,
    vhost     => $database_account_name,
    require   => Rabbitmq::Management::Exchange[$failure_exchange],
  }

  # Connect the failure routing key to the queue that retains failed messages.
  rabbitmq::management::binding { 'failure_binding':
    ensure      => present,
    destination => $failure_messages_queue,
    routing_key => $failure_messages_queue,
    source      => $failure_exchange,
    vhost       => $database_account_name,
    require     => [
      Rabbitmq::Management::Exchange[$failure_exchange],
      Rabbitmq::Management::Queue[$failure_messages_queue],
    ],
  }

  # Create an application account without management roles.
  rabbitmq::management::user { $database_account_name:
    ensure   => present,
    password => lookup('rabbitmq::app_password'),
    tags     => [],
    require  => Class['rabbitmq::management'],
  }

  # Allow message access while keeping topology changes outside the application account.
  rabbitmq::management::user::permissions { "${database_account_name}_permissions":
    configure => '',
    read      => '.*',
    user      => $database_account_name,
    vhost     => $database_account_name,
    write     => '.*',
    require   => [
      Rabbitmq::Management::User[$database_account_name],
      Rabbitmq::Management::Vhost[$database_account_name],
    ],
  }
}

node 'network-usage.example.org' {
  class { 'vnstat':
    bandwidth_max => 1000,
    nice_level    => 8,
    p95_critical  => 900,
    p95_warning   => 700,
    target        => 'services',
  }

  # Monitor the LAN interface against its own link capacity.
  vnstat::ethernet { 'lan':
    ensure        => present,
    bandwidth_max => 1000,
    interface     => 'ens192',
    order         => '50',
    require       => Class['vnstat'],
  }

  # Give the faster WAN interface independent capacity and traffic thresholds.
  vnstat::ethernet { 'wan':
    ensure        => present,
    bandwidth_max => 10000,
    interface     => 'ens224',
    order         => '60',
    p95_critical  => 8000,
    p95_warning   => 6000,
    require       => Class['vnstat'],
  }
}
