# arm-variant fixtures

Expected output of `scripts/arm-variant.py <fixture>`:

| Fixture | Expected | Why |
|---|---|---|
| `cpuinfo-kirin710.txt` | `baseline` | Cortex-A73/A53, ARMv8.0: no `atomics` (LSE) in Features. Representative feature set — replace with a real Honor 8X capture when available. |
| `cpuinfo-lse.txt` | `lse` | Features includes `atomics` + `asimd` (ARMv8.1+ class). Representative, not a capture from a named device. |
| `cpuinfo-mixed-lse.txt` | `baseline` | Mixed clusters: first Features line has `atomics`, second does not. Thread migration makes an LSE artifact unsafe; every Features line must advertise it. |
| (empty / missing file / garbled) | `baseline` | Fails closed by design. |

See `docs/LSE-ARMV82-AUDIT.md`. The classifier is not wired into
the build or app; a variant artifact does not exist yet.
