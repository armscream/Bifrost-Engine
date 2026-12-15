# BF_ENet v0.0.1 - Bifrost Networking Module

BF_ENet is the transport layer for Bifrost Engine. It sits behind a small raw
datagram backend interface and provides the connection/handshake/channel layer
used by BF_REP replication sessions.

## Features

- Two-way X25519 handshake with SHA-256 KDF, optional pre-shared key
  authentication and per-packet XChaCha20-Poly1305 AEAD encryption.
- Replay protection, handshake retries/timeouts, heartbeats, connection
  limits and connection timeouts.
- Channels: `Reliable_Ordered` (cumulative + 32-bit bitmap acks, retransmit),
  `Unreliable_Sequenced` (stale drop, used for chunk deltas) and
  `Unreliable_Unsequenced`.
- MTU-bounded fragmentation and reassembly for every channel; oversize
  messages are rejected before queueing.
- Backends:
  - `Loopback`: deterministic in-memory datagram network with drop, corrupt,
    hold and duplicate fault injection for tests and LOCAL sessions.
  - `GNS`: dynamically loaded GameNetworkingSockets flat C API
    (`GameNetworkingSockets.dll` / `libGameNetworkingSockets.so` /
    `libGameNetworkingSockets.dylib`). BF_ENet handles encryption itself, so
    GNS runs with `Unencrypted=1`; a missing library fails transport init
    cleanly instead of breaking module load.
- Registers `BF_ENet.Service` through Core's component registration API.

## Layout

- `Types.odin`: settings, connection/channel/event types, raw backend
  interface, wire header/framing and crypto helpers.
- `Loopback.odin`: in-memory backend and fault controls.
- `GNS_Bindings.odin` / `GNS_Backend.odin`: dynamic GNS loader and raw
  datagram adapter. GNS's global status callback allows one GNS transport per
  process; LOCAL uses the loopback path for its host client.
- `Transport.odin`: handshake, channels, reliability, fragmentation,
  reassembly, limits and timeouts.
- `Service.odin` / `BF_ENet.odin`: module entry point and service vtable.
- `tests_enet.odin`: handshake/close, loss/duplicate recovery, channel
  semantics, fragmentation/limits, encryption/tamper, PSK mismatch,
  handshake timeout/retry, connection limit and timeout tests.

## Build / Test

```sh
odin test Engine/src/Modules/BF_ENet -define:ODIN_TEST_THREADS=1
odin check Engine/src/Modules/BF_ENet -no-entry-point
```

## Dependencies

None (only Core for the module/service ABI).
