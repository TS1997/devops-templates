{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ts1997.secrets;
  bao = config.services.ts1997.openbao;
  ageProvider = "age://secrets/build.age?recipients-file=secrets/build.recipients";
  useOpenbao = bao.address != null && cfg.provider == null;
  names = lib.attrNames cfg.build;
  secretspec = lib.getExe pkgs.secretspec;
  jq = lib.getExe pkgs.jq;

  registries = lib.filterAttrs (_: registry: registry.enable) cfg.composer.registries;
  pairNames = lib.concatMap (registry: [
    registry.user
    registry.password
  ]) (lib.attrValues registries);
  # Turns SecretSpec's JSON into the exported variables: the pairs become COMPOSER_AUTH (jq escapes them).
  toEnv = pkgs.writeText "secrets-env.jq" (
    if registries == { } then
      "."
    else
      ''
        . as $s
        | del(${lib.concatMapStringsSep ", " (name: ".${name}") pairNames})
        + {COMPOSER_AUTH: ({"http-basic": {${
          lib.concatStringsSep ", " (
            lib.mapAttrsToList (
              host: registry:
              "${builtins.toJSON host}: {username: $s.${registry.user}, password: $s.${registry.password}}"
            ) registries
          )
        }}} | tojson)}
      ''
  );

  host = lib.removePrefix "https://" bao.address;
  kvUri = "openbao://${host}${lib.optionalString (!lib.hasInfix ":" host) ":443"}/kv";
  document = item: {
    uri = kvUri;
    ref = {
      inherit item;
      field = "{key}";
    };
  };

  # The manifest lives in the store, so make relative file paths relative to the project instead.
  fromRoot = path: if lib.hasPrefix "/" path then path else "${config.devenv.root}/${path}";
  provider =
    let
      parts = builtins.match "(age|dotenv|file)://([^?]*)(\\?(.*))?" cfg.provider;
      query = lib.elemAt parts 3;
      param =
        pair:
        let
          kv = builtins.match "(identity|recipients-file)=(.*)" pair;
        in
        if kv == null then pair else "${lib.elemAt kv 0}=${fromRoot (lib.elemAt kv 1)}";
    in
    if cfg.provider == null || parts == null then
      cfg.provider
    else
      "${lib.elemAt parts 0}://${fromRoot (lib.elemAt parts 1)}"
      +
        lib.optionalString (query != null)
          "?${lib.concatMapStringsSep "&" param (lib.splitString "&" query)}";

  # An age roster without an identity: the shell picks the first ~/.ssh key listed in it.
  ageMatch =
    if provider == null || lib.hasInfix "identity=" provider then
      null
    else
      builtins.match "age://[^?]*[?](.*&)?recipients-file=([^&]*).*" provider;
  ageRecipients = if ageMatch == null then null else lib.elemAt ageMatch 1;

  manifest = (pkgs.formats.toml { }).generate "secretspec.toml" (
    {
      project = {
        inherit (cfg) name;
        revision = "1.0";
      };
      profiles.build = lib.mapAttrs (
        _: secret:
        {
          inherit (secret) description required;
        }
        // lib.optionalAttrs useOpenbao { providers = [ (if secret.shared then "shared" else "project") ]; }
      ) cfg.build;
    }
    // lib.optionalAttrs (bao.address != null) {
      providers = {
        shared = document "shared/build-pipeline";
      }
      // lib.optionalAttrs (bao.repository != null) {
        project = document "apps/${bao.repository}/build-pipeline";
      };
    }
  );

  runtimeInputs = [
    pkgs.secretspec
    pkgs.curl
    pkgs.jq
  ];

  # Prints `export` lines for the shell. Run by store path, never as a shell command.
  exportScript = pkgs.writeShellScript "secrets-export" ''
    set -euo pipefail +x
    ${secretspec} export --file ${manifest} --profile build --format json --reason "devenv shell" |
      ${jq} -f ${toEnv} | ${jq} -r 'to_entries[] | "export \(.key)=\(.value | @sh)"'
  '';

  # devenv-setup: masks the values and appends them to $GITHUB_ENV.
  loadSecrets = pkgs.writeShellApplication {
    name = "load-secrets";
    inherit runtimeInputs;
    # The missing-source branch exits before the rest of the script.
    excludeShellChecks = [ "SC2317" ];
    text = ''
      set +x
      : "''${GITHUB_ENV:?load-secrets only runs in GitHub Actions}"
      export SECRETSPEC_FILE=${manifest}
      ${
        if provider != null then
          "export SECRETSPEC_PROVIDER=${lib.escapeShellArg provider}"
        else if useOpenbao then
          ''
            ${lib.optionalString (bao.repository != null) ''
              if [[ ''${GITHUB_REPOSITORY#*/} != ${lib.escapeShellArg bao.repository} ]]; then
                echo "::error::services.ts1997.openbao.repository is ${bao.repository} but this is $GITHUB_REPOSITORY"
                exit 1
              fi
            ''}
            if [[ -z ''${ACTIONS_ID_TOKEN_REQUEST_URL:-} ]]; then
              echo "::error::OpenBao needs 'permissions: id-token: write' on the calling job"
              exit 1
            fi
            jwt=$(curl -fsS -H @<(printf 'Authorization: bearer %s\n' "$ACTIONS_ID_TOKEN_REQUEST_TOKEN") \
              "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=openbao-build" | jq -er .value)
            echo "::add-mask::$jwt"
            BAO_TOKEN=$(jq -n --arg jwt "$jwt" '{role: "${
              if bao.repository != null then "app-${bao.repository}-build" else "app-build"
            }", jwt: $jwt}' |
              curl -fsS -X POST --data @- ${lib.escapeShellArg bao.address}/v1/auth/github-actions/login |
              jq -er .auth.client_token)
            unset jwt
            echo "::add-mask::$BAO_TOKEN"
            export BAO_TOKEN
            trap 'curl -fsS -X POST -H @<(printf "X-Vault-Token: %s\n" "$BAO_TOKEN") ${lib.escapeShellArg bao.address}/v1/auth/token/revoke-self > /dev/null || true' EXIT
          ''
        else
          ''
            echo "::error::No source for ${lib.concatStringsSep ", " names}: set services.ts1997.openbao or services.ts1997.secrets.age.enable"
            exit 1
          ''
      }
      # devenv-setup passes an empty AGE_IDENTITY when the caller has none.
      if [[ -z ''${AGE_IDENTITY:-} ]]; then unset AGE_IDENTITY; fi
      secrets_json=$(${secretspec} export --profile build --format json --reason "CI build")
      # Mask every value, including the Composer pairs that only end up inside COMPOSER_AUTH
      while IFS= read -r line; do
        if [[ -n $line ]]; then echo "::add-mask::$line"; fi
      done < <(jq -r '.[]' <<< "$secrets_json")
      env_json=$(jq -c -f ${toEnv} <<< "$secrets_json")
      unset secrets_json
      for name in $(jq -r 'keys[]' <<< "$env_json"); do
        value=$(jq -r --arg n "$name" '.[$n]' <<< "$env_json")
        echo "::add-mask::$value"
        delimiter="EOF_$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
        printf '%s<<%s\n%s\n%s\n' "$name" "$delimiter" "$value" "$delimiter" >> "$GITHUB_ENV"
      done
    '';
  };

  secretOptions = {
    options = {
      description = lib.mkOption {
        type = lib.types.str;
        description = "What the secret is for.";
      };
      shared = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Read from OpenBao's shared/build-pipeline instead of apps/<repository>/build-pipeline.";
      };
      required = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Fail when no value is found.";
      };
    };
  };

  registryOptions = {
    options = {
      enable = lib.mkEnableOption "Credentials for this registry" // {
        default = true;
      };
      user = lib.mkOption {
        type = lib.types.strMatching "[A-Z][A-Z0-9_]*";
        description = "Secret holding the username.";
      };
      password = lib.mkOption {
        type = lib.types.strMatching "[A-Z][A-Z0-9_]*";
        description = "Secret holding the password.";
      };
      shared = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Both secrets are in OpenBao's shared/build-pipeline instead of apps/<repository>/build-pipeline.";
      };
    };
  };
in
{
  options.services.ts1997.secrets = {
    build = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule secretOptions);
      default = { };
      example = {
        FONTAWESOME_TOKEN.description = "Font Awesome npm token";
      };
      description = ''
        Install-time secrets, exported as environment variables in the shell and in CI. With
        services.ts1997.openbao.address they come from OpenBao, otherwise from `provider`.
      '';
    };

    provider = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = if cfg.age.enable then ageProvider else null;
      defaultText = lib.literalExpression ''if age.enable then "${ageProvider}" else null'';
      example = "keyring://";
      description = ''
        SecretSpec provider for every secret instead of OpenBao, e.g. `keyring://` or
        `dotenv://.env.secrets` in devenv.local.nix. Relative age/dotenv/file paths are
        relative to the project. Without OpenBao or a provider, the shell uses your
        SecretSpec default provider and CI fails.
      '';
    };

    age.enable = lib.mkEnableOption ''
      A committed age file for every secret instead of OpenBao: secrets/build.age, encrypted to
      the public keys in secrets/build.recipients. The shell decrypts it with the first ~/.ssh key
      listed there (or $AGE_IDENTITY), CI with the repository secret AGE_IDENTITY
    '';

    name = lib.mkOption {
      type = lib.types.str;
      default = if bao.repository != null then bao.repository else baseNameOf config.devenv.root;
      defaultText = "services.ts1997.openbao.repository, else the project directory name";
      description = "SecretSpec project name, part of where keyring and dotenv providers store values.";
    };

    composer = {
      useSharedBuildSecrets = lib.mkEnableOption "the shared registries packages.ts1997.com and packages.bravomedia.se";

      registries = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule registryOptions);
        default = { };
        example = {
          "repo.example.com" = {
            user = "EXAMPLE_COMPOSER_USER";
            password = "EXAMPLE_COMPOSER_PASS";
          };
        };
        description = ''
          Composer HTTP basic credentials per registry host. Their secrets are combined into
          COMPOSER_AUTH instead of being exported themselves.
        '';
      };
    };
  };

  config = lib.mkMerge [
    {
      services.ts1997.secrets.composer.registries = lib.mkIf cfg.composer.useSharedBuildSecrets {
        "packages.ts1997.com" = {
          user = "TS1997_COMPOSER_USER";
          password = "TS1997_COMPOSER_PASS";
          shared = true;
        };
        "packages.bravomedia.se" = {
          user = "BRAVO_COMPOSER_USER";
          password = "BRAVO_COMPOSER_PASS";
          shared = true;
        };
      };

      services.ts1997.secrets.build = lib.mkMerge (
        lib.mapAttrsToList (host: registry: {
          ${registry.user} = {
            description = "Composer username for ${host}";
            inherit (registry) shared;
          };
          ${registry.password} = {
            description = "Composer password for ${host}";
            inherit (registry) shared;
          };
        }) registries
      );
    }
    (lib.mkIf (cfg.build != { }) {
      assertions = [
        {
          assertion =
            !useOpenbao || bao.repository != null || lib.all (secret: secret.shared) (lib.attrValues cfg.build);
          message = "services.ts1997.secrets.build has project secrets in OpenBao; set services.ts1997.openbao.repository to the GitHub repository name.";
        }
      ];

      packages = [ pkgs.secretspec ];

      # For manual `secretspec set NAME` / `secretspec check` in the shell
      env = {
        SECRETSPEC_FILE = toString manifest;
        SECRETSPEC_PROFILE = "build";
      }
      // lib.optionalAttrs (provider != null) { SECRETSPEC_PROVIDER = provider; };

      services.ts1997.ci.packages = [ loadSecrets ];

      # Before anything else in enterShell (e.g. composer install) needs them
      enterShell = lib.mkBefore ''
        ${lib.optionalString (ageRecipients != null) ''
          if [[ -z ''${AGE_IDENTITY:-} ]]; then
            for _pub in "$HOME"/.ssh/*.pub; do
              read -r _type _key _ < "$_pub" || continue
              if [[ -r ''${_pub%.pub} ]] && grep -qF -- "$_type $_key" ${lib.escapeShellArg ageRecipients} 2> /dev/null; then
                export SECRETSPEC_PROVIDER="$SECRETSPEC_PROVIDER&identity=''${_pub%.pub}"
                break
              fi
            done
            unset _pub _type _key
          fi
        ''}
        _secrets_err="$(mktemp)"
        if _secrets="$(${exportScript} 2> "$_secrets_err")"; then
          eval "$_secrets"
        else
          if [[ -t 2 && -z ''${NO_COLOR:-} ]]; then
            _dim=$'\e[2m' _alert=$'\e[1;97;41m' _off=$'\e[0m'
          else
            _dim="" _alert="" _off=""
          fi
          printf '%s%s%s\n\n%s %s %s\n%s\n\n' "$_dim" "$(< "$_secrets_err")" "$_off" "$_alert" ${
            lib.escapeShellArg (
              if useOpenbao then
                "Build secrets not loaded: run 'bao login -method=oidc', then 'direnv reload'"
              else if ageRecipients != null then
                "Build secrets not loaded: store them with 'secretspec set <NAME>' (your ~/.ssh key must be in ${ageRecipients}), then 'direnv reload'"
              else
                "Build secrets not loaded: store them with 'secretspec set <NAME>' or set services.ts1997.secrets.provider, then 'direnv reload'"
            )
          } "$_off" "Missing: ${lib.concatStringsSep ", " names}" >&2
          unset _dim _alert _off
        fi
        rm -f "$_secrets_err"
        unset _secrets _secrets_err
      '';
    })
  ];
}
