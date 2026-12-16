{
  writeShellApplication,
  openbao,
  jq,
  address,
}:
writeShellApplication {
  name = "openbao-login";
  runtimeInputs = [
    openbao
    jq
  ];
  runtimeEnv = {
    BAO_ADDR = address;
    BAO_SKIP_VERIFY = "false";
    BAO_DISABLE_REDIRECTS = "true";
  };
  text = ''
    set +x
    unset BAO_AGENT_ADDR VAULT_AGENT_ADDR BAO_NAMESPACE VAULT_NAMESPACE
    if (( $# )); then echo 'Usage: openbao-login' >&2; exit 1; fi
    umask 077
    github_token=
    if [[ -t 0 ]] && command -v gh > /dev/null; then
      github_token=$(gh auth token 2> /dev/null) || github_token=
    fi
    if [[ -z $github_token ]]; then
      IFS= read -rs -p 'GitHub token (read:org): ' github_token
      printf '\n' >&2
    fi
    [[ -n $github_token ]] || exit 1
    printf '%s' "$github_token" | bao write -format=json auth/github/login token=- |
      jq -er '.auth.client_token | select(type == "string" and length > 0)' |
      bao login -no-print -
    echo "Logged in to $BAO_ADDR."
  '';
}
