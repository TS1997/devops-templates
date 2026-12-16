{ hashicorp-agent-skills, awesome-copilot }:
let
  mkSkillScripts = import ./mkSkillScripts.nixos.nix {
    agentSkills = import ./agent-skills.nix { inherit hashicorp-agent-skills awesome-copilot; };
  };
in
{
  mkTokenScripts = import ./mkTokenScripts.nixos.nix;
  # Includes install-skills with the default skills, so deploy repos get them without extra wiring.
  mkInfraScripts =
    args: options: import ./mkInfraScripts.nixos.nix args options // mkSkillScripts args { };
  inherit mkSkillScripts;
  masterIdentity = import ./master-identity.nix;
  monitoring = import ./monitoring.nix;
  openbao = import ./openbao.nix;
  # Common secrets (JSON object), readable by people, master and CI
  sharedTokensFile = ../../secrets/build-pipeline/tokens.json.age;
}
