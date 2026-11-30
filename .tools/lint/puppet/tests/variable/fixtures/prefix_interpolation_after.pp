class demo {
  [$port, $label] = [123, 'demo_port']
  # Keep $demo_port and demo_label in this comment.
  notice('$demo_port', "$port ${label} ${$port} ${label[0]} \$demo_port")
  $text = @("END")
    ${label} $port
    |END
}
