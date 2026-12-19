class example {
  $embedding_api_key_lookup = 'example::embedding_api_key'

  $settings = {
    'api_key_lookup' => $embedding_api_key_lookup,
  }

  $api_key = lookup(
    $settings['api_key_lookup'],
    Sensitive[String],
  )

  $batch_size = 896
}
