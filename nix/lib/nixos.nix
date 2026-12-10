{
  mkTokenScripts = import ./mkTokenScripts.nixos.nix;
  mkInfraScripts = import ./mkInfraScripts.nixos.nix;
  masterIdentity = import ./master-identity.nix;
  monitoring = import ./monitoring.nix;
  # Common secrets (JSON object), readable by people, master and CI
  sharedTokensFile = ../../secrets/build-pipeline/tokens.json.age;
}
