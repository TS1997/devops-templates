{ hashicorp-agent-skills, awesome-copilot }:
{
  # All skills mkSkillScripts can install: name -> skill folder.
  available = {
    deploy-repo = ../../skills/deploy-repo;
    terraform-style-guide = "${hashicorp-agent-skills}/plugins/terraform/skills/terraform-style-guide";
    terraform-test = "${hashicorp-agent-skills}/plugins/terraform/skills/terraform-test";
    github-actions-hardening = "${awesome-copilot}/skills/github-actions-hardening";
    github-actions-efficiency = "${awesome-copilot}/skills/github-actions-efficiency";
  };

  # Installed in deploy repos by default.
  deployRepo = [
    "deploy-repo"
    "terraform-style-guide"
    "terraform-test"
    "github-actions-hardening"
    "github-actions-efficiency"
  ];
}
