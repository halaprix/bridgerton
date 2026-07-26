# Bridgerton GitHub Pages Site Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Create a static, responsive, highly polished GitHub Pages landing site for Bridgerton in `site/`, matching the exact visual style, layout structure, color system, and animated SVG diagram patterns of `agent-relay/site`.

**Architecture:** A static site residing under `site/` (`.nojekyll`, `404.html`, `index.html`, `styles.css`) using vanilla HTML5 and CSS3. Features sticky glassmorphism navigation rail, dark grid hero section, CSS keyframe-animated SVG cross-chain routing visualizer, state machine tables, definition grids, containment lists, terminal quickstart window, and custom 404 page.

**Tech Stack:** HTML5, CSS3 (Vanilla CSS with CSS Variables and Keyframe Animations), SVG.

---

### Task 1: Setup `.nojekyll` and `site/styles.css`

**Files:**
- Create: `site/.nojekyll`
- Create: `site/styles.css`

- [ ] **Step 1: Create `.nojekyll` file**

Create `site/.nojekyll` (empty file to bypass Jekyll build on GitHub Pages).

- [ ] **Step 2: Create `site/styles.css`**

Write the complete CSS design system including root color tokens (`--enclosure`, `--card`, `--ink`, `--muted`, `--line`, `--hair`, `--panel`, `--panel-ink`, `--patina`, `--patina-lift`, `--signal`, `--halt`), dark mode media query overrides, sticky top rail styling (`.rail`, `.rail__mark`, `.rail__nav`, `.rail__link`, `.rail__meta`), hero background grid layout (`.hero`, `.hero__inner`, `.eyebrow`, `.hero__title`, `.hero__stop`, `.hero__lede`, `.hero__actions`, `.btn`, `.btn--live`), animated SVG diagram rules (`.chain`, `.chain__svg`, `.wire`, `.wire--spent`, `.wire--idle`, `.chip`, `.chip--hold`, `.chip__label`, `.node`, `.node--open`, `.node--idle`, `.mark`, `.brk`, `.brk__pin`, `.flag`, `.pip`, `@keyframes draw`, `@keyframes wake`, `@keyframes spend`, `@keyframes flash`, `@keyframes pop`), content band sections (`.band`, `.band__label`, `.band__title`, `.band__lede`), definition grid cards (`.defs`, `.def`, `.def__k`, `.def__v`), procedure step list (`.steps`, `.step`, `.step__n`, `.step__cmd`, `.step__text`), status table (`.codes`, `.codes__caption`, `.codes__num`, `.dot`, `.dot--ok`, `.dot--hold`, `.dot--stop`), containment list (`.rows`, `.row`, `.row__tag`, `.row__text`), dark terminal box (`.term`, `.term__line`, `.term__p`, `.term__line--note`), and footer (`.foot`, `.foot__mark`, `.foot__meta`).

- [ ] **Step 3: Commit Task 1**

```bash
git add site/.nojekyll site/styles.css
git commit -m "feat(site): setup .nojekyll and complete design system in styles.css"
```

---

### Task 2: Create Custom 404 Page (`site/404.html`)

**Files:**
- Create: `site/404.html`

- [ ] **Step 1: Build `site/404.html`**

Create a responsive 404 error page matching the design system:
- HTML5 markup with `meta` viewport and color-scheme.
- Header rail with `Bridgerton` mark and `Return to site` link (`index.html`).
- Dark panel hero container displaying `404`, `Route Not Found`, and error description: "The requested cross-chain path or document does not exist."
- Styled action button to return to home (`./index.html`).
- Footer tag matching site footer (`Bridgerton · 0.2.0 · MIT`).

- [ ] **Step 2: Commit Task 2**

```bash
git add site/404.html
git commit -m "feat(site): add custom 404 page styled to match theme"
```

---

### Task 3: Build Main Landing Page (`site/index.html`)

**Files:**
- Create: `site/index.html`

- [ ] **Step 1: Create `site/index.html` structure**

Build `site/index.html` containing:
1. `<head>` metadata, title (`Bridgerton — modular cross-chain messaging framework`), description, stylesheet link (`./styles.css`).
2. Skip-to-content accessibility link (`a.skip`).
3. Top Rail Header (`header.rail`):
   - Mark: `Bridgerton`
   - Links: `#topology`, `#workflow`, `#lifecycle`, `#security`, `#setup`
   - Meta: `v0.2.0`
4. Hero Section (`section.hero`):
   - Eyebrow: `Cross-Chain Messaging Framework · Solady On-Chain`
   - Title: `No single bridge failure should halt cross-chain delivery.`
   - Lede: `Modular, quorum-governed cross-chain relay. Routers own the protocol, adapters are thin byte pipes, and off-chain keepers co-sign receipts for M-of-N finality.`
   - Actions: `[Install it]` (`#setup`), `[See topology]` (`#topology`).
   - SVG Cross-Chain Quorum Diagram (`figure.chain`):
     - SVG width 460 x 442 viewBox.
     - Node 1: Sender / Source Chain Router (`RouterA`).
     - Node 2: Bridge Adapters split (`CCIPAdapter`, `LayerZeroAdapter`, `WormholeAdapter`).
     - Dead bridge visual indicator with broken contact animation (`quota / stall`).
     - Destination Chain Router (`RouterB`).
     - Execution pip indicators (`IBridgertonReceiver`).
     - Off-chain Keepers multisig node (`acknowledge()`) and failover retry path (`retryMessage()`).
     - Log caption element (`figcaption.log`) detailing step-by-step execution timeline (`message sent`, `CCIP vote 1/2`, `LayerZero vote 2/2`, `quorum reached`, `receiver executed`, `keeper 2-of-3 ACK`).
5. Topology Band (`section.band#topology`):
   - Title: `Four decoupled layers, zero single points of failure`
   - Definition grid (`dl.defs`):
     - Router-Centric Protocol: Protocol rules, deterministic message IDs, and idempotency belong strictly to the Router.
     - Thin Byte Pipe Adapters: ~50-100 lines of glue code per bridge; zero business logic.
     - Off-Chain Keeper Multisig: M-of-N co-signing of execution receipts before source finalization.
     - Permissionless Failover: Anyone can re-route stalled messages through untried registered bridges.
6. Procedure / Workflow Band (`section.band#workflow`):
   - Title: `Cross-Chain Message Lifecycle`
   - 6-step walkthrough (`ol.steps`):
     - `01 Router.sendMessage(...)`: Hashes payload and quorum threshold `M`, emits `MessageSent` per adapter plus `MessageDispatched`.
     - `02 Adapter Relay`: CCIP, LayerZero, and Wormhole adapters relay raw bytes to destination chain.
     - `03 Quorum Collection`: Destination Router collects 1 vote per distinct adapter; lower counts stay pending.
     - `04 Receiver Execution`: Destination Router executes `IBridgertonReceiver` once upon reaching `M` distinct votes under try/catch.
     - `05 Keeper ACK`: Keepers verify execution, co-sign receipt, and submit `acknowledge()` back to source.
     - `06 Failover Retry`: Stalled deliveries are permissionlessly re-routed via `retryMessage()` through alternate bridges.
7. Message State Table Band (`section.band#lifecycle`):
   - Title: `Message Execution States`
   - Table (`table.codes`):
     - `Sent` (Dot: `--hold`, Code: 01): Initialized on source chain; adapter fees paid.
     - `Delivering` (Dot: `--hold`, Code: 02): Adapters voting on destination; pending `threshold M`.
     - `Delivered` (Dot: `--ok`, Code: 03): `M` distinct votes reached; `IBridgertonReceiver` executed.
     - `Acknowledged` (Dot: `--ok`, Code: 04): Keeper multisig quorum signed and recorded on source chain.
     - `Stalled / Retried` (Dot: `--stop`, Code: 05): Bridge delayed; keeper triggers permissionless retry on backup bridge lane.
8. Security & Containment Band (`section.band#security`):
   - Title: `Security Guarantees & Isolation`
   - Containment rows (`ul.rows`):
     - `solady minimal`: Minimal dependency footprint using Solady library for clean, gas-efficient, auditable contracts.
     - `idempotency`: Message IDs hash quorum threshold; duplicate adapter deliveries are silently rejected.
     - `bridge quorum`: `minQuorum ≥ 2` ensures no single compromised bridge can execute unauthorized payloads.
     - `keeper multisig`: Source chain receipt acknowledgment requires M-of-N ascending signer signatures.
     - `permissionless retry`: Retries can only replay identical registered bytes; no payload tampering is possible.
9. Quickstart & Setup Band (`section.band#setup`):
   - Title: `Quickstart & Local Verification`
   - Terminal window (`div.term`):
     - `$ pnpm install`
     - `$ forge test --root packages/contracts`
     - `$ pnpm --filter @bridgerton/keeper test`
     - `# Run 3-chain Anvil test environment with 3 bridges and 3 keepers`
     - `$ bash scripts/e2e-local.sh`
   - Note on local test scenarios (Scenario A: 2-of-2 quorum send, Scenario B: dead bridge mid-flight failover).
10. Footer (`footer.foot`):
    - `Bridgerton` mark and `0.2.0 · MIT`.

- [ ] **Step 2: Commit Task 3**

```bash
git add site/index.html
git commit -m "feat(site): build main landing page with interactive SVG diagram and technical bands"
```

---

### Task 4: Verification & Quality Assurance

**Files:**
- Read: `site/index.html`
- Read: `site/styles.css`
- Read: `site/404.html`
- Read: `site/.nojekyll`

- [ ] **Step 1: Check HTML/CSS syntax and structural integrity**

Run a local verification command (e.g., test serving or checking file existence, node script validation if applicable).

- [ ] **Step 2: Verify git status**

Ensure working tree is clean and `site/` contains all 4 files (`.nojekyll`, `404.html`, `index.html`, `styles.css`).

- [ ] **Step 3: Commit final verification adjustments if any**

```bash
git add site/
git commit -m "chore(site): finalize Bridgerton GitHub Pages site build"
```
