{
  writeShellApplication,
  curl,
  jq,
  python3,
}:
# `bao operator generate-root` needs a token in OpenBao >= 2.5.3, even for -decode, so this uses the legacy API.
writeShellApplication {
  name = "openbao-generate-root";
  runtimeInputs = [
    curl
    jq
    python3
  ];
  text = ''
    set +x
    addr=''${1:-''${BAO_ADDR:-unix:///run/openbao/openbao.sock}}
    if [[ $addr == unix://* ]]; then
      curl_args=(--unix-socket "''${addr#unix://}")
      base=http://localhost
    else
      curl_args=()
      base=$addr
    fi
    api() { curl -s --fail-with-body "''${curl_args[@]}" "$@"; }

    api -X DELETE "$base/v1/sys/generate-root/attempt" > /dev/null 2>&1 || true
    if ! started=$(api -X PUT "$base/v1/sys/generate-root/attempt"); then
      echo "Could not start root generation: $started" >&2
      echo "The listener needs disable_unauthed_generate_root_endpoints = false." >&2
      exit 1
    fi
    NONCE=$(jq -er .nonce <<< "$started")
    OTP=$(jq -er .otp <<< "$started")
    required=$(jq -er .required <<< "$started")
    export NONCE OTP
    echo "Enter $required different recovery keys." >&2

    while true; do
      IFS= read -rs -p 'Recovery key: ' KEY
      echo >&2
      export KEY
      if ! result=$(jq -n '{key: env.KEY, nonce: env.NONCE}' | api -X PUT --data @- "$base/v1/sys/generate-root/update"); then
        echo "Rejected: $(jq -r '.errors | join("; ")' <<< "$result" 2> /dev/null || echo "$result")" >&2
        continue
      fi
      unset KEY
      if [[ $(jq -r .complete <<< "$result") == true ]]; then
        break
      fi
      echo "$(jq -r .progress <<< "$result")/$required" >&2
    done

    ENCODED=$(jq -er '.encoded_token // .encoded_root_token' <<< "$result")
    export ENCODED
    python3 -c '
    import base64, os
    e = os.environ["ENCODED"]
    raw = base64.b64decode(e + "=" * (-len(e) % 4))
    print(bytes(a ^ b for a, b in zip(raw, os.environ["OTP"].encode())).decode())
    '
  '';
}
