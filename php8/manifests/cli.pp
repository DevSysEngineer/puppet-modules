# @summary Installs PHP CLI configuration and optional Composer.
#
# Declare `php8` first to select the PHP version and extensions. This class installs the matching CLI package,
# writes CLI INI settings, optionally sets the default `php` alternative, and can install Composer after verifying
# the installer signature in a root-only temporary directory. Neither FPM nor `basic_settings` is required.
#
# @example Configure PHP CLI with Composer
#   include php8
#
#   class { 'php8::cli':
#     ini_settings => { 'memory_limit' => '256M' },
#   }
#
# @param composer_enable
#   Downloads, verifies, and installs Composer when `true`.
#
# @param ini_settings
#   Hash of INI settings rendered into the CLI custom settings file. Must not include module-managed PHP INI settings
#   such as `expose_php`. A previously declared `basic_settings::timezone` supplies `date.timezone` unless explicitly
#   overridden here. Without that class, the existing PHP timezone configuration remains in effect.
#
# @api public
class php8::cli (
  Boolean $composer_enable = true,
  Hash    $ini_settings    = {},
) {
  # Require the PHP parent before selecting the CLI version and rendering INI settings.
  if (defined(Class['php8'])) {
    # Use the same optional timezone integration as FPM, retaining explicit CLI overrides.
    if (defined(Class['basic_settings::timezone'])) {
      # Inherit the configured host timezone only when its owning class is available.
      $correct_ini_settings = stdlib::merge({
          'date.timezone' => $basic_settings::timezone::timezone,
      }, $ini_settings)
    } else {
      # Leave the existing PHP timezone unchanged when no central default is available.
      $correct_ini_settings = $ini_settings
    }

    # Reject module-managed PHP INI settings before the custom settings template is rendered.
    $reserved_ini_setting_names = ['expose_php']
    $reserved_ini_settings = $correct_ini_settings.keys.filter |$setting_key| { $setting_key in $reserved_ini_setting_names }
    if (empty($reserved_ini_settings)) {
      # Get minor version from PHP init
      $minor_version = $php8::minor_version

      # Set up PHP 8 CLI
      package { "php8.${minor_version}-cli":
        ensure          => installed,
        install_options => ['--no-install-recommends', '--no-install-suggests'],
        require         => Class['php8'],
      }
      -> file { "/etc/php/8.${minor_version}/cli/conf.d/99-custom-settings.ini":
        ensure  => file,
        content => template('php8/settings-template.ini'),
        owner   => 'root',
        group   => 'root',
        mode    => '0644' # Import, otherwise non-root users will not be able to use PHP
      }

      # Use the same exec titles in refresh and ordering relationships.
      $php_set_default_version_exec = 'php_set_default_version'

      # Update the default PHP executable only when default-file management is enabled.
      if (!$php8::skip_default_files) {
        # Reuse the package titles in installation and dependency declarations.
        $dpkg_package = 'dpkg'

        # update-alternatives is provided by dpkg, independently of the selected PHP package.
        stdlib::ensure_packages($dpkg_package, {
          'ensure'          => 'installed',
          'install_options' => ['--no-install-recommends', '--no-install-suggests'],
        })

        # Escape the PHP binary path before passing it to update-alternatives.
        $php_cli_bin_shell = stdlib::shell_escape("/usr/bin/php8.${minor_version}")

        # Change PHP version
        exec { $php_set_default_version_exec:
          command     => "/usr/bin/update-alternatives --set php ${php_cli_bin_shell}",
          refreshonly => true,
          require     => Package[$dpkg_package, "php8.${minor_version}-cli"],
          subscribe   => Package["php8.${minor_version}-cli"],
        }
      }

      # Check if we need to install composer
      if ($composer_enable) {
        # Composer's verified installer uses Bash, curl and temporary-file tools.
        $composer_packages = ['bash', 'ca-certificates', 'coreutils', 'curl', 'dash']
        stdlib::ensure_packages($composer_packages, {
          'ensure'          => 'installed',
          'install_options' => ['--no-install-recommends', '--no-install-suggests'],
        })
        $composer_required_packages = concat($composer_packages, ["php8.${minor_version}-cli"])
        $composer_version_require = $php8::skip_default_files ? {
          true    => [],
          default => [
            Exec[$php_set_default_version_exec],
          ],
        }
        $composer_require = concat([
          Package[$composer_required_packages],
        ], $composer_version_require)

        # Download, verify, and install Composer in a root-only temp directory that is always removed.
        exec { "php8_${minor_version}_composer_install":
          provider    => shell,
          environment => 'COMPOSER_HOME=/usr/local/bin',
          command     => "/usr/bin/bash -c 'set -e; umask 077; tmpdir=\$(/usr/bin/mktemp -d /root/php8-composer.XXXXXX) || exit 1; trap \"rm -rf \\\"\$tmpdir\\\"\" EXIT; /usr/bin/curl -fsSL https://getcomposer.org/installer -o \"\$tmpdir/composer-setup.php\"; /usr/bin/curl -fsSL https://composer.github.io/installer.sig -o \"\$tmpdir/composer_hash\"; php -r \"if (hash_file(\\\"SHA384\\\", \\\"\$tmpdir/composer-setup.php\\\") !== trim(file_get_contents(\\\"\$tmpdir/composer_hash\\\"))) { exit(1); }\"; php \"\$tmpdir/composer-setup.php\" --quiet --install-dir=/usr/local/bin --filename=composer'", # lint:ignore:140chars
          unless      => 'test -e /usr/local/bin/composer',
          require     => $composer_require,
        }
      }
    } else {
      # List reserved INI keys in the validation error before rejecting the configuration.
      $reserved_ini_settings_text = join($reserved_ini_settings, ', ')
      fail("php8::cli ini_settings must not include module-managed PHP INI settings: ${reserved_ini_settings_text}.")
    }
  } else {
    fail('The php8 class must be included before using the php8::cli class.')
  }
}
