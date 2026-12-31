<p align="center">
  <img src="../../assets/Bifrost_Engine_Emblem.png" alt="Bifrost Engine emblem" width="180">
</p>

# BF_ENet

[![CI](https://github.com/armscream/Ymir-Engine/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/armscream/Ymir-Engine/actions/workflows/ci.yml)
[![Version](https://img.shields.io/badge/BF__ENet-v0.0.2-informational)](BF_ENet.toml)
[![Language](https://img.shields.io/badge/language-Odin-blue)](https://odin-lang.org/)
[![Networking](https://img.shields.io/badge/networking-GameNetworkingSockets-brightgreen)](https://github.com/ValveSoftware/GameNetworkingSockets)
[![License](https://img.shields.io/badge/license-CEL%20%7C%20OCGL-orange)](../../../../LICENSE)
[![Status](https://img.shields.io/badge/status-work%20in%20progress-yellow)](../../../../README.md)

`BF_ENet` is Bifrost Engine’s networking transport module: a connection, channel, and message facade with a GameNetworkingSockets production backend, admission and query control, LAN discovery, a server-browser provider, and deterministic loopback/UDP backends.

It sits behind Core’s networking service contracts and provides the connection/channel/message layer used by `BF_REP` replication sessions. Every backend implements the same raw event interface in `Types.odin`; `Transport.odin` builds connection lifecycle, channel semantics, application admission/query frames, and owned event delivery above it. Time is supplied explicitly to `net_transport_update`, so tests and the game loop control cadence deterministically.

> `BF_ENet` is under active development. Wire framing, admission/query control versions, backend behavior, and module ABI details may change between releases.

## Design principles

- **GNS is the production backend.** GameNetworkingSockets owns connection lifecycle, reliability/ordering, encryption/authentication, and optional P2P/relay; `BF_ENet` adds the application facade and control frames.
- **Loopback is the deterministic testbed.** The in-memory backend preserves the same framing and fault boundary without sockets so channels, retransmission, sequencing, and encryption are exercised in tests.
- **UDP is an explicit non-GNS fallback.** It carries the custom BF_ENet protocol over real OS sockets for detached local/process play and tests when GNS is unavailable; it is not the production backend.
- **Admission gates gameplay.** Protocol, game version, schema hash, password, and optional validators are checked before a gameplay `Connected` event is emitted.
- **Queries are a control path.** Server metadata requests/responses use the frame envelope and rate limiting, separate from replication state.
- **Time is explicit.** `net_transport_update(transport, now_ms)` drives all timers and backend polling; no hidden threading.
- **Ownership is explicit at the boundary.** Event payloads are caller-owned and freed with `net_event_destroy`; the GNS runtime is process-owned and reference-counted.

## Architecture

### Transport data flow

```text
Gameplay / BF_REP
      │  connections, channels, messages
      ▼
BF_ENet.Net_Transport                         Transport.odin
      │  listen / connect / send / update / poll_event
      │  admission + query control frames      Protocol.odin
      ├── GNS_Runtime → GNS_Backend           production (GameNetworkingSockets)
      ├── UDP_Backend                         explicit fallback over OS UDP sockets
      └── Loopback                            in-memory deterministic backend
      │
      ▼
Net_Event (Connected / Disconnected / Message)
Net_Query_Response_Event (server metadata query responses)
```

`Net_Transport` validates settings, owns connections and events, and dispatches to the selected `Net_Backend_Interface`. Native backends receive messages with channel semantics already encoded; the loopback and UDP backends exchange raw datagrams while `Transport.odin` runs the custom handshake, encryption, reliability, sequencing, and fragmentation protocol.

| Backend | Role | Protocol ownership | Fault simulation |
| --- | --- | --- | --- |
| `GNS` | Production | GNS owns lifecycle, reliability/ordering, encryption/authentication, optional P2P/relay | Loss, lag, reorder, and duplicate mapped to GNS fake-packet configuration where available |
| `UDP` | Non-GNS fallback | Custom BF_ENet protocol over real UDP sockets | Loss, lag, jitter, reorder, and duplicate scheduler |
| `Loopback` | Deterministic tests/dev | Same custom protocol over in-memory datagrams | Same scheduler plus one-shot drop/corrupt/hold/duplicate hooks |

### Subsystem map

| Area | Primary files |
| --- | --- |
| Module entry and service registration | `BF_ENet.odin`, `Service.odin` |
| Types, settings, wire and crypto helpers | `Types.odin`, `Protocol.odin` |
| Transport facade and custom protocol | `Transport.odin` |
| GNS runtime, bindings, and backend | `GNS_Runtime.odin`, `GNS_Bindings.odin`, `GNS_Backend.odin`, `native/README.md` |
| Loopback and UDP backends | `Loopback.odin`, `UDP_Backend.odin` |
| Admission, queries, and endpoints | `Admission.odin`, `Query.odin`, `Endpoint.odin` |
| Discovery and server browser | `Discovery.odin`, `Browser.odin`, `Server_Browser_Widget.odin` |
| Tests | `tests_enet.odin`, `tests_transport.odin`, `tests_server_browser_widget.odin` |

## Capabilities

### Transport facade and channels

- `Net_Transport` supports `net_transport_init`, `listen`, `connect`, `send`, `close`, `update`, `poll_event`, `poll_query_response`, connection counts, `net_transport_connection_info`, `net_transport_set_connection_user_data`, and `net_transport_stats`.
- Channels are `Reliable_Ordered`, `Unreliable_Sequenced`, and `Unreliable_Unsequenced`.
- Defaults in `NET_TRANSPORT_DEFAULT_SETTINGS`: 1200-byte MTU, 512 KiB maximum message size, 75 ms retransmit, 15 s connection timeout, 1 s heartbeat, and 2 s reassembly timeout; outbound queue caps default to 1024 messages / 4 MiB.
- Errors are reported through `Net_Error` and `net_transport_last_error`; disconnect reasons enumerate local/remote close, handshake failures, protocol/schema/password mismatches, server-full, timeout, malformed packets, and admission timeout.
- Update is caller-driven and deterministic; message events own their payload until `net_event_destroy`.

### GNS production backend

- One process-owned `GNS_Runtime` dynamically loads the shared library, performs `GameNetworkingSockets_Init`/`Kill` once, and routes the global status callback to the owning transport by connection or listen handle. Multiple listen sockets and connections coexist under it.
- The library is resolved from `BF_GNS_LIBRARY` or the platform default name (`GameNetworkingSockets.dll`, `.so`, `.dylib`); `gns_library_available` probes loadability without initialization, and the `BF_ENet.Service` exposes backend availability.
- `Reliable_Ordered` maps to reliable GNS sends; unreliable channels map to `UnreliableNoDelay` with a channel/sequenced envelope so `Unreliable_Sequenced` drops stale messages.
- Poll groups receive batched messages; connection status is queued through fixed storage and processed during update, with deferred close cleanup.
- Outbound sends queue under backpressure and respect `max_queued_messages` / `max_queued_bytes`; queue or GNS capacity rejection returns `.Backpressure` instead of blocking.
- Connection info/ping/user-data queries and simulated loss/lag/reorder/duplicate mapping use GNS configuration values, with per-connection settings where those API bindings are available.

### Loopback and UDP backends

- The custom BF_ENet wire protocol uses an X25519 handshake, SHA-256 KDF (mixing an optional pre-shared key), XChaCha20-Poly1305 AEAD with sequence nonces and replay protection, reliable-ordered acknowledgements/retransmission, unreliable sequencing, and MTU-bounded fragmentation/reassembly.
- `Loopback_Network` provides in-memory datagram links with one-shot `drop`, `corrupt`, `hold`, and `duplicate` hooks plus deterministic simulated loss/lag/jitter/reorder/duplicate.
- `UDP_Backend.odin` carries the same custom protocol over real UDP sockets, binds/listens/connects, tracks peers by endpoint key, and applies the same simulated fault scheduler. It is the fallback path when GNS is unavailable.
- Both custom-protocol backends enforce handshake/retransmit/timeouts, connection limits, message-size limits, and reassembly timeouts in `Transport.odin`.

### Admission, queries, and endpoints

- `Net_Admission_Settings` enables an application handshake after transport connection: server validates protocol version, optional game version, component schema hash, optional password (constant-time comparison), and an optional custom validator. Rejections carry explicit `Net_Disconnect_Reason` values, and gameplay `Connected` is emitted only after admission; admission timeouts are enforced on tick.
- `Protocol.odin` defines the `BFF1` control frame envelope (`Data`, `Admission_Hello`, `Admission_Accept`, `Admission_Reject`, `Query_Request`, `Query_Response`) used only when admission or query framing is enabled.
- `Query.odin` encodes `Net_Server_Metadata` (name, map key, game version, rules, protocol version, schema hash, player/max counts, password flag, port). `net_transport_send_server_query` and `net_transport_poll_query_response` expose the control path; `net_transport_set_server_metadata` updates query responses; per-connection query rate limiting is enforced.
- `Endpoint.odin` parses `host:port`, `[IPv6]:port`, bare IPv4/IPv6, and hostnames, then resolves hosts to numeric endpoints (IPv4 preferred, then IPv6) with clear `Net_Error` results.

### LAN discovery and server browser

- `Lan_Discovery_Server` answers UDP broadcast probes on port 14545 with the shared server metadata payload and enforces a per-second response cap; `Lan_Browser` broadcasts periodic probes (1 s interval, falling back to loopback if broadcast fails), deduplicates by host+game port, and expires entries after the TTL (10 s default).
- `Server_Browser` stores Direct, LAN, and Relay results in one provider with address/port deduplication and TTL expiry. `server_browser_build_rows` filters by query text, map, source, full, and password flags and sorts by name, players, ping, source, or recency into a caller-owned row list whose rows point into browser entries.
- Direct endpoints are added and parsed through `server_browser_add_direct_endpoint`; query responses and LAN results are ingested with `server_browser_apply_query_response` and `server_browser_apply_lan`.
- `Server_Browser_Widget.odin` registers the `BF_ENet.ServerBrowser` service over the Core UI widget facade (no CalcUI or `BF_UI` import). Games use Core SDK wrappers (`engine_server_browser_create_ui`, `step_ui`, `destroy_ui`, `refresh`, `add_direct`, `selected_endpoint`) with `Server_Browser_UI_Config` connect/close callbacks; it manages LAN probing, filtering/sorting, direct address entry, and endpoint selection.
- `BF_ENet.Service` exposes protocol version and backend availability; `BF_ENet.ServerBrowser` exposes the widget contract.

### Tests

- `tests_enet.odin` covers handshake replication, reliable loss/duplicate recovery, unreliable sequencing, MTU fragmentation/reassembly, payload encryption/tamper rejection, PSK mismatch, handshake retry/timeout, connection limits, connection timeout, and GNS loader failure.
- `tests_transport.odin` covers endpoint parsing/resolution, deterministic simulated network faults, admission accept/reject, server query metadata and rate limits, connection info/user data, LAN discovery, browser dedupe/filter/sort/direct endpoints, UDP handshake/messaging/simulation, GNS runtime errors, and optional real-GNS integration when the library is present.
- `tests_server_browser_widget.odin` covers endpoint picking from a row or direct input.
- Loopback suites need no native library; GNS integration tests skip when the library is unavailable.

## Configuration and build

`BF_ENet` is built and loaded through the Rune build system from `Project`. The project config enables the module and sets shared network defaults:

```toml
network_settings = { default_mode = "Offline", port = 14544, max_players = 64, server_name = "" }

[[modules]]
name = "BF_ENet"
enabled = true
version = { major = 0, minor = 0, patch = 1 }
```

The module descriptor is `BF_ENet.toml` (version `0.0.2`, `dependency_count = 0`; the checked-in project pin currently lists `0.0.1`). `BF_ENet` depends only on Core for the module/service ABI; GNS is loaded dynamically at runtime. The build system copies the GNS shared library from `BF_ENet/native/`, the module directory, or `BF_GNS_LIBRARY` next to the engine binary.

Build and test:

```sh
cd Project
./rune test
./rune run EDITOR    # editor runtime
./rune run DEBUG     # debug runtime
./rune run HEADLESS  # headless profile (no renderer)
```

Run the module suites directly:

```sh
odin test Engine/src/Modules/BF_ENet -define:ODIN_TEST_THREADS=1
odin check Engine/src/Modules/BF_ENet -no-entry-point
```

## Planned features

**Now**

- Harden the GNS backend: status/callback edge cases, reconnect/backpressure behavior, and per-connection fault configuration where GNS bindings support it.
- Expand automated coverage for UDP, discovery, browser filtering/sorting, and widget endpoint selection.

**Next**

- Feed live direct-query and relay results into the unified server browser provider and widget refresh flow.
- Expose richer server metadata/rules updates and live player counts to browser and LAN responses.

**Then**

- Surface GNS P2P/relay options and diagnostics through configuration while keeping host/port connections as the default path.
- Add IPv6/multi-interface LAN discovery behavior beyond IPv4 broadcast.

**Later**

- Optional connection quality/bandwidth reporting hooks for diagnostics and tuning; keep GNS as the single production backend.

## Related documents

| Document | Description |
| --- | --- |
| [`../../../../README.md`](../../../../README.md) | Engine architecture, module list, build/test flow, and roadmap |
| [`../BF_REP/README.md`](../BF_REP/README.md) | Replication module built on the `BF_ENet` transport |
| [`../../Core/networking.odin`](../../Core/networking.odin) | Core session configuration, service contract, and SDK wrappers |
| [`../../Core/server_browser.odin`](../../Core/server_browser.odin) | Core server-browser service ABI and SDK wrappers |
| [`native/README.md`](native/README.md) | GNS shared-library placement and `BF_GNS_LIBRARY` |
| [`../BF_UI/README.md`](../BF_UI/README.md) | UI subsystem for the widget facade used by the server browser |
| [`../../../../Project/config/project.toml`](../../../../Project/config/project.toml) | Project module picks and network settings |

## License

`BF_ENet` inherits Bifrost Engine’s license selection agreement. See the root [`LICENSE`](../../../../LICENSE) for the **Commercial Engine License (CEL)** and **Open Community Game License (OCGL)** options, with full texts under [`LICENSES/`](../../../../LICENSES).
