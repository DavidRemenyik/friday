# Friday Documentation

Index of architecture docs, protocol specs, maintainer guides, and per-directory `AGENTS.md` maps across the repository.

## Guides in `docs/`

| Document | Audience | Covers |
| :-- | :-- | :-- |
| [`agent-bridge.md`](agent-bridge.md) | Contributors &amp; tool authors | Local Unix-socket Agent Bridge protocol (`v1`) linking interactive coding agents to Friday on Mac and iPhone |
| [`maintainers.md`](maintainers.md) | Maintainers | Release pipeline (`scripts/release.sh`), DMG signing and notarization, iPhone TestFlight, Confidential Space deploys, and site deploys |

## Project &amp; service docs

| Document | Covers |
| :-- | :-- |
| [`../README.md`](../README.md) | Product overview, keyboard gestures, privacy summary, open-source repositories, and quick start |
| [`../CONTRIBUTING.md`](../CONTRIBUTING.md) | Coding conventions, CLA, local setup, coding-agent rules, and verification checks |
| [`../SECURITY.md`](../SECURITY.md) | Sealed Friday Cloud attestation model, what is and isn't covered, and private vulnerability reporting |
| [`../server/README.md`](../server/README.md) | Gateway HTTP/WebSocket routes, local run instructions, and GCP Confidential Space setup |

## `AGENTS.md` maps (for humans &amp; coding agents)

Start with the root map, then open the file next to the directory you're editing:

| Map | Scope |
| :-- | :-- |
| [`../AGENTS.md`](../AGENTS.md) | Repository overview, code map, sibling checkouts (`../friday-chat`, `../friday-extensions`), commands, and project-wide rules |
| [`../Sources/Friday/AGENTS.md`](../Sources/Friday/AGENTS.md) | Mac app target: voice sessions, tools, writer, Git-backed memory, capture, dashboard, extensions host, and selftests |
| [`../Sources/FridayUI/AGENTS.md`](../Sources/FridayUI/AGENTS.md) | Notch island, drop composer, Agent Home/Zoo, `InkOverlay` + `InkEngine`, onboarding, Liquid Glass, and `IslandDemo` |
| [`../FridayChat/AGENTS.md`](../FridayChat/AGENTS.md) | Standalone Swift package shared by Mac and iPhone: chat engine, Markdown renderer, face types, and `Sealed.swift` attestation |
| [`../ios/AGENTS.md`](../ios/AGENTS.md) | Native iPhone app (`project.yml`), Share and Widget extensions, debug launch args, UI tests, and QA harness |
| [`../server/AGENTS.md`](../server/AGENTS.md) | Bun gateway and encrypted context service running inside Confidential Space boxes |
| [`../connectors/AGENTS.md`](../connectors/AGENTS.md) | Agent Bridge client connectors (`connectors/omo/`) and wire behavior |
| [`../site/AGENTS.md`](../site/AGENTS.md) | Original landing page (`site/`) and shared `face.js` rules |
| [`../site-v2/AGENTS.md`](../site-v2/AGENTS.md) | Production 3D website (`friday.vastveit.dev`) and Cloudflare Worker routes |
| [`../clips-v2/AGENTS.md`](../clips-v2/AGENTS.md) | HyperFrames source for the five home showcase clips |
| [`../film-v2/AGENTS.md`](../film-v2/AGENTS.md) | Current 33.8 s product film (`CLAUDE.md` pointer alongside) |
| [`../film/AGENTS.md`](../film/AGENTS.md) | Legacy 54 s HyperFrames demo kept for shared assets (`CLAUDE.md` pointer alongside) |
