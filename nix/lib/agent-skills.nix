{ hashicorp-agent-skills }:
{
  # All skills mkSkillScripts can install: name -> skill folder.
  available = {
    deploy-repo = ../../skills/deploy-repo;
    terraform-style-guide = "${hashicorp-agent-skills}/plugins/terraform/skills/terraform-style-guide";
    terraform-test = "${hashicorp-agent-skills}/plugins/terraform/skills/terraform-test";
  };

  # Installed in deploy repos by default.
  deployRepo = [
    "deploy-repo"
    "terraform-style-guide"
    "terraform-test"
  ];
}
