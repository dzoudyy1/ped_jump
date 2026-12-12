# Ped Jump changelog

## 2.0.3

Recover lost vertical motion when the dog stays grounded after takeoff. Check overhead clearance and limit vertical corrections to ascent. Run `k9test` in F8 to report target height, measured peak, assisted frames and clearance. Set `Config.DogJump.RecoverLift = false` to disable the correction.

## 2.0.2

Raised standing, sprint and seated dog jump targets to 0.72 m, 1.04 m and 0.62 m. Compensate for lost upward velocity during ascent. Keep the existing horizontal correction and faster descent.

## 2.0.1

Added `/k9sitjump` for stationary DWX dogs. Lowered flat dog jumps to 0.55 m at rest and 0.85 m at full sprint. After the apex, gravity increases to 1.65 times normal during powered dog jumps. Horizontal speed correction remains active until contact.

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

[1.7.3](https://github.com/dzoudyy1/ped_jump/commit/efc28a6f2d73846c2d997326379d15a323605c43) · [1.8.0](https://github.com/dzoudyy1/ped_jump/commit/cf4f10ef156d2eabeedf3149df76ba2a5cc32e18) · [1.8.1](https://github.com/dzoudyy1/ped_jump/commit/593279f2aa9cf134ab5246be25fa59e9f86c4d5b) · [1.9.0](https://github.com/dzoudyy1/ped_jump/commit/64d80ac7f095fd8fd197646793b10a39ec0e2e9a) · [2.0.0](https://github.com/dzoudyy1/ped_jump/commit/28c3458849fb8401e33c8e481ad12d58755d73d7)
