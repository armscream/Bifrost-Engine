# BF_ENet v0.0.2 - Bifrost Networking Module

BF_ENet is the transport layer for Bifrost Engine. It sits behind Core's
networking service contract and provides the connection/channel/message facade
used by BF_REP replication sessions.

## Production backend: GNS-native

`GameNetworkingSockets` is the production backend. GNS owns connection
lifecycle, reliability/ordering, encryption/authentication and optional
P2P/relay; one process-owned `GNS_Runtime` loads the library once, performs
`GameNetworkingSockets_Init`/`Kill`, installs the global status callback and
routes callbacks to the owning transport by connection/listen handle. Multiple
listen sockets and connections can therefore coexist under one process runtime.

BF_ENet adds the application facade on top:

- maps `Reliable_Ordered` to GNS reliable sends and unreliable channels to
  `UnreliableNoDelay`, with a tiny channel/sequenced envelope so
  `Unreliable_Sequenced` drops stale messages;
- application admission state machine (protocol, game version, component
  schema hash, password, optional validator, server capacity) that gates the
  gameplay `Connected` event and rejects mismatches with explicit reasons;
- server metadata query/response control path separate from replication state,
  with validation and per-connection rate limiting;
- direct connect endpoint parsing (`host:port`, `[IPv6]:port`, bare IPv4/IPv6,
  hostname DNS resolution) and clear connection errors;
- connection info/ping/user-data queries, outbound queue caps/backpressure and
  batched poll/receive processing;
- simulated loss/lag/jitter/reorder/duplicate mapped to GNS fake-packet config
  or the loopback simulator.

The runtime loads the library dynamically from `BF_GNS_LIBRARY` or the
platform default name, and fails with a clear message when the `GNS` backend is
requested without it. The build system copies the library from
`BF_ENet/native/` (or `BF_GNS_LIBRARY`) next to the engine binary.

## Loopback / UDP / simulated backends

Loopback and UDP keep the explicit non-GNS custom BF_ENet wire protocol:
X25519 handshake, SHA-256 KDF, optional pre-shared key, XChaCha20-Poly1305
AEAD, replay protection, reliable ordered retransmission/acknowledgements,
unreliable sequenced/unsequenced channels and MTU-bounded
fragmentation/reassembly. Loopback is the in-memory deterministic test backend
with one-shot drop/corrupt/hold/duplicate hooks. UDP carries the same protocol
over real OS sockets for detached local/process play and tests when GNS is
unavailable, including the simulated loss/lag/jitter/reorder/duplicate
settings; it is not the production backend.

## LAN discovery and server browser

- UDP broadcast discovery (`Lan_Discovery_Server` / `Lan_Browser`) sends/receives
  server metadata, deduplicates responses by address+port and expires stale
  entries.
- `Server_Browser` stores direct query, LAN and relay results in one provider
  with deduplication and TTL expiry. `server_browser_build_rows` filters by
  text, map, source and full/password flags and sorts by name, players, ping,
  source or recency without per-row allocations; direct `host:port` endpoints
  can be added through `server_browser_add_direct_endpoint`.
- `BF_ENet.ServerBrowser` (`Server_Browser_Widget.odin`, Core ABI
  `Core/server_browser.odin`) is the reusable game-facing server browser
  widget built over the Core UI widget facade. Games call the Core SDK wrappers
  (`engine_server_browser_create_ui` / `step_ui` / `destroy_ui`) with a BF_UI
  context and parent widget and receive connect/close callbacks; it owns no
  editor dependencies.

## Layout

- `Types.odin`: settings, events, connection info/stats, backend interface and
  crypto/wire helpers.
- `GNS_Bindings.odin`: dynamically loaded GNS flat C API bindings.
- `GNS_Runtime.odin`: process-wide GNS runtime, lifecycle and callback routing.
- `GNS_Backend.odin`: native GNS message backend (channels, backpressure,
  polling batching, info/ping/user-data).
- `Loopback.odin`: in-memory datagram backend, fault hooks and simulation.
- `UDP_Backend.odin`: real-socket datagram backend over the custom protocol
  (local/dev fallback when GNS is unavailable, with simulation settings).
- `Transport.odin`: facade, connection lifecycle, admission/query framing,
  loopback handshake/channels/reliability.
- `Protocol.odin`: admission/query frame envelope and wire helpers.
- `Admission.odin`: admission handshake codec and validation.
- `Query.odin`: server metadata/query codec and settings.
- `Endpoint.odin`: direct endpoint parsing and DNS resolution.
- `Discovery.odin` / `Browser.odin`: LAN discovery and server browser provider.
- `Service.odin` / `BF_ENet.odin`: module entry point and service vtable.
- `tests_enet.odin` / `tests_transport.odin`: transport, simulation, admission,
  query, discovery/browser filtering/sorting/direct endpoints and optional
  real-GNS integration tests.

## Build / Test

```sh
odin test Engine/src/Modules/BF_ENet -define:ODIN_TEST_THREADS=1
odin check Engine/src/Modules/BF_ENet -no-entry-point
```

Real-GNS integration tests run when `GameNetworkingSockets` is available and
skip otherwise. Loopback tests need no native library.

## Dependencies

None (only Core for the module/service ABI; GNS is loaded dynamically at
runtime).
