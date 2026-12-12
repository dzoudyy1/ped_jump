# Ped Jump 2.0.3 · FiveM K9

Standalone client-side Lua resource for FiveM. Playable dogs can jump from a standstill or a run, clear low obstacles and swim at the surface. Other peds try native jumping or climbing first.

Recover lost vertical motion when the dog stays grounded after takeoff. Check overhead clearance and limit vertical corrections to ascent. Run `k9test` in F8 to report target height, measured peak, assisted frames and clearance. Set `Config.DogJump.RecoverLift = false` to disable the correction.

## Seated jump

Stand still on dry ground as `dwxunit` and type `/k9sitjump`. The dog uses the seated takeoff from clip 01 for 460 ms and springs forward without requiring a target. Leave room in front of the dog. Default height is 0.62 m and forward speed is 1.85 m/s. Normal cooldown and control restrictions apply.

Tune `Config.DogJump.Arc` for height and `Config.DogJump` for fall gravity and seated speed in config.lua. Older configurations use the new height defaults automatically. To customize them, move any previous Height, Sprint and SitHeight values into the Arc table. The gravity multiplier affects the descent of dog jumps only. Walking off a ledge and swimming are unchanged.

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

## Directional jumps

WASD sets the launch direction relative to the camera. DWX crouches briefly before takeoff. Faster runs retain their speed. Without input the dog keeps its current movement. From a standstill this means a vertical jump.

If you kept an older configuration, add `Config.GatherMs = 110` and `Config.BoundSpeed = 3.9` on separate lines. Set the latter to 0 to disable the minimum or 2.5 for shorter jumps. Faster descent reduces airtime and range.

[Changelog](CHANGELOG.md)

## Object interactions

Running increases jump height from 0.72 to 1.04 m. Supported elevated targets can use extra clearance. A standing jump onto a platform uses the target position. In flight, the script measures horizontal movement and can compensate by up to 35% of the initial speed. Correction stops after a collision.

Space selects clips automatically for some beds, sofas, benches, crates and tables. Other surfaces use geometry. You can also choose a clip by number or by its original command alias.

- `/k9obj` lists the options in F8. Use `/k9preview 1` to preview a clip in place.
- Use `/k9obj 1` and press Space facing a mattress within 30 seconds. Seated, lying and upward jumps require a reachable surface. Face the long side of a bench.
- For drops, walk off the edge. For vaults and catches, press Space. These movements can play without a prop.
- Touch, play, step and rest actions play in place. Position the dog first. Use `/k9obj stop` to cancel.

Clips do not spawn props, control vehicles or lock paws to a surface. Results depend on collision geometry and positioning. Enable Debug and check F8 if a movement fails.

## Clip catalog

IDs match the original concept list. The descriptions indicate the intended motion.

| ID | Command alias | Mode | Intended action |
| --- | --- | --- | --- |
| 1 | `postel` | seated | Jump onto a bed from a seated position, tucking the hind paws and landing forepaws first |
| 2 | `postel_leh` | lying | Push up on the forelegs and jump onto a bed from lying down |
| 3 | `gauc` | up | Crouch briefly and jump onto a sofa |
| 4 | `operka` | up | Jump over an armrest and turn on the cushion |
| 5 | `gauc_dolu` | down | Climb down from a sofa forepaws first |
| 6 | `postel_dolu` | down | Land softly on a rug after leaving a bed |
| 7 | `gauc_gauc` | over | Leap between sofas |
| 12 | `prah` | over | Clear a threshold at a slow walk |
| 25 | `obrubnik` | up | Step onto a low curb |
| 26 | `vetev` | over | Lift the front paws over a branch |
| 27 | `kmen` | over | Tuck the hind legs over a log |
| 28 | `latka` | over | Arch the back over a bar |
| 29 | `prikop` | over | Stretch across a ditch |
| 30 | `kruh` | over | Draw the elbows in through a narrow hoop |
| 31 | `okno` | over | Tuck the paws through an open window |
| 32 | `serie` | over | Clear three obstacles with rhythmic steps |
| 33 | `bedna` | up | Hop onto a low crate |
| 34 | `zed` | up | Push off near the base of a low wall |
| 35 | `vysoka_zed` | up | Reach a high edge and push again with the hind legs |
| 36 | `lavicka` | up | Land on a narrow bench and align the paws |
| 37 | `kamen` | up | Regain balance on a rock |
| 39 | `schody` | up | Climb two stairs at a time |
| 40 | `nedosah` | touch | Miss an edge and return to the ground |
| 41 | `ocichat` | touch | Sniff the edge before descending |
| 42 | `schod` | down | Step carefully off a low stair |
| 43 | `plosina_dolu` | down | Drop from a platform with forelegs extended |
| 49 | `kufr` | seated | Jump from a sit into an open trunk on cue |
| 50 | `sedadlo` | up | Jump through a side door onto the rear seat |
| 51 | `box` | rest | Turn and lie down in a travel crate |
| 52 | `kufr_dolu` | down | Wait for a cue and jump out of the trunk |
| 53 | `rampa` | step | Step carefully onto a ramp |
| 54 | `auto` | touch | Place the forepaws against a vehicle during a search |
| 55 | `bariera` | over | Clear a low barrier toward the handler |
| 56 | `stul` | up | Jump onto a worktable and stand still |
| 58 | `molo` | down | Stretch out in a leap from a dock |
| 63 | `breh` | up | Pull onto the bank using the forelegs |
| 66 | `micek` | catch | Leap to catch a ball in the mouth |
| 67 | `frisbee` | catch | Jump sideways after a frisbee |
| 68 | `aport` | over | Land while holding a retrieved item |
| 71 | `hracka` | play | Bounce away from a toy and approach again |
| 76 | `pelech` | rest | Circle before settling on a dog bed |
