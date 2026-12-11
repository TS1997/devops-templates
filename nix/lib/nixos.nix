{ hashicorp-agent-skills }:
{
  mkTokenScripts = import ./mkTokenScripts.nixos.nix;
  mkInfraScripts = import ./mkInfraScripts.nixos.nix;
  mkSkillScripts = import ./mkSkillScripts.nixos.nix {
    agentSkills = import ./agent-skills.nix { inherit hashicorp-agent-skills; };
  };
  masterIdentity = import ./master-identity.nix;
  monitoring = import ./monitoring.nix;
  # Common secrets (JSON object), readable by people, master and CI
  sharedTokensFile = ../../secrets/build-pipeline/tokens.json.age;
}
