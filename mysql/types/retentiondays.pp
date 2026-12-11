# @summary Positive backup retention in days, including numeric strings from existing Hiera data.
type Mysql::RetentionDays = Variant[Integer[1], Pattern[/\A[1-9][0-9]*\z/]]
