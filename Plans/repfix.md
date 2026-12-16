# BF_REP / BF_ENet Fix Plan

Status: Phases 0–5 complete; in-editor PIE runs in an isolated cloned world and renders the replicated local client view, detached listen hosts render their local client view world, replication registers role-specific server/client systems, interest updates use spatial chunk queries with O(1) membership lookups, detached sessions fall back to the explicit non-GNS UDP backend when GNS is absent, and replication servers publish admission/query/LAN metadata; in-process multi-window swapchains remain deferred.
Scope: turn BF_REP into the replication **service** behind a first-class SDK `Replication` component, make BF_ENet/GNS a production-capable transport, and make editor `HEADLESS` / `LOCAL` multiplayer work with multiple windows talking over a simulated network.

---

## 0. Ground rules

- Game code uses the SDK/Core replication API. It does not import BF_REP internals.
- `Replication` is a first-class component in the SDK/BF_ECS schema.
- The `Replication` component holds the per-entity **selection** of other components that replicate when dirty.
- BF_REP is the service that evaluates selections, gathers dirty components, builds deltas, and applies network state.
- Fleet/wire identity never uses raw `ECS.Component_ID`.
- Replication systems are registered with the scheduler **only** for networked sessions.
- Single-player and editor-offline processes must have zero BF_REP systems in the scheduler.
- Multi-window play is implemented with one process per game window first, not by forcing multiple game scenes into the current BF_GPU renderer.

---

## 1. Target data model

### 1.1 `Replication` component

Move the current BF_REP-local `Rep_Component` concept into the SDK/BF_ECS schema as a canonical `Replication` component. Delete the dead `BF_ECS.Schema.Replication` and the BF_REP-local table registration.

Conceptually:

```text
Replication
  entries: fixed-capacity list of Replication_Entry

Replication_Entry
  component_key: stable network component ID / key
  enabled: bool
  ownership: All | Owner_Only | Skip_Owner
  policy: Static | Dormant | Continuous
  priority: u8
  channel: Unreliable | Unreliable_Sequenced | Reliable | Reliable_Ordered
  rate_floor_ticks: u32
```

Rules:

- An entry selects one component on the same entity. Only selected components replicate.
- `Dormant` means send when the selected component is dirty, subject to the rate floor.
- `Static` means send once on creation/baseline reset.
- `Continuous` means send on the snapshot cadence even without a dirty flag.
- Changing the `Replication` component itself is a structural change: add/remove selected component replication records and reconcile client state.
- The `Replication` component is authoritative selection metadata. Clients do not need to run the same selection logic to apply incoming state; clients maintain replicated component state from explicit lifecycle and snapshot records.
- Runtime evidence (baselines, last-sent ticks, per-client ACK state, dirty queues) lives in BF_REP service state, not inside the ECS component. The ECS component stays small and trivially storable.
- Keep a local cached `ECS.Component_ID` in a service-side binding for fast lookups, but serialize and hash with a stable network component ID.
- Increase/configure the entry limit instead of inheriting the current eight-entry assumption if gameplay needs it. Derive service capacity from world settings.

### 1.2 Stable component identity

Define a `Network_Component_ID` / component type key in Core/SDK:

- Assigned deterministically from the component's canonical schema/type key, or registered explicitly at startup.
- Same value in server and client processes/builds.
- Component registration must detect collisions.
- Handshake exchanges protocol version, engine/game version, and component schema hash/registry.
- Existing wire fields that contain `ECS.Component_ID` are replaced by stable network component IDs.
- Codec registration is keyed by that stable ID, not by local registration order.

### 1.3 Change tracking contract

BF_REP cannot rely on ad-hoc manual revision touching. Define one mutation contract:

- ECS SDK/component helpers mark changed components through `component_set`, `component_add`, `component_remove`, `entity_create`, `entity_destroy`, and ownership/selection changes.
- Engine systems that write replicated components use the same helpers.
- Direct ODE table writes remain possible only with an explicit `component_touch` / dirty call; add an optional debug check in networked builds to catch selected components whose revision did not move.
- Dirty keys are gathered once per server tick and shared across all clients, not re-collected per client.
- Entity/component lifecycle events are produced by the same mutation layer so spawn/destroy/add/remove/ownership replication does not depend on gameplay code remembering to call a separate API.

---

## 2. Core/SDK contract

### 2.1 Replication service ABI

Add a Core-owned `Replication_Service_ABI` (versioned, append-only) and cache its handle in the SDK. Required operations:

- Component/schema registration:
  - register stable component identity and codec;
  - declare default replication/config metadata if needed.
- Session control:
  - start dedicated/headless server;
  - start listen server;
  - connect as client;
  - stop/disconnect;
  - explicit tick/update and status query.
- Entity replication:
  - set/clear replication selection;
  - set ownership/authority;
  - mark component dirty;
  - query replicated state.
- Messaging:
  - RPC registration/send/receive;
  - RepNotify/event registration;
  - interest/chunk requests.
- Server information:
  - metadata, player count, map, version/schema, password/auth state for browser/LAN queries.

BF_REP implements this ABI. Core must not import BF_REP implementation packages. BF_REP should consume ECS/transport through Core service ABIs or shared Core-owned data types where possible, rather than statically importing sibling DLL packages and duplicating their globals.

### 2.2 Session modes and configuration

Define explicit runtime session modes:

```text
Offline
Dedicated_Server   // HEADLESS: authoritative world, no renderer
Listen_Server      // LOCAL: authoritative world + local player view
Client
```

Configuration comes from project settings plus CLI/environment:

```text
--offline
--server / --headless
--listen
--connect host:port
--port N
--max-players N
--server-name ...
--map ...
--password ...
--sim-loss / --sim-lag / --sim-reorder   // editor/dev simulated network
```

Remove hidden autostart from the tick callback. The application/editor explicitly starts the configured session. Default game behavior can still start a configured default session, but that decision happens in the app/engine bootstrap, not inside `BF_REP.SessionTick`.

### 2.3 Scheduler registration gate

Current problem: `BF_REP.module_activate` always registers `BF_REP.SessionTick`, and it is a `.Game` system, so it is skipped in editor builds and runs even in non-networked game sessions.

Target:

- Determine whether this process is a networked session before module activation/scheduler build.
- `BF_REP.module_activate` registers systems only when the session mode is one of Dedicated/Listen/Client.
- Register only role-appropriate systems:
  - server capture/send tick for Dedicated and Listen;
  - client apply tick for Client and the local view of Listen;
  - no client/server systems in Offline.
- Use an explicit scheduler domain/access contract so the systems are not accidentally filtered out in an editor-hosted network session. Prefer `.Any` with networking access masks, or introduce a dedicated network domain if the scheduler grows one.
- Server tick runs after simulation produces changes; client apply runs before gameplay reads replicated state; input/send runs after input capture.
- Access masks must express ordering against gameplay/ECS systems that write replicated components.
- Do not implement "only networked" as a system that registers everywhere and immediately returns. The scheduler must not contain BF_REP systems in offline sessions.
- For process-per-mode editor launches, startup gating is sufficient.
- If runtime offline → connect or in-editor PIE is required later, add Core scheduler support to add/remove/rebuild systems between frames during session transitions. Do not tick a disabled network system forever.

---

## 3. BF_REP repair

### 3.1 Remove duplicate/local replication declarations

- Delete BF_REP's lazy `Rep_Component` table creation and hardcoded `1024` capacity.
- Use the canonical SDK `Replication` component table registered by BF_ECS.
- Remove `BF_REP/REP_Core.odin` local component definitions that duplicate the SDK schema; keep only service-internal runtime types.
- Derive internal capacities from world/session settings.
- Remove/replace `BF_ECS.Schema.Replication` dead code with the canonical schema.

### 3.2 Unify replication paths

Keep one authoritative replication path per state type:

- Use the chunk/interest snapshot-delta path for replicated entity state.
- Remove the global `Rep_Server` / `Rep_Packet` path that sends every declared component to every client and ignores interest/channel/priority, or restrict it strictly to non-spatial control data.
- Reliable control channel handles spawn/destroy/component add/remove/ownership/RPC/RepNotify.
- Snapshot/delta channel handles selected component state.
- A client must never receive the same entity/component from two competing baselines.

### 3.3 Entity and component lifecycle

Implement explicit lifecycle replication:

- Stable server-assigned `Network_Entity_ID`, separate from local ECS handle.
- Spawn/despawn records.
- Component add/remove records when a selected component appears or disappears.
- `Replication` selection changes reconcile what is currently replicated.
- Ownership/authority changes.
- Client-side mapping from network entity ID to local entity handle, creation/destruction, component add/remove, and chunk membership for replicated entities.
- Stale client entities/components are removed when deselected or destroyed.

### 3.4 Correctness fixes

- Fix `rep_quantize_field` raw fallback: do not store the raw marker in the same sign-sensitive `f32` bits. Use a separate tag/kind in the wire field or preserve the full 32-bit payload with out-of-band encoding.
- Make packet/stream application transactional or at least record-validated before mutation, so a malformed later record cannot leave a partially applied snapshot/delta.
- Fix snapshot failure recovery:
  - hash mismatch/decode failure resets assembling state and buffered bytes;
  - invalidate/retain the previous baseline appropriately;
  - request a new snapshot/resync automatically instead of leaving a subscription stuck in `Snapshotting`/`assembling`;
  - recover from snapshot capture failure after `begin_snapshot`.
- Validate NaN/Inf in interest positions, radii, transforms, and packet decoding.
- Enforce `client_capacity` and subscription limits consistently.
- Clean up empty map entries, subscriber lists, and per-client slices on release/unregister/session stop.
- Remove/clean up replication table registration and schema bindings on session shutdown.
- Fix client chunk-entity membership so replicated entities are visible to chunk-based extraction/rendering.
- Consume interest add/remove events to drive chunk subscriptions automatically; do not require only manual chunk requests.
- Avoid linear membership searches in hot paths; use per-client lookup maps or sorted/bitset representations.
- Add per-client send budgets, record caps, priority ordering, and batching before claiming 250-player viability.
- Replace duplicated interest scans with a spatial/chunk query and shared dirty gathering.

### 3.5 Session and local-host behavior

- Separate authoritative world and local client view cleanly.
- `Dedicated_Server` / `HEADLESS`:
  - server world only;
  - no renderer/UI;
  - register server systems only.
- `Listen_Server` / `LOCAL`:
  - authoritative server world plus a local player/client view;
  - local client must use the same replication apply/interpolation path as remote clients;
  - do not create a receive-only second world that is neither simulated nor rendered;
  - run local client over an in-process loopback connection or an explicitly defined local client session, including tick time, codecs, chunk subscription, interpolation, and rendering.
- `Client`:
  - connect to server;
  - register client systems only;
  - prediction/input send hooks optional and explicit.
- Wire up prediction, lag compensation, RPC/RepNotify, terrain deformation, metrics, and replay only through explicit service hooks; keep them out of the critical path until the core path is correct.

### 3.6 Performance targets

- Server snapshot work should scale with changed entities × interested clients, not all entities × all clients.
- Interest update should use spatial/chunk indexing rather than scanning all chunks and all entities per client per tick.
- Avoid per-packet heap allocation/copies where buffers can be reused.
- Add benchmarks/metrics for:
  - entities and changed components per tick;
  - 64/250 clients in a synthetic harness;
  - interest rebuild cost;
  - snapshot/delta build cost;
  - wire bytes per client per second;
  - per-frame CPU time budget.

---

## 4. BF_ENet / GNS repair

### 4.1 Choose the production transport model

Do not keep the current hybrid where BF_ENet runs its own handshake, AEAD encryption, reliability, ACK/retransmission, and fragmentation over GNS configured as unreliable unencrypted datagrams.

Recommended target:

- **GNS is the production backend** and owns:
  - connection lifecycle;
  - reliability/ordering/lanes;
  - encryption/authentication;
  - NAT traversal/relay/P2P capabilities where enabled.
- BF_ENet becomes a transport/channel/message facade over the backend:
  - maps reliable/unreliable channel semantics to GNS send flags/lanes;
  - keeps an application-level protocol/version/schema handshake and admission policy.
- Keep BF_ENet's custom protocol only as an explicit non-GNS backend if still needed for tests/other transports. Do not label that backend GNS.
- Keep Loopback as a deterministic unit-test backend. Add a documented simulated-network mode for editor/dev use.

### 4.2 GNS runtime and bindings

- Remove the process-global `GNS_ACTIVE_BACKEND` singleton.
- Introduce one process-owned `GNS_Runtime`:
  - loads the library once;
  - performs `GameNetworkingSockets_Init` / shutdown correctly;
  - owns global config/callbacks;
  - dispatches status callbacks to the right transport/connection by connection handle/user data.
- Allow a process to own the required listen socket(s)/connections for its session role. Do not assume one transport object equals the whole GNS runtime.
- Verify every binding against the exact GNS headers:
  - status callback pointer vs by-value signature;
  - `GameNetworkingSockets_Init` error-buffer ABI;
  - struct layouts/packing and enum values;
  - exported symbol names;
  - init/kill and library unload lifetime.
- Add the missing bindings needed for production use:
  - connection info/state and user data;
  - realtime status/ping;
  - reliable/unreliable send flags and lanes;
  - listen/connect by IP;
  - P2P/relay/auth configuration where supported;
  - clean shutdown.
- Add build/package/copy steps for `GameNetworkingSockets.dll` / `.so` / `.dylib` and accurate runtime availability checks.

### 4.3 Connection admission and protocol

- Do not accept a connection directly into gameplay before validation.
- Add an admission state machine:
  - connection established;
  - protocol/version/game/schema handshake;
  - auth/password/max-player checks;
  - accept into session or close with reason.
- Add a server query/control message path separate from snapshot state:
  - server metadata: name, map, version/schema, player count/max, rules, password flag;
  - rate limit and validate queries.
- Add direct connection support:
  - hostname resolution to IP addresses;
  - `host:port` parsing;
  - IPv4/IPv6 handling;
  - clear connection error reporting.
- Add listen/dedicated server configuration and clean shutdown.
- Add LAN discovery:
  - discovery broadcast/multicast or GNS LAN capability;
  - query response with server metadata;
  - deduplicate discovered servers and expire stale entries.
- Add a server browser data provider on top of direct/LAN/relay query results. GNS is not itself a server browser or matchmaking service.

### 4.4 Transport hardening

- Add explicit send/queue limits, connection timeouts, and backpressure.
- Batch/coalesce messages appropriately and avoid `ordered_remove(0)` hot paths.
- Poll more than one message per call where GNS supports it.
- Fix event queue growth/copying and ensure scratch buffers are safe for the GNS send contract.
- Add fake loss/lag/reorder/duplicate hooks for editor simulated networking, mapped to GNS config or Loopback simulation.
- Keep protocol/version compatibility explicit; reject incompatible clients with a clear reason.

---

## 5. Editor play modes and multi-window

### 5.1 Process-per-window first

Use separate processes for gameplay windows:

- One HEADLESS dedicated server process, or
- One LOCAL listen-server window process owning the authoritative world and local player view,
- One or more client game-window processes connecting to the host.

Each process owns its own SDL/Vulkan window, GPU renderer, ECS world, BF_REP session, and GNS runtime. This fits the current single-window BF_GPU renderer.

Do not try to add gameplay rendering to `Window_Popup` / `UI_Targets`; those are torn-out UI panels only.

### 5.2 Editor orchestration

- Wire `Play_Mode` through `play_start` / `play_worker`:
  - `Headless`: build/run the headless profile with server arguments.
  - `Local_Host`: launch listen-server process with a game window.
  - Client windows: spawn one or more client processes with `--connect`.
  - `Single_External`: explicit direct-connect/client launch.
  - `PIE`: defer until in-editor session rendering and dynamic scheduler support exist.
- Enable the corresponding play-mode menu entries.
- Add an editor process manager:
  - allocate/validate ports;
  - launch and track child processes;
  - capture stdout/stderr in the terminal;
  - stop all children together;
  - report crashes/startup failures clearly;
  - restart a server or client without relaunching the editor.
- Pass all session configuration via CLI/env/settings, not hidden globals.
- Add `sim-loss` / `sim-lag` / `sim-reorder` controls for local simulated-network play.
- For process-per-window local play, localhost GNS is acceptable initially. If a socket-free deterministic simulated network is required later, add an IPC/shared-memory `Simulated_Network` backend and use it for editor-spawned processes. Keep in-memory Loopback for same-process unit tests.

### 5.3 In-process multi-window: later/optional

Only pursue if process-per-window is insufficient. It requires:

- multiple BF_GPU render targets/swapchains/scenes and per-window camera/input;
- BF_UI gameplay contexts per window, not only UI event routing;
- non-global BF_REP sessions and worlds;
- scheduler dynamic session system registration;
- shared in-process transport/simulated network service.

Treat this as a separate architectural project, not part of the first BF_REP/BF_ENet fix.

---

## 6. Implementation phases

### Phase 0 — Contracts and guardrails

- Write the Core/SDK `Replication` component schema and session-mode contract.
- Define stable network component IDs and schema handshake requirements.
- Decide and document GNS-native transport as the production default.
- Add tests that assert offline/editor sessions do not register BF_REP systems.

### Phase 1 — Core/SDK and ECS foundation

Likely areas: `Engine/src/Core/`, `Engine/src/Modules/BF_ECS/`.

- Add canonical `Replication` component to SDK/BF_ECS schema and builtins.
- Remove/replace dead `BF_ECS.Schema.Replication`.
- Add stable network component IDs and schema hash/registry.
- Add Core `Replication_Service_ABI` and SDK wrappers.
- Add mutation helpers with reliable dirty/lifecycle tracking.
- Add session-mode config (project + CLI/env) and scheduler registration gating.
- Add runtime scheduler enable/remove support only if offline→connect/in-editor PIE is in scope for the same milestone.

### Phase 2 — BF_REP core service

Likely areas: `Engine/src/Modules/BF_REP/`.

- Bind BF_REP to the canonical `Replication` component; remove local table registration.
- Replace wire component IDs with stable network component IDs; add handshake validation.
- Unify around chunk/interest + reliable control path; remove/gate global packet path.
- Implement entity/component lifecycle and ownership replication.
- Fix quantize sign bug, snapshot failure recovery, transaction/apply safety, NaN validation, capacity/cleanup, chunk membership, event-driven subscriptions.
- Implement explicit Dedicated/Listen/Client sessions and local client view.
- Register scheduler systems only for active networked roles.
- Add service-level metrics and integration tests.

### Phase 3 — BF_ENet/GNS transport

Likely areas: `Engine/src/Modules/BF_ENet/`.

- Refactor GNS runtime singleton/callback/lifecycle and fix header-verified bindings.
- Implement GNS-native channel/reliability/encryption path and keep custom protocol only as an explicit alternate backend.
- Add admission handshake, connection info/ping, direct connect/DNS, listen configuration, LAN discovery, query metadata, rate limits, and packaging.
- Add real-GNS integration tests and simulated-network configuration.

### Phase 4 — Editor play modes / multi-window

Likely areas: `Engine/src/Modules/BF_Editor/`, `Project/rbs/`.

- Wire `Play_Mode`, menu enablement, build profiles, and child-process orchestration.
- Add `--headless`, `--listen`, `--connect`, `--port`, map/server args.
- Launch one server/listen process plus client windows.
- Capture process output in the terminal and manage shutdown/restart.
- Verify `LOCAL` host rendering and remote client connection.

### Phase 5 — Gameplay networking features and performance

- Wire prediction, input send, lag compensation, RPC, RepNotify, terrain hooks through explicit service APIs.
- Add server browser UI over query/LAN/direct results.
- Add soak/benchmark tests for many entities and clients.
- Add in-process multi-window/PIE only if the separate-process model is no longer acceptable.

---

## 7. Acceptance criteria

### Replication component / SDK

- A game can add a `Replication` component selecting multiple components on an entity using only SDK APIs.
- Only selected components replicate, and `Dormant` sends only when the selected component is dirty.
- Server and client builds with different component registration order exchange state correctly using stable network IDs.
- Offline/editor sessions contain no BF_REP scheduler systems; Dedicated/Listen/Client sessions contain only their role systems.

### BF_REP

- One entity/component has one authoritative wire path and baseline.
- Spawn/destroy/component add/remove/ownership work end-to-end.
- Snapshot failure, malformed packet, NaN, capacity, and shutdown tests pass without stale state or leaks.
- Two engine processes over Loopback/GNS replicate Transform plus at least one game component and a `Dormant` component.
- Listen host and client window both render the same replicated world and receive updates over the real session path.
- No O(entities × clients) full-world scan in the steady-state snapshot path.

### BF_ENet/GNS

- Real GNS library loads, initializes, connects, sends reliable and unreliable messages, reports status/ping, and shuts down cleanly.
- Multiple connections/listen sockets work under one process-owned GNS runtime.
- Direct connect with hostname resolves and connects.
- Protocol/schema mismatch is rejected during admission.
- Server metadata query works for LAN and direct server browser results.
- Client/server packaging includes the native library and fails with a clear message when absent.

### Editor

- `HEADLESS` launches a dedicated server process and shows logs in the terminal.
- `LOCAL` launches a listen-server window; one or more client windows connect and receive replicated state.
- Stopping play stops all spawned processes.
- Simulated loss/lag can be enabled for local testing.

---

## 8. Progress

### Completed

- Phase 0 - Contracts and guardrails
  - Canonical `Replication` component and session-mode contract live in Core.
  - Stable network component IDs, registry validation, collision detection and
    order-independent schema hash are implemented.
  - BF_ENet README documents the GNS-native production direction.
  - BF_REP registers scheduler systems only for networked session modes; covered
    by a mode-gating test.
- Phase 1 - Core/SDK and ECS foundation
  - BF_ECS builtins include `Replication`; dead local schema types are removed.
  - Core `Replication_Service_ABI` and `engine_replication_*` SDK wrappers are
    defined.
  - `Session_Config` parses project settings, environment variables and CLI
    arguments; `Engine_State` carries the resolved config.
  - ECS SDK component mutations touch revisions and record lifecycle events for
    spawn, destroy, component add and component remove.
- Phase 2 - BF_REP core service
  - BF_REP binds the canonical `Replication` builtin table and removed its
    local `Rep_Component` table/declaration code; `Component_Identity.odin` maps
    stable `Network_Component_ID`s to local ECS component ids with collision
    detection and schema hashing.
  - Server entities get stable `Network_Entity_ID`s via `Entity_Registry.odin`;
    chunk records, `Rep_Packet` records and client mappings use network ids, not
    ECS handles/ids.
  - Chunk snapshots/deltas are the single entity-state path: explicit lifecycle
    records (spawn/despawn/component add/remove/owner change), selection
    reconciliation, stale component/entity cleanup, transactional stream
    validation, snapshot capture-failure recovery and automatic client resync.
  - `Rep_Server`/`Rep_Packet` is restricted to reliable control/prediction;
    handshake admission with protocol/schema validation rejects mismatched
    clients, and `rep_quantize_field` stores raw fallback bits out-of-band with
    sign preserved. Entity-wide revision keys now record dirty state.
  - Explicit Dedicated/Listen/Client session startup is wired through the Core
    `Replication_Service_ABI` (`BF_REP.Service`) and the engine bootstrap rather
    than autostart in the tick callback. Tests cover canonical selection, stable
    ids across differing local registration order, lifecycle/ownership/despawn,
    snapshot failure/resync, handshake rejection and the existing transport,
    prediction, terrain and hardening suites (BF_REP 55 tests, BF_ECS 17 tests).
- Phase 3 - BF_ENet/GNS transport
  - GNS bindings now match the C ABI (callback pointer, Init error buffer,
    Kill, struct layouts/enums) and dynamically load the optional production
    symbols for connection info/user-data, realtime ping/status, poll group
    cleanup, P2P/IP listen/connect and global/connection config. A single
    process-owned `GNS_Runtime` loads/initializes GNS once, routes status
    callbacks by connection/listen handle, supports multiple transports/listen
    sockets, and cleanly kills/unloads on last release; module availability
    probes the real library and exposes global config helpers.
  - `.GNS` is now a native message backend instead of the hybrid BF_ENet
    datagram protocol: GNS owns lifecycle, reliability/ordering and encryption,
    BF_ENet maps channels to GNS send flags with a sequenced envelope, adds
    queue caps/backpressure, batched message polling with owned receive arenas,
    connection info/ping/user-data queries and simulated loss/lag/reorder/dup
    mapping. A missing library fails with a clear error instead of silently
    breaking module load.
  - Added application admission (protocol/game/schema/password/validator/cap
    checks with explicit reject reasons) and a server metadata query/control
    path separate from replication state, including metadata codec, validation
    and per-connection rate limiting. Query responses use a dedicated queue so
    existing BF_REP event switches are untouched.
  - Added direct endpoint parsing and IPv4/IPv6 DNS resolution, UDP LAN
    discovery with deduplicated/expiring entries, and a direct/LAN/relay server
    browser data provider. Loopback keeps the deterministic custom protocol and
    gains persistent simulated-network scheduling plus head-indexed event
    queues (no `ordered_remove(0)` hot paths).
  - Build packaging copies the platform GNS library from `BF_GNS_LIBRARY`, the
    BF_ENet `native/` directory or module directory next to the engine binary;
    README documents production vs loopback backends and packaging.
  - BF_ENet now has 19 tests covering endpoints/DNS, simulation, admission
    accept/reject reasons, query metadata/rate limits, connection info/user
    data, LAN discovery UDP roundtrip, server browser dedupe/expiry, missing-GNS
    errors and a real-GNS integration test gated on library availability;
    BF_REP 55 tests, Core 23 tests and the headless project check pass.
- Phase 4 - Editor play modes / multi-window
  - `Play_Mode` now drives detached launches: Single External runs one
    direct-connect client, Local Host builds/runs a listen server plus the
    configured client windows, and Headless builds/runs the HEADLESS profile;
    PIE stays disabled until in-editor session rendering exists, and the
    toolbar enables the implemented modes.
  - Editor Settings carries persisted `[play]` host, port, local client count
    and sim loss/lag/reorder fields with validation. Spawns pass `--listen`,
    `--headless`, `--connect`, `--port`, `--map`, simulation flags and
    `BF_MAP_PATH`; a busy server port falls back to the next free port.
  - The launcher tracks all child processes as one group, tags stdout/stderr
    per child in the terminal, reports start failures and exit codes, and Stop
    kills the build/server/client group so Play can restart without relaunching
    the editor. BF_REP forwards session simulation settings into BF_ENet
    transport settings.
  - Added BF_Editor play launcher tests (server/client args, profile executable
    names, simulation validation); BF_Editor now runs in `rune test`. A live
    two-window LOCAL smoke run remains a manual check with GNS present.
- Phase 5 - Gameplay networking features and performance
  - Core replication ABI v2 adds explicit contracts and SDK wrappers for RPC
    send/dispatch, RepNotify, prediction/input, lag compensation settings and
    traces, and terrain server/client backends. BF_REP wire version 5 adds an
    `RPC` kind and routes RPCs both directions; prediction packets travel by
    stable network entity id; client component apply/remove and stale cleanup
    invoke RepNotify; `Session.odin` adapts the ABI onto the existing
    prediction, lag, RPC and terrain implementations. `tests_phase5.odin`
    covers wire RPC codec validation, bidirectional session RPC routing,
    RepNotify on component apply, end-to-end service ABI hooks and a 64-client
    snapshot budget soak (BF_REP 60 tests, Core 23 tests).
  - BF_ENet server browser provider gained allocation-free filtering (query,
    map, source, hide full/password), sorting (name, players, ping, source,
    recency) and direct endpoint upsert; BF_ENet tests cover these (20 tests).
  - BF_Editor adds a Project → Server Browser modal over the BF_ENet provider:
    filter/source/sort controls, hide-full/password toggles, LAN probe/refresh,
    direct `host:port` add, row selection and Connect (configures Single
    External `--connect` play and launches the client). BF_Editor now depends on
    BF_ENet; editor tests pass (4 tests).
  - In-editor PIE is now implemented with an isolated simulation world and local
    client view. Core `Engine.Runtime` exposes between-frame dynamic scheduler
    add/remove/rebuild plus PIE request/state/error; the engine applies requests
    after scheduler wait, includes `.Game` systems while PIE is active, includes
    dynamic systems in the DAG build, and BF_DAG rebinds external waiters by
    system name when rebuilding. BF_REP dynamically registers/removes
    `BF_REP.SessionTick` for in-process sessions and `Session_Config.local_only`
    runs a listen session without opening a transport socket. The editor PIE
    menu entry is enabled; Play/Stop drive the in-process session, status and
    errors stream to the terminal, and tests cover the PIE scheduler predicate,
    runtime dynamic systems and PIE session configuration (Engine 4 tests,
    BF_Editor 5 tests). Separately, the viewport renders a local client-view
    world; in-process multi-window swapchains remain deferred.
  - PIE world isolation and local-view rendering:
    - Core appended world/session services to the ECS, replication and renderer
      ABIs: `active_world`/`set_active_world`/`clone_world`/`destroy_world`,
      `session_world`/`local_world`, and renderer `set_world`/`active_world`,
      with matching `engine_*` SDK wrappers.
    - BF_ECS `world_clone` deep-copies a scene (builtins, parent remap, chunk
      metadata/membership and authored data) into a fresh world; `world_create`
      no longer retains the input `settings.chunk_index` override pointer.
    - BF_REP clones the active editor world for local-only PIE sessions, switches
      the active ECS world to the clone, marks chunks replicated, auto-selects
      `transform` (Dormant) and `render_model` (Static) per entity, allocates a
      covering local-client interest radius, and restores/destroys the clone on
      stop. Added a built-in `render_model` replication codec.
    - BF_GPU switches renderer extraction onto the local client view world while
      PIE runs, clears world-local GPU scene mirrors/caches and invalidates the
      extraction plan cache; BF_REP client chunk membership marks replicated
      chunks loaded/active/visible so extraction sees client entities.
    - BF_Editor routes camera updates to a per-PIE camera entity in the rendered
      local view world and restores the editor camera on stop.
    - Tests cover world cloning (BF_ECS), GPU world-switch reset and extraction
      cache invalidation (BF_GPU), and local-only session isolation/restoration
      (BF_REP). Current validation: BF_ECS 22, BF_GPU 194, Core 23, Engine 4,
      BF_Editor 5, BF_REP 61.
    - Fixed the pre-existing `chunk_lifecycle_selection_ownership_and_despawn`
      failure: clearing an entity's chunk membership on despawn still bumps the
      chunk content version but no longer bumps the chunk epoch, so the
      explicit despawn lifecycle record is emitted as a delta instead of being
      discarded by a full baseline resync. Migration still bumps both chunks'
      epochs. BF_REP is now 61/61 and BF_ECS is 22/22 (single-threaded).
  - Service metrics and replay hooks are exposed through Core replication ABI v3:
    - `Replication_Service_Metrics` and `engine_replication_metrics` report
      gather/interest/snapshot/delta/update timing, record/message/byte counters,
      peak client bytes and per-client wire bytes per second.
    - `engine_replication_replay_*` wrappers clear, record ticks/inputs/terrain,
      export/import the deterministic replay log, play it through a Core-neutral
      callback and query the event count. BF_REP records session ticks and
      accepted terrain commands while replay is active.
  - Chunk server performance controls now include `max_records_per_client`
    (per-client per-update record cap) and descending `Replication_Entry.priority`
    ordering for snapshots, selection reconciliation, dirty pending keys and
    continuous entries. Metrics track interest-update time in the network server,
    snapshot/delta build time, total update time and per-client send rate.
  - Added a 250-client snapshot-budget soak and a record-cap/priority-ordering
    test; BF_REP is now 63/63 and Core is 23/23 (single-threaded).
  - Remaining contract and interest-path gaps closed: BF_REP registers
    role-specific systems (`BF_REP.ServerTick` for dedicated/listen,
    `BF_REP.ClientTick` for clients, none for offline) including dynamic
    in-process session registration, and the interest manager queries only
    chunk cells overlapping each client sphere with pre-sized per-client
    current/previous membership maps instead of linear scans. Added role-name
    and negative-coordinate/membership regression coverage; BF_REP is now
    64/64 (single-threaded).
  - Interest-driven subscriptions and listen-host local view completed:
    - `engine_replication_set_interest` in a Client session stores and sends
      the local interest sphere (with periodic resend for loss/handshake) over
      BF_ENet; server interest add/remove events auto-subscribe and release
      chunk subscriptions, and `engine_replication_request_chunk` now works in
      client mode. On a listen host client id `0` targets the local client.
    - Dropped interest now queues a reliable `Chunk_Released` chunk message
      (wire protocol version 2) so clients destroy stale chunk entities;
      explicit client chunk releases also destroy local entities immediately.
      Client resync/connection state and pending release notifications survive
      byte-budget backpressure until delivered.
    - Listen hosts configure local client interest for every LOCAL session,
      advance the local chunk client clock before applying messages, and swap
      the renderer onto the local client view world on start and back on stop
      (normal detached LOCAL and PIE). The local view receives replicated
      entities through the same chunk snapshot/delta apply path.
    - Added a net-session test for interest-only auto-subscription and stale
      entity cleanup after interest loss, and extended the PIE/local session
      test to cover renderer world switching and local view replication. BF_REP
      is now 65/65 (single-threaded).
  - Explicit UDP local transport fallback and real-socket replication coverage:
    - Added `Net_Backend_Kind.UDP` and `BF_ENet/UDP_Backend.odin`, carrying the
      existing non-GNS custom BF_ENet protocol (X25519 handshake, XChaCha20-Poly1305,
      channels, reliability, MTU fragmentation) over real OS UDP sockets with
      loss/lag/jitter/reorder/duplicate simulation, connection info and user data.
      `gns_library_available` now also honors `BF_GNS_LIBRARY`.
    - BF_REP server and client session startup prefer `.GNS` when the native
      library is available and otherwise fall back to `.UDP`, so detached
      LOCAL/headless/client processes can connect without the optional library.
    - Added BF_ENet real-socket handshake/messaging/simulation coverage and a
      BF_REP real-socket session test for Transform + Dormant component deltas
      and stale entity release on interest loss. BF_ENet is now 21/21 and
      BF_REP 67/67 (single-threaded).
  - Replication servers now wire into the BF_ENet admission, query and LAN
    discovery surfaces:
    - Listen/dedicated sessions configure transport admission with protocol,
      schema hash, game version and the configured password; client sessions
      use the matching policy so protocol/schema/password mismatches are
      rejected before gameplay connectivity.
    - Servers publish query metadata (server name, map, version, schema,
      current/max players, password flag, port) and start a LAN discovery
      responder for non-local sessions. Metadata refreshes as remote or local
      clients join and leave, and `lan_discovery_server_set_metadata` keeps
      discovery responses current.
    - Added tests for matching/mismatched admission passwords, live query player
      counts, Session transport settings wiring, LAN discovery metadata updates
      and a real-GNS BF_REP session test gated on library availability. BF_REP
      is now 71/71 and BF_ENet 21/21 (single-threaded).

  - Follow-up: server browser widget and shared authoring session
    - Server browser moved out of BF_Editor: BF_ENet exposes
      `BF_ENet.ServerBrowser` (Core ABI in `server_browser.odin` + SDK
      `engine_server_browser_*` wrappers) with a reusable panel built over the
      Core UI widget facade, so games can host it without importing BF_ENet.
      BF_Editor dropped its server-browser modal and BF_ENet dependency;
      `net_parse_host_port` rejects host strings containing whitespace.
    - Shared Session: Core Level Authoring Service ABI v2 adds host/join/stop/
      sync/status; BF_Editor_Level implements in-memory `.blevel` encode/decode
      (atomic temp-file save retained) and chunked RPC snapshot sync over a
      BF_REP dedicated-server/client session (FNV-1a checksum, 48 KiB chunks,
      debounce, per-peer reassembly, deferred main-thread start/stop, echo
      suppression/relay, `BF_SHARED_SESSION_HOST`/`BF_SHARED_SESSION_JOIN`
      auto-start). The level service now publishes its ABI vtable.
    - BF_Editor adds Project -> Shared Session (bind host/port, join endpoint,
      Stop/Sync Now, status/summary/error) and routes it through the service
      registry without importing BF_Editor_Level. Core `Engine.Runtime` gained
      `defer_action`/`engine_runtime_defer`; BF_REP locks session state across
      ABI calls and ticks, and client startup now sets `.Client` before dynamic
      runtime-system registration (fixes missing `BF_REP.ClientTick` in
      offline/editor modules).
    - GNS: self-contained `BF_ENet/native/GameNetworkingSockets.dll` is
      deployed next to editor/debug/headless executables, including cached
      `rune build` runs. Validation: BF_ENet 22, BF_REP 71 (real GNS), BF_Editor
      19, BF_Editor_Level 212, Core 24, Engine 4 tests pass.
    - Two-process smoke test: two separate editor processes opened Ccdemo over
      loopback with the GNS DLL; host auto-hosted on 127.0.0.1:14602 and the
      joining process applied snapshot #1 (395,637 bytes, host sent #1).
    - Shared Session hosting now exposes a 📋 Copy Join button while hosting.
      Host resolves the advertised endpoint (concrete bind host, or the best
      non-loopback IPv4 interface when binding 0.0.0.0/::, falling back to
      127.0.0.1, with IPv6 bracketed), shows it in the hosting status and
      copies `host:port` to the clipboard for pasting into Join. BF_Editor
      tests cover endpoint formatting, wildcard detection, address selection
      and round-trip parsing (BF_Editor 23 tests).

### Next

- In-process multi-window swapchains are intentionally not planned; each
  window remains a separate process.
- Detached LOCAL play (listen server + client windows) still has the existing
  manual smoke note; it works with GNS or the `.UDP` fallback.
- Plan is complete for the implemented scope; remaining items are the manual
  detached-LOCAL smoke check and intentionally deferred in-process windows.
