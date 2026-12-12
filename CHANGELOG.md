# Ped Jump changelog

## 2.0.0

Added 41 DWX object interaction clips and the `/k9obj` and `/k9preview` commands. Airborne speed correction now uses measured horizontal displacement. See the [README](README.md) for controls and limitations.

## 1.9.0

Added camera-relative takeoff, a short crouch and speed-sensitive landings. Holding a direction sets a minimum launch speed of 3.9 m/s. Jumping from rest without directional input produces a vertical jump.

## 1.8.1

Set jump height to 0.78–1.16 m. Capture both horizontal velocity components when the jump key is pressed and remove the extra forward boost.

## 1.8.0

Added the first DWX Motion pack with `k9_jump`, `k9_drop` and `k9_platform` in `stream/dwx_k9_motion.ycd`. Sprint jumps use the standard jump timing.

## 1.7.3

Shift jumps start without waiting for animations to load. Dogs retain faster run-ups and have swimming support and fall protection.

## Earlier versions

[1.7.3](https://github.com/dzoudyy1/ped_jump/commit/efc28a6f2d73846c2d997326379d15a323605c43) · [1.8.0](https://github.com/dzoudyy1/ped_jump/commit/cf4f10ef156d2eabeedf3149df76ba2a5cc32e18) · [1.8.1](https://github.com/dzoudyy1/ped_jump/commit/593279f2aa9cf134ab5246be25fa59e9f86c4d5b) · [1.9.0](https://github.com/dzoudyy1/ped_jump/commit/64d80ac7f095fd8fd197646793b10a39ec0e2e9a)
