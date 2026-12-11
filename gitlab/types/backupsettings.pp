# @summary Settings for the local GitLab application archive and its optional S3 upload.
type Gitlab::BackupSettings = Struct[{
  Optional['keep_time']                 => Integer[0],
  Optional['s3_access_key_id']          => Sensitive[String],
  Optional['s3_bucket']                 => String,
  Optional['s3_endpoint']               => String,
  Optional['s3_force_path_style']       => Boolean,
  Optional['s3_multipart_chunk_size']   => Integer[5242880, 5368709120],
  Optional['s3_provider']               => Enum['Other', 'AWS'],
  Optional['s3_region']                 => String,
  Optional['s3_secret_access_key']      => Sensitive[String],
  Optional['s3_server_name']            => String,
  Optional['s3_server_side_encryption'] => Optional[Enum['AES256']],
}]
