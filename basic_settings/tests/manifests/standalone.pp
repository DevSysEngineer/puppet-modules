# Monitoring also instantiates the backend helpers; hosts enables the optional hosts class.
class { 'basic_settings':
  hosts_enable       => true,
  monitoring_package => 'openitcockpit',
}

# Share the names used by related resources and their dependencies.
$app_name = 'app'
$compile_example_name = 'compile-example'

# Add the optional hosts entry.
basic_settings::hosts::entry { $app_name:
  hostname => "${app_name}.example.test",
  ip       => '192.0.2.20',
}

# A locked synthetic account needs no credential fixture.
basic_settings::login::user { $compile_example_name:
  gid      => 2000,
  home     => "/home/${compile_example_name}",
  password => Sensitive('!'),
  uid      => 2000,
}

# Attach a cron entry to the synthetic account.
basic_settings::login::cron { $compile_example_name:
  user => $compile_example_name,
}

# Allow one harmless command for the synthetic account.
basic_settings::login::sudo { $compile_example_name:
  rule => "${compile_example_name} ALL=(root) /usr/bin/true",
}

# Register the optional npm audit check.
basic_settings::monitoring::npm_audit { $app_name:
  dir => "/opt/${app_name}",
}
