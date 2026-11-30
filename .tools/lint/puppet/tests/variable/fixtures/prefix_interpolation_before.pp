class demo {
  [$demo_port, $demo_label] = [123, 'demo_port']
  # Keep $demo_port and demo_label in this comment.
  notice('$demo_port', "$demo_port ${demo_label} ${$demo_port} ${demo_label[0]} \$demo_port")
  $text = @("END")
    ${demo_label} $demo_port
    |END
}
