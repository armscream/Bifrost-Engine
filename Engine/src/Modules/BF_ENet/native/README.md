# BF_ENet native GNS runtime

Place the GameNetworkingSockets shared library here so the build system can
copy it next to the engine binary:

- Windows: `GameNetworkingSockets.dll`
- Linux: `libGameNetworkingSockets.so`
- macOS: `libGameNetworkingSockets.dylib`

Alternatively set `BF_GNS_LIBRARY` to an absolute/relative path before building
or running. `BF_ENet` loads the library dynamically and reports a clear error
when the `GNS` backend is requested without it; Loopback tests do not need it.
