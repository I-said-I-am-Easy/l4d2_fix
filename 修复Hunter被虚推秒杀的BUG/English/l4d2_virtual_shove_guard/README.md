# l4d2_virtual_shove_guard

> Fixes an engine bug where a Hunter landed/in the pounce recovery window is hit by repeated virtual shoves on high-tick servers, accumulating 4–5 shoves and dying to 250 `DMG_CLUB`.

- Plugin: `l4d2_virtual_shove_guard.smx`
- Source: `l4d2_virtual_shove_guard.sp`
- Version: `1.1.0`
- Author: `DeepSeek | Easy`
- Gamedata: **none**
- Dependencies: Left4DHooks (required); no gamedata and no DHook detour used by the plugin itself

## Supported Environment

- Left 4 Dead 2 dedicated server (verified on Linux; Windows uses the same SourceMod/Left4DHooks forwards but was not separately tested in this bundle)
- SourceMod 1.11+ (1.12+ recommended)
- MetaMod:Source 1.11+
- **Left4DHooks**: required
  - Uses `L4D_OnShovedBySurvivor` pre-forward to block/allow shoves.
  - Uses `L4D2_OnEntityShoved` forwards to mark real shoves.
  - Does not rely on Left4DHooks gamedata signatures; prepare Left4DHooks' own runtime dependencies (DHooks/SDKHooks, etc.) according to its installation instructions.

## Installation

Merge this directory's `left4dead2` folder into the server root:

```text
left4dead2/addons/sourcemod/plugins/l4d2_virtual_shove_guard.smx
left4dead2/addons/sourcemod/scripting/l4d2_virtual_shove_guard.sp
left4dead2/cfg/sourcemod/l4d2_virtual_shove_guard.cfg
```

- Make sure Left4DHooks is loaded.
- The config is managed by `AutoExecConfig` at SourceMod's default path `left4dead2/cfg/sourcemod/l4d2_virtual_shove_guard.cfg`; it is generated on first load if missing.
- If your server still has a config under the old `left4dead2/cfg/All_round_cfg/All_round_auto_cfg/Fix/l4d2_virtual_shove_guard.cfg` path, move it to `cfg/sourcemod/` or remove it so the plugin regenerates it at the default path.
- If you do not use that config path, set the cvars via `sm_cvar` instead.
- This plugin has no gamedata, requires no gamedata file, and does not depend on `All_round_record`.

## Console Variables

| cvar | Default | Description |
|---|---|---|
| `l4d2_virtual_shove_guard_enable` | `1` | Plugin master switch (`0`: disabled \| `1`: enabled) |
| `l4d2_virtual_shove_guard_debug` | `0` | Debug logging (`0`: off \| `1`: on) |

## Behavior

### 1. Why repeated virtual shoves must be blocked

After a Hunter lands, `CLunge`'s `z_lunge_cooldown` (default 0.1s) keeps server-side `CTerrorPlayer::IsLunging()` returning `true`, even though actual `m_isLunging` and `m_isAttemptingToPounce` are both `false`.

The non-pounce branch of `CTerrorGameMovement::HandleCustomCollision()` therefore calls, every movement tick:

```text
OnLungedInto → OnShovedByLunge → OnShovedBySurvivor
```

`OnShovedBySurvivor` does not early-out when the victim is already staggered; it keeps appending to `m_shoveTimes`. When the count reaches `m_shoveMaxCount` (4–5), it applies 250 `DMG_CLUB`. At high tick rates (e.g. 128 tick), roughly 12–13 calls fit into the 0.1s cooldown, well above the threshold.

See the [project README](../../README.md) for the full engine mechanism.

### 2. Allow the first shove, block repeated shoves

In `L4D_OnShovedBySurvivor`, the plugin:

1. **Real-shove detection**  
   If `L4D2_OnEntityShoved` has marked the target as a real shove, return `Plugin_Continue` immediately. Real shoves include:
   - a survivor M2/weapon-bash hit;
   - rescue shoves on a pinned/ridden survivor (`L4D2_OnEntityShoved`'s entity may be the survivor; the plugin maps it to the corresponding Hunter/Jockey).

2. **Stagger check**  
   If the victim is currently staggered, return `Plugin_Handled`:
   - grounded stagger: `m_staggerTimer` is active and not expired;
   - airborne queued stagger: target is off the ground, `m_staggerDist > 0`, and `m_staggerTimer` has not started yet.

3. **Otherwise allow**  
   The first virtual shove reaches the engine's `OnShovedBySurvivor` and applies native stagger. The plugin also raises its notification forward (see below).

### 3. No fabricated time window

The guard does not block based on a "N seconds after any shove" window; it reads the engine's current stagger state. As soon as `CancelStagger` clears the stagger (falling off a ledge, etc.), the guard allows the next legitimate shove immediately.

### 4. What is not changed

- `z_lunge_cooldown` is not modified.
- `IsLunging()` / `IsActive()` semantics are not modified.
- Normal pounces, damage, animations, and stagger durations are not modified.
- The queued-pounce (`UpdatePounce`) control flow is untouched.
- Only virtual shoves during stagger are blocked; real shoves, weapon bashes, and rescues pass.

## Signal API (Global Forward)

v1.1.0 adds a notification-only global forward. It does not change any blocking/allowing decision:

```sourcepawn
forward void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim);
```

### Trigger conditions

- `l4d2_virtual_shove_guard_enable=1`;
- `attacker` is a survivor and `victim` is a Hunter or Jockey;
- the shove is not real (no real-shove marker);
- `victim` is not currently staggered;
- fires before the guard returns `Plugin_Continue` and before the engine executes `OnShovedBySurvivor`.

It does **not** fire for:

- blocked (`BLOCK`) repeated virtual shoves;
- real shoves, weapon bashes, or rescues;
- a disabled guard;
- targets other than Hunter/Jockey.

### Why the signal is needed

The bug's virtual shove comes from the **non-pounce collision branch** of `CTerrorGameMovement::HandleCustomCollision`:

- `m_isAttemptingToPounce=0`
- actual `m_isLunging=0`
- `IsLunging()=1` only because of the cooldown

It still fires `player_shoved` and reaches `OnShovedBySurvivor`, but it does not satisfy the normal Hunter deadstop conditions (`attempting=1` / airborne pounce). Most skill-detection and broadcast plugins therefore do not announce it.

The guard's forward gives broadcast/detection plugins an explicit "this virtual shove was allowed" signal, without each plugin having to reverse-engineer the cooldown state.

### Consumers must confirm with Post / PostHandled

The forward means the guard allowed the shove; it does not guarantee that no other anti-shove plugin will block it afterwards. Consumers should:

```sourcepawn
// 1. On the signal: queue, do not announce immediately.
public void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim)
{
    // record pending deadstop (attacker, victim)
}

// 2. Confirm only after the engine actually executed OnShovedBySurvivor.
public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
    // confirm pending: announce / score / MVP once
}

// 3. Cancel if another anti-shove plugin blocked it.
public void L4D_OnShovedBySurvivor_PostHandled(int client, int victim, const float vecDir[3])
{
    // cancel pending
}
```

`All_round_record` v1.8.0+ already implements this callback:

- receives the signal;
- filters for a living Hunter with `m_isAttemptingToPounce == 0` and `m_pounceVictim <= 0`;
- after `Post`, announces/scores/MVPs one deadstop;
- cancels on `PostHandled`.

Other broadcast plugins can subscribe to the same forward and follow the same pattern. The guard does not depend on AR and does not force or modify other broadcast plugins.

## Debugging and Verification

```text
sm_cvar l4d2_virtual_shove_guard_debug 1
```

Reproduction: high-tick server, Hunter long-range pounce/landing, survivor holding shove while facing the Hunter.

Expected log:

```text
[VSGuard] ALLOW virtual shove | attacker=Easy(1) victim=Hunter(2) class=Hunter | health=250 attempting=0 | reason=not_staggered | staggerRemain=... staggerDist=0.0
[VSGuard] BLOCK virtual shove | attacker=Easy(1) victim=Hunter(2) class=Hunter | health=250 attempting=0 | reason=stagger | staggerRemain=... staggerDist=...
[VSGuard] BLOCK virtual shove | ...
```

- The first virtual shove is `ALLOW`ed and staggers the Hunter.
- Subsequent virtual shoves are `BLOCK`ed and cannot accumulate 250 damage.
- Real shoves/bashes/rescues should log `REAL-ALLOW real shove`.
- With AR v1.8.0+, the same scenario should announce one virtual deadstop.

> If `（没必要使用）l4d2_hunter_lunge_shove_fix` is also loaded, repeated shoves are skipped before reaching the guard, so the guard log shows a single `ALLOW` and no `BLOCK` lines. This is expected and demonstrates how closely the reference plugin overlaps with the guard's observable effect.

## Known Boundaries

1. The first virtual shove is still allowed: this preserves native stagger and the signal. The goal is to prevent repeated shoves from accumulating to 250, not to forbid the first shove.
2. Blocking relies on the engine establishing stagger after the first virtual shove. If the first shove does not stagger the target (special state or a future engine change), the guard will not invent a block for later calls.
3. The plugin does not handle the repeated `TryOtherPlayerMove` pushes inside `HandleCustomCollision` before `OnLungedInto`; those do not cause 250 damage or duplicate announcements.
4. Real-shove marking has a 0.25s protection window (normally cleared immediately by `L4D2_OnEntityShoved_Post` / `PostHandled`) to avoid same-frame misclassification of a real shove as virtual.
5. The plugin does not modify `z_lunge_cooldown`; lowering that cvar affects attack lockout, animation, collision, and other semantics, and does not cover every path. It is not a safe fix for this bug.

## Compilation

```text
spcomp64.exe left4dead2/addons/sourcemod/scripting/l4d2_virtual_shove_guard.sp -i left4dead2/addons/sourcemod/scripting/include -o left4dead2/addons/sourcemod/plugins/l4d2_virtual_shove_guard.smx
```

Requires the standard SourceMod includes plus `<sdktools>` and `<left4dhooks>`.

## License

This plugin is distributed under the repository's **GPL-3.0-or-later** license; see [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).
