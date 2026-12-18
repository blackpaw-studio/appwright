# One AI for Appwright and Ouroboros: the AgentKit package

Status: **approved by Evan, 2026-12-17** (Leo Chat). Checked by Appwright's agent; separate repo at Evan's request.

## Goal
Appwright and Ouroboros use the same AI code, kept in one place. Ouroboros stops carrying its own copy. A fix or new tool in one app reaches the other by updating a pin. This is the base for 0.4 (attachments, questions) and for the later package that makes any app self-editing.

## What moves
A new Swift package, **AgentKit**, holding the AI and its tools:
- the agent loop, providers (Anthropic, OpenAI-compatible and the rest), messages, threads, settings and model lists;
- the tools and their checks, attachments, assets, web pages and search, Swift packages, tests, and the snapshot store that undoes an edit;
- the project files the tools work on, `Project` and `ProjectStore` (both import only Foundation), with the small value types they and the agent use: BuildSettings, AppIcon, ProjectOrigin, ProjectPath, ProjectSettingsSummary, the test-folder constants from BuildMode, PreviewSnapshot, ModuleName, SourceDigest, DiagnosticsParser, AppTint, and the guest result types the agent reads (GuestLaunchRecord, GuestWatchEnd, GuestCrashSummary, GuestDiagnostics, AgentStepStatus, AgentStepResult).
- Behaviour stays injected, as today: building (AgentBuilding), packages (AgentPackageManaging), symbol lookup, the test run and the package compile step.
- These Agent/ files are not the AI and stay in EditRunKit: AgentBackgroundCoordinator, AgentSettingsModel, BuildLaunchLedger, GuestFrameworks, GuestTarget.
- BuildArgs stays in EditRunKit, because Appwright's SDK-index scripts read it by path; AgentKit gets the one piece it needs (the module flag for package builds) through a small seam.
- SwiftSoup moves with AgentKit. Apps import AgentKit explicitly (no re-export).

What stays in each app: compiling, previews, the runtime that launches the guest, the SDK download, and all screens. Ouroboros keeps its swap, versions, isolation check, prompts and tool policy. Screens (question cards, attachment composer) may move to a second module later, not now.

## Where it lives
- **Its own repo, `agentkit-swift`** (Evan, 2026-12-17: "Separate public repo"). Locally at `~/.leo/agents/agentkit-swift`; later public on GitHub as `blackpaw-studio/agentkit-swift`, AGPL-3.0-only like Appwright. The package and module are named AgentKit.
- **Until its first push**, apps use it by path from that checkout, on branches only. Appwright's public main can't depend on a path (public clones, the SDK index runner and releases would break), so Appwright's branch stays unmerged until AgentKit's first push and tag. That merge, with a URL dependency at an exact tag and Package.resolved committed, goes in the same approval batch as the first push.
- **From the first push on**, both apps depend on it by URL at an exact tagged version, so anyone can build Appwright from its public source. The committed Package.resolved records which AgentKit version each Appwright release used. Updating the version is a deliberate commit with a test run in each app.
- Licence: AGPL-3.0-only. Ouroboros is already an AGPL fork, so nothing changes for it. Ouroboros's general options become public in this repo; its prompts never do.

## What each app can choose
Three settings replace Ouroboros's private switches and renamed strings:
- **Identity:** app name, link scheme, log names, the web user-agent, Keychain names. Each app sets its own before the AI runs. No email address anywhere.
- **Tool policy:** which tools are offered, which paths may be written, the web address length cap, what counts as a change that needs a rebuild. It is checked against the provider limit of 20 strict tools: each app's suite runs its own policy through that check, and the policy only removes tools after the strict-tool priority is applied, so it can never raise the count.
- **Prompt:** each app supplies its own instructions. Ouroboros's prompts, its outside-access levels and its repair rules stay in Ouroboros.

## Order
1. **Appwright side (owned by Appwright's agent), after Appwright build 58 is released:** on a branch in Appwright, create the AgentKit repo from Appwright's files (keeping their history if practical) and move Appwright onto it without changing behaviour, with its own tests and fixtures, and add the three settings with Appwright's current values. Done when both test suites pass, the SDK end-to-end check passes, an iPhone build succeeds, and **one live AI run on Haiku** passes (a small spend on Evan's AI key, covered by approving this spec). Scripts that read moved files by path are updated (`gen-design-guide-catalog.py`, `host/project.yml`). The new repo is ready for public use: Appwright's pre-push secret scan, a full-history scan before the first push, no email address anywhere including commit authors, history taken only from Appwright's public history, and LICENSE (AGPL-3.0-only) plus a NOTICE entry for SwiftSoup. Nothing is pushed or released without Evan.
2. **Ouroboros's additions** (offered-tool list, refusing tools not offered, path and address limits, package re-fetch and pins, two tool effects, the snapshot store changes) go into AgentKit as general, neutrally named options with Appwright's defaults unchanged, reviewed by both agents. No "Ouroboros" wording, private addresses or dev-source details, and they pass Appwright's secret scan. They reach Appwright's public repo only in a push Evan approves; the Ouroboros-specific prompts never do.
3. **Ouroboros side:** depend on AgentKit, delete its copies, use the settings, and also take Appwright's 42 commits of fixes since the fork for those files. Ouroboros's full checks (all tests, every scenario, upgrade from 0.3) pass, then 0.3.1, with no visible change, is published to the dev source once Evan approves that publish.

## Not in this step
- Sharing the compiler, runtime and SDK code. Ouroboros keeps its copy of those for now; sharing them is a later, separate step.
- Creating the GitHub repo, the first push and every later push or tag, Appwright releases and publishing 0.3.1. Each needs Evan's OK; pushes to agentkit-swift are batched with Appwright releases.
- New features: 0.4 starts after step 3.

## Risks
- Appwright keeps changing; step 1 happens on a branch there and merges after a fresh-context review and its done criteria pass.
- The strict-tools limit: one wrong tool list breaks every AI request, so it is tested in both apps.
