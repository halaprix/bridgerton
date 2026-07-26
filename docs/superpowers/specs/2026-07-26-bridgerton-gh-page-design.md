# Bridgerton GitHub Pages Site Design Spec

Date: 2026-07-26
Status: Approved
Target Directory: `site/`

## Overview

The goal of this project is to build a standalone, static GitHub Pages site for the **Bridgerton** cross-chain messaging framework. The site will adopt the exact aesthetic, design system, layout pattern, responsive structure, and SVG animation principles established in `agent-relay/site`.

Bridgerton is a lightweight, modular cross-chain messaging framework built around KISS principles: Routers own protocol rules, adapters are thin byte pipes, off-chain keepers sign M-of-N acknowledgments, and Solady contracts minimize audit surface. The GitHub Pages site will visually and technically communicate these guarantees to developers and security auditors.

## File & Directory Structure

All site files will reside in the `site/` directory:

```
site/
├── .nojekyll       # Empty file to bypass GitHub Pages Jekyll processing
├── 404.html        # Custom 404 error page matching site styling
├── index.html      # Primary landing page
└── styles.css      # Comprehensive design system, dark/light theme, layout, animations
```

## Design System (`styles.css`)

### Color Palette & Theme Tokens

The CSS architecture will mirror `agent-relay/site/styles.css`:

```css
:root {
  --enclosure: #e5e8e4;
  --card: #f4f6f3;
  --ink: #101614;
  --muted: #4e5b57;
  --line: rgba(16, 22, 20, 0.14);
  --hair: rgba(16, 22, 20, 0.08);
  --panel: #0d1214;
  --panel-line: rgba(214, 232, 227, 0.16);
  --panel-ink: #dfe8e4;
  --panel-muted: #8ba39d;
  --patina: #0b6e5f;
  --patina-lift: #3fc5ab;
  --signal: #e0a02a;
  --halt: #b0432c;

  --sans: ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
  --mono: ui-monospace, "SF Mono", SFMono-Regular, "Cascadia Mono", "JetBrains Mono", Menlo, Consolas, monospace;
}

@media (prefers-color-scheme: dark) {
  :root {
    --enclosure: #090d0e;
    --card: #111819;
    --ink: #e3e9e6;
    --muted: #94a5a0;
    --line: rgba(227, 233, 230, 0.16);
    --hair: rgba(227, 233, 230, 0.09);
    --panel: #10171a;
    --patina: #3fc5ab;
  }
}
```

### Components & Styling Scope
- **Top Rail Header (`.rail`)**: Sticky glassmorphism header with backdrop blur, brand mark, section navigation links, and version tag (`v0.2.0`).
- **Hero Section (`.hero`)**: Dark panel background with subtle 28px grid overlay. Contains eyebrow text, headline, lede description, call-to-action buttons (`.btn`, `.btn--live`), and the signature animated SVG diagram.
- **Animated SVG Diagram (`.chain`)**: SVG container with glowing signal wires, chip node boxes, quorum pips, broken wire indicator for bridge failover, and a live step-by-step terminal execution log caption.
- **Bands (`.band`)**: Section containers with uppercase mono band labels, titles, ledes, and custom content widgets.
- **Content Layout Widgets**:
  - Definition Grid (`.defs`): Key-value pair cards highlighting architecture properties.
  - Procedure Walkthrough (`.steps`): Numbered sequential command / lifecycle steps.
  - State Table (`.codes`): Status table with colored indicator dots (`.dot--ok`, `.dot--hold`, `.dot--stop`).
  - Containment Rows (`.rows`): List rows with tag badges (`.row__tag`) and descriptive text (`.row__text`).
  - Terminal Window (`.term`): Dark code box with prompt icons (`$`) and inline note comments (`.term__line--note`).
- **Footer (`.foot`)**: Compact footer displaying brand name, version, and license information.

## Content & Layout Specification (`index.html`)

### 1. Header Rail
- Brand Mark: `Bridgerton`
- Navigation Links: `#topology`, `#workflow`, `#lifecycle`, `#security`, `#setup`
- Meta Tag: `v0.2.0`

### 2. Hero Section
- Eyebrow: `Cross-Chain Messaging Framework · Solady On-Chain`
- Headline: `No single bridge failure should halt cross-chain delivery.`
- Lede: `One message ID, M-of-N bridge quorum, off-chain keeper multisig, and permissionless failover. Routers own the protocol, adapters are thin byte pipes, and Solady keeps audit scope minimal.`
- Action Buttons:
  - `Quickstart` (Links to `#setup`)
  - `See Topology` (Links to `#topology`)
- **Animated SVG Diagram Specs**:
  - Source Chain Node (`RouterA`)
  - 3 Bridge Adapter Lanes (`CCIPAdapter`, `LayerZeroAdapter`, `WormholeAdapter`)
  - Delivery path to Destination Chain (`RouterB`)
  - Quorum verification (`M=2 of N=3`)
  - Receiver contract execution (`IBridgertonReceiver`)
  - Off-chain Keeper Multisig Ack (`acknowledge(receipt, sigs[])`) & Stalled Bridge Retry path (`retryMessage()`)
  - Animated log caption detailing execution steps.

### 3. Topology Band (`#topology`)
- Title: `Four decoupled layers, zero single points of failure`
- Lede: `Every component has one responsibility. The Router manages state and quorum; adapters transport raw bytes; keepers sign finality; receivers handle payload logic.`
- Definition Cards:
  - `Router-Centric Protocol`: Protocol rules, quorum verification, and idempotency belong strictly to the Router.
  - `Thin Byte Pipe Adapters`: 50-100 lines of glue code per bridge with zero protocol business logic.
  - `Off-Chain Keeper Multisig`: M-of-N co-signing of execution receipts before source finalization.
  - `Permissionless Failover`: Anyone can re-route stalled messages through untried registered bridges.

### 4. Workflow Band (`#workflow`)
- Title: `Cross-Chain Message Lifecycle`
- Lede: `The exact sequence from dispatch on the source chain to execution and multisig receipt confirmation.`
- Steps:
  1. `01 Router.sendMessage(...)` — Hashes payload and quorum threshold `M`, emits `MessageSent` per adapter and `MessageDispatched`.
  2. `02 Adapter Relay` — Bridge adapters (CCIP, LayerZero, Wormhole) relay raw bytes to destination chain.
  3. `03 Quorum Collection` — Destination Router collects 1 vote per distinct allowed adapter; lower counts stay pending.
  4. `04 Receiver Execution` — Destination Router executes `IBridgertonReceiver` exactly once upon reaching `M` votes under try/catch.
  5. `05 Keeper ACK` — Off-chain keepers verify execution, co-sign receipt, and submit `acknowledge()` back to source.
  6. `06 Failover Retry` — Stalled deliveries are permissionlessly re-routed via `retryMessage()` through alternate bridges.

### 5. Lifecycle & Status Band (`#lifecycle`)
- Title: `Message Execution States`
- Lede: `Deterministic state transitions enforced on-chain and observed by off-chain keepers.`
- Table Columns: `State`, `Quorum / Trigger`, `Description`
  - `Sent` (Dot: `--hold`): Initialized on source chain, fees distributed to adapters.
  - `Delivering` (Dot: `--hold`): Adapters voting on destination; pending `threshold M`.
  - `Delivered` (Dot: `--ok`): `M` distinct votes reached; `IBridgertonReceiver` executed.
  - `Acknowledged` (Dot: `--ok`): Keeper multisig quorum signed and recorded on source chain.
  - `Stalled / Retried` (Dot: `--stop`): Bridge delayed; keeper triggers permissionless retry on backup bridge lane.

### 6. Security Band (`#security`)
- Title: `Security Guarantees & Isolation`
- Lede: `Built for minimal audit scope and resistance to single-bridge compromises.`
- Rows:
  - `solady minimal`: Minimal dependency footprint using Solady library for clean, gas-efficient, auditable contracts.
  - `idempotency`: Message IDs hash quorum threshold; duplicate adapter deliveries are silently rejected.
  - `bridge quorum`: `minQuorum ≥ 2` ensures no single compromised bridge can execute unauthorized payloads.
  - `keeper multisig`: Source chain receipt acknowledgment requires M-of-N ascending signer signatures.
  - `permissionless retry`: Retries can only replay identical registered bytes; no payload tampering is possible.

### 7. Setup Band (`#setup`)
- Title: `Quickstart & Local Verification`
- Lede: `Run the full multi-chain Anvil test environment with three chains, three bridges, and three keepers.`
- Terminal Commands:
  ```bash
  $ pnpm install
  $ forge test --root packages/contracts
  $ pnpm --filter @bridgerton/keeper test
  $ bash scripts/e2e-local.sh
  ```
- Footnote on E2E testing scenarios (Scenario A: 2-of-2 quorum send, Scenario B: dead bridge mid-flight failover).

### 8. Footer
- Mark: `Bridgerton`
- Meta: `0.2.0 · MIT`

## Custom 404 Page (`404.html`)

A matching dark/light styled error page with:
- Top rail header (`Bridgerton` mark and `Back to Home` button)
- Centered hero section displaying `404 · Route Not Found`
- Terminal window error display
- Return button leading back to `./index.html`.

## Verification Criteria

1. Valid HTML5 and CSS3 syntax without external framework dependencies.
2. Responsive layout verified down to 360px mobile viewports.
3. Smooth keyframe animations for SVG diagram without jank or overlapping text.
4. Correct `.nojekyll` present for GitHub Pages deployment.
