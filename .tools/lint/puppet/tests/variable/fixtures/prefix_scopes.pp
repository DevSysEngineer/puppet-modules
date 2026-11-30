class demo {
  $demo_port = 1
  $values.each |$item| { notice($demo_port, $item) }
  $values.each |$demo_port| { notice($demo_port) }
  $values.each |$port| { notice($port) }
  notice($::demo_port, $other::demo_port, $demo::demo_port, $::demo::demo_port)
  class nested { notice($demo_port) }
}
class other { $demo_port = 9 }
