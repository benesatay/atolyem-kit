# AtolyemKit

A Swift package for 3D printing workflows: a local print archive (3MF validation, versioning, machine state), a
model catalog, filament records and rules, and a client for the Bambu Lab A1 printer (MQTT and FTPS over TLS with
certificate pinning). It has no third-party dependencies and uses only Apple frameworks. macOS 14+, iOS 17+.

```sh
swift test
```

Tests use temporary folders and a loopback TLS server; they never connect to a real printer. The design notes
and business rules under `docs/` are written in Turkish.

This project is not affiliated with, endorsed by or sponsored by Bambu Lab.
