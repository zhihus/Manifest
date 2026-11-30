# Tasks: enforce-todoing-role-access

## 1. Runtime contract

- [ ] FR 1.1 inspect installed ZCode tool and subagent contracts
  Record the installed ZCode version, Agent/Task dispatch schema, command-tool names, subagent identity values, and effective tool inheritance in openspec/changes/enforce-todoing-role-access/design.md.
  Stop: evidence is captured for every field used by the enforcement design.

- [ ] FR 1.2 define least-privilege role profiles
  Add the exact per-role tool matrix to design.md and create templates under skills/manifest-init/templates/zcode/agents/.
  Stop: every role profile has a mechanically checkable allowlist and no unrestricted inheritance.

## 2. Enforcement

- [ ] FR 2.1 deploy custom role profiles
  Add workspace profile templates under skills/manifest-init/templates/zcode/agents/ and update skills/manifest-init/scripts/install.sh to install them additively into .zcode/agents/.
  Stop: every Manifest role dispatch resolves to an approved profile without overwriting foreign or user-level profiles.

- [ ] FR 2.2 enforce subagent dispatch allowlist
  Add the dispatch guard to skills/manifest-init/scripts/hook-dispatch/ and register it in skills/manifest-init/scripts/hook-catalog.json; update hook-sync.pl and hook-validate.pl.
  Stop: negative tests prove unrestricted general-purpose and unknown profile dispatch are rejected.

- [ ] FR 2.3 deny role command execution and protected-path access
  Implement the role-aware guard in skills/manifest-init/scripts/hook-dispatch/ and add skills/manifest-init/tests/test-hook-todoing-role-access.sh.
  Stop: every discovered command tool and protected path route is covered by a tested deny rule.

- [ ] FR 2.4 preserve Orchestrator access and document workflow
  Update workflow/README.ru.md, workflow/README.en.md, and skills/manifest-init/references/todoing-agent-workflow.md. Keep primary-session Todoing access functional.
  Stop: docs distinguish Orchestrator authority from role-agent restrictions.

## 3. Security verification

- [ ] FR 3.1 add adversarial role-agent tests
  Extend skills/manifest-init/tests/test-hook-todoing-role-access.sh with direct CLI, alternate executable, shell/script, MCP, protected-path, malformed-dispatch, and guard-failure cases.
  Stop: every role-agent attempt is denied before Todoing or protected state is reached.

- [ ] FR 3.2 verify installed ZCode behavior
  Record Trust, /reload, approved custom roles, blocked general-purpose dispatch, and role command denial in openspec/changes/enforce-todoing-role-access/verify.md.
  Stop: evidence includes runtime version, hook logs, and positive/negative outcomes.

- [ ] FR 3.3 document the same-user boundary
  Update docs/architecture/todoing-contract.ru.md and the bilingual workflow runbooks with the exact ZCode-mediated boundary and OS-isolation limitation.
  Stop: no documentation claims protection against arbitrary same-user processes.
