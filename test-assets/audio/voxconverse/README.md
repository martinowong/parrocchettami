# VoxConverse fixtures

These fixtures come from the CC BY 4.0 licensed
[`ggfox00000/dia-voxconverse-test`](https://huggingface.co/datasets/ggfox00000/dia-voxconverse-test)
dataset. They were downloaded on 2026-08-09.

- `euqef`: one reference speaker; guards the helper's exact-count behavior.
- `fuzfh`: three reference speakers; tests the app's known-count path.
- `msbyq`: four reference speakers; tests the app's known-count path.

The `.speakers` sidecars intentionally constrain every regression fixture.
Threshold sweeps from 0.70 through 0.93 under-counted the crowded recordings in
automatic mode, so Auto remains benchmark-only while the app requires a known
count.

SHA-256:

- `euqef.wav`: `94112489bdd818bc78361ab0dc3107cbbd63a13e804a7e31d3ed57cf6c25b4f2`
- `euqef.rttm`: `7ed318b4ceb58d245fb31965bf2f30df1bb530a550cd2631cb47ad2699ca7a6b`
- `fuzfh.wav`: `c7fa9ac2a44d78b9f1d797b63e87b83b84ca9691c9516563ae3e0e737d27dbcd`
- `fuzfh.rttm`: `eee921cf6480ae486f5a92c9bd79ec05d7a7f213879ed6f63fddf7a58c5fa2b3`
- `msbyq.wav`: `797019d573934a8a29c6fdb9cd707b4f10f8da781759f2e5d0542ef5729b365d`
- `msbyq.rttm`: `63b26d71bbbfb4f1f7805b1e540665897714e378a13829bc31827ff9e4c60131`
