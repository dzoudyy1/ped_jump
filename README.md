# Ped Jump 1.8.1 · FiveM K9

Standalone client-side Lua resource for FiveM. Playable dogs can jump from a standstill or a run, clear low obstacles and swim at the surface. Other peds try native jumping or climbing first.

Set jump height to 0.78–1.16 m. Capture both horizontal velocity components when the jump key is pressed and remove the extra forward boost.

## Installation

1. Extract the archive and rename the folder containing `fxmanifest.lua` to `ped_jump`.
2. Place it in `server-data/resources/[local]/`. Check that the manifest is at `ped_jump/fxmanifest.lua`.
3. Add `ensure ped_jump` to `server.cfg`. On a running server, use `refresh` followed by `ensure ped_jump`.
4. Select a dog using your server's model menu. The resource leaves your spawn model unchanged. No framework or ox_lib is required.

## Controls

- Press Space to jump or clear an obstacle. Hold Shift to request a sprint jump.
- Use WASD in water to swim relative to the camera. Shift does not increase swimming speed.
- Run `k9test` in F8 to print the current state and attempt a jump.

## Configuration

Back up `config.lua` before updating. Run `restart ped_jump` after editing it.

- `Enabled`, `AllowClimb` and `Debug` control the resource, obstacle handling and F8 logging.
- `CooldownMs` sets the delay between jumps. The default is 1,200 ms.
- Set `FilterMode` to `whitelist` or `blacklist`. An empty `Models` list allows all models.
- `Dogs` maps models to movement profiles. For a compatible large dog skeleton, add `Config.Dogs['my_dog'] = 'rottweiler'`.
- `Swim.HeadAboveWater` sets head bone clearance in metres. If the bone is missing, the script uses `Swim.Target`. Muzzle height varies by model.

## Compatibility and testing

Profiles cover Shepherds, Huskies, Retrievers, Rottweilers, Chop, Pugs, Poodles, Westies and the optional `dwxunit` model. Models, textures, menus and server files are supplied separately. Test flat jumps, running landings, drops, low ceilings, swimming and shore exits in FiveM. Check head position and paw movement on custom rigs.

## DWX Motion

Install the entire folder including `stream/dwx_k9_motion.ycd`. Put `ensure DWX_K9` before `ensure ped_jump`, restart the server and reconnect. Set `Config.DwxMotion = false` to use stock animations.

The clips animate bones while physics moves the dog. Only `dwxunit` uses custom clips. Other dogs retain their movement profiles. A stock clip is used if loading fails.

- `k9_jump` handles regular and sprint jumps.
- `k9_platform` handles supported elevated landings.
- `k9_drop` handles stepping off a ledge without pressing Space.

[Changelog](CHANGELOG.md)
