define rabbitmq::management::binding {
  if defined(Class['rabbitmq::management']) {
    $rabbitmq_management_admin_cli_exec = 'rabbitmq_management_admin_cli'
    $rabbitmq_management_binding_options = {}
    $binding_label = 'rabbitmq_management_admin_cli_exec'
    notify { $binding_label:
      require => Exec[$rabbitmq_management_admin_cli_exec],
      message => $rabbitmq_management_binding_options,
    }
  }
}
