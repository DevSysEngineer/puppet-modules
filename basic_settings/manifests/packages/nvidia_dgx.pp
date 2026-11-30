# @summary Manages the NVIDIA DGX and CUDA APT repositories for Ubuntu Noble ARM64.
#
# This private helper requires Exec['basic_settings_source_reload'] from basic_settings. It manages only the two
# repository definitions and their public signing keys. Both keys are bootstrapped again when either is missing or
# empty; changed non-empty keys and upstream key rotation are not detected. Source content and permissions converge
# on every run. No NVIDIA software, APT preferences, upgrades or reboot settings are managed here.
#
# @example Enable through the existing basic_settings declaration on Ubuntu 24.04 ARM64
#   class { 'basic_settings':
#     nvidia_dgx_enable => true,
#   }
#
# @param deb_version
#   APT source format to manage: `list` or `822`. The other format is removed.
#
# @param enable
#   Creates both repositories and bootstraps their keys when `true`; removes all four source filenames and both keys
#   when `false`, including on unsupported platforms. Check other sources for shared use of these keys before rollout.
#
# @param os_name
#   Platform codename from basic_settings. Enabling requires `noble` and Ubuntu release `24.04`.
#
# @param os_parent
#   Platform family from basic_settings. Enabling requires `ubuntu` and ARM64; Facter may report `aarch64` or `arm64`.
#
# @api private
class basic_settings::packages::nvidia_dgx (
  Enum['list', '822'] $deb_version,
  Boolean             $enable,
  String              $os_name,
  String              $os_parent,
) {
  # Build the related settings from their shared names.
  $arm64_architecture = 'arm64'
  $noble_codename = 'noble'
  $ubuntu = 'ubuntu'
  $ubuntu_name = 'Ubuntu'

  # Keep the support decision here so direct helper calls cannot activate repositories for another platform.
  $allow = $os_parent == $ubuntu and $os_name == $noble_codename and $facts['os']['name'] == $ubuntu_name
    and $facts['os']['release']['major'] == '24.04' and $facts['os']['architecture'] in ['aarch64', $arm64_architecture]

  # Reject unsupported activation while allowing cleanup independently of platform support.
  if (!$enable or $allow) {
    # Share the names used by related resources and their dependencies.
    $apt_name = 'apt'
    $source_reload_exec = 'basic_settings_source_reload'
    $cuda_compute_repo = 'cuda-compute-repo'
    $cuda_debian_prod = 'cuda_debian_prod'
    $dgx_debian_prod = 'dgx_debian_prod'
    $apt_list_format = 'list'
    $sources_name = 'sources'

    # APT owns the source directory and supplies the existing refresh command on either lifecycle path.
    stdlib::ensure_packages($apt_name, {
      'ensure'          => 'installed',
      'install_options' => ['--no-install-recommends', '--no-install-suggests'],
    })

    # Limit ownership to these repository definitions and signing keys.
    $keys = [
      "/usr/share/keyrings/${cuda_debian_prod}.gpg",
      "/usr/share/keyrings/${dgx_debian_prod}.gpg",
    ]
    $source_files = [
      "/etc/${apt_name}/${sources_name}.${apt_list_format}.d/${cuda_compute_repo}.${apt_list_format}",
      "/etc/${apt_name}/${sources_name}.${apt_list_format}.d/${cuda_compute_repo}.${sources_name}",
      "/etc/${apt_name}/${sources_name}.${apt_list_format}.d/dgx.${apt_list_format}",
      "/etc/${apt_name}/${sources_name}.${apt_list_format}.d/dgx.${sources_name}",
    ]

    # Enable only the mapped platform; false always removes this helper's files.
    if ($enable and $allow) {
      # Supply every external command used by the bootstrap, including tar's gzip subprocess and the POSIX shell.
      $repository_packages = [
        $apt_name,
        'ca-certificates',
        'coreutils',
        'curl',
        'dash',
        'gzip',
        'tar',
      ]
      stdlib::ensure_packages($repository_packages, {
        'ensure'          => 'installed',
        'install_options' => ['--no-install-recommends', '--no-install-suggests'],
      })

      # Public APT keyrings must be reachable by APT's unprivileged signature-verification process.
      file { '/usr/share/keyrings':
        ensure  => directory,
        owner   => 'root',
        group   => 'root',
        mode    => '0755',
        require => Package[$apt_name],
      }

      # Keep shell expansion literal until execution; stage both complete keys before replacing either destination.
      $bootstrap = @(BOOTSTRAP)
        set -eu
        die() {
            printf '%s\n' "$1" >&2
            exit 1
        }
        CURL=$(command -v curl) || die 'curl is required'
        TAR=$(command -v tar) || die 'tar is required'
        MKTEMP=$(command -v mktemp) || die 'mktemp is required'
        RM=$(command -v rm) || die 'rm is required'
        CHMOD=$(command -v chmod) || die 'chmod is required'
        CHOWN=$(command -v chown) || die 'chown is required'
        MV=$(command -v mv) || die 'mv is required'

        # Stage on the keyring filesystem so each final rename is atomic.
        umask 077
        TEMP_DIR=$($MKTEMP -d /usr/share/keyrings/.nvidia-dgx.XXXXXX)
        trap '$RM -rf -- "$TEMP_DIR"' 0
        trap 'exit 1' HUP INT TERM

        # HTTPS trust and exact archive members are required; no source files or preferences are extracted.
        $CURL -fsSL --proto '=https' --proto-redir '=https' \
            https://repo.download.nvidia.com/baseos/ubuntu/noble/arm64/dgx-repo-files.tgz \
            -o "$TEMP_DIR/repositories.tgz"
        $TAR -xOzf "$TEMP_DIR/repositories.tgz" ./usr/share/keyrings/cuda_debian_prod.gpg > "$TEMP_DIR/cuda.gpg"
        $TAR -xOzf "$TEMP_DIR/repositories.tgz" ./usr/share/keyrings/dgx_debian_prod.gpg > "$TEMP_DIR/dgx.gpg"
        test -s "$TEMP_DIR/cuda.gpg" && test -s "$TEMP_DIR/dgx.gpg" || die 'NVIDIA signing keys must both be non-empty'

        # Preserve the binary key bytes; these public signing keys must remain readable by APT.
        $CHOWN root:root "$TEMP_DIR/cuda.gpg" "$TEMP_DIR/dgx.gpg"
        $CHMOD 0644 "$TEMP_DIR/cuda.gpg" "$TEMP_DIR/dgx.gpg"
        $MV -f -- "$TEMP_DIR/cuda.gpg" /usr/share/keyrings/cuda_debian_prod.gpg
        $MV -f -- "$TEMP_DIR/dgx.gpg" /usr/share/keyrings/dgx_debian_prod.gpg
        | BOOTSTRAP
      $bootstrap_shell = stdlib::shell_escape($bootstrap)

      # Use the same exec titles in refresh and ordering relationships.
      $package_nvidia_dgx_keys_exec = 'package_nvidia_dgx_keys'

      exec { $package_nvidia_dgx_keys_exec:
        provider => shell,
        command  => "/bin/dash -c ${bootstrap_shell}",
        unless   => "test -s /usr/share/keyrings/${cuda_debian_prod}.gpg && test -s /usr/share/keyrings/${dgx_debian_prod}.gpg",
        path     => ['/usr/bin', '/bin'],
        require  => [
          Package[$repository_packages],
          File['/usr/share/keyrings'],
        ],
        notify   => Exec[$source_reload_exec],
      }

      # Public signing keys need mode 0644 for APT; a management header would corrupt their binary format.
      file { $keys:
        ensure  => file,
        replace => false,
        owner   => 'root',
        group   => 'root',
        mode    => '0644',
        require => Exec[$package_nvidia_dgx_keys_exec],
        notify  => Exec[$source_reload_exec],
      }

      # Use only the explicit Noble ARM64 mapping; CUDA names that architecture sbsa.
      $dgx_url = "https://repo.download.nvidia.com/baseos/${ubuntu}/${noble_codename}/${arm64_architecture}/"
      $cuda_url = 'https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2404/sbsa/'

      # Generate both source formats directly and remove only this helper's alternative filenames.
      if ($deb_version == '822') {
        # deb822 keeps CUDA's flat suite and omits Components.
        $extension = $sources_name
        $alternative = $apt_list_format
        $dgx_content = "# Managed by puppet\nTypes: deb\nURIs: ${dgx_url}\nSuites: ${noble_codename} ${noble_codename}-updates\nComponents: common dgx\nSigned-By: /usr/share/keyrings/${dgx_debian_prod}.gpg\n" # lint:ignore:140chars
        $cuda_content = "# Managed by puppet\nTypes: deb\nURIs: ${cuda_url}\nSuites: /\nSigned-By: /usr/share/keyrings/${cuda_debian_prod}.gpg\n" # lint:ignore:140chars
      } else {
        # Classic sources need a separate entry for each DGX suite and the flat CUDA suite.
        $extension = $apt_list_format
        $alternative = $sources_name
        $dgx_content = "# Managed by puppet\ndeb [signed-by=/usr/share/keyrings/${dgx_debian_prod}.gpg] ${dgx_url} ${noble_codename} common dgx\ndeb [signed-by=/usr/share/keyrings/${dgx_debian_prod}.gpg] ${dgx_url} ${noble_codename}-updates common dgx\n" # lint:ignore:140chars
        $cuda_content = "# Managed by puppet\ndeb [signed-by=/usr/share/keyrings/${cuda_debian_prod}.gpg] ${cuda_url} /\n"
      }

      # Every source change waits for both keys; every source resource precedes the shared refresh.
      file { [
          "/etc/${apt_name}/${sources_name}.${apt_list_format}.d/${cuda_compute_repo}.${alternative}",
          "/etc/${apt_name}/${sources_name}.${apt_list_format}.d/dgx.${alternative}",
        ]:
          ensure  => absent,
          require => File[$keys],
          notify  => Exec[$source_reload_exec],
      }

      # Enforce source content on every run using the same root-only permissions as the base APT sources.
      $sources = {
        "/etc/apt/sources.list.d/cuda-compute-repo.${extension}" => $cuda_content,
        "/etc/apt/sources.list.d/dgx.${extension}"               => $dgx_content,
      }
      $sources.each |String $source_path, String $source_content| {
        file { $source_path:
          ensure  => file,
          content => $source_content,
          owner   => 'root',
          group   => 'root',
          mode    => '0600',
          require => File[$keys],
          notify  => Exec['basic_settings_source_reload'],
        }
      }
    } else {
      # Remove all owned source variants before their keys and the existing APT refresh.
      file { $source_files:
        ensure  => absent,
        require => Package[$apt_name],
        notify  => Exec[$source_reload_exec],
      }

      # Other repositories must stop referencing these keys before this helper is disabled.
      file { $keys:
        ensure  => absent,
        require => File[$source_files],
        notify  => Exec[$source_reload_exec],
      }
    }
  } else {
    fail(join([
      "NVIDIA DGX repositories require ${ubuntu_name} 24.04 (${noble_codename}) with ARM64 architecture;",
      'disable nvidia_dgx_enable to clean up.',
    ], ' '))
  }
}
