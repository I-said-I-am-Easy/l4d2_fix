# 修复 Hunter 被虚推秒杀的 BUG

适用于 Left 4 Dead 2 服务端的 SourceMod 修复插件：`l4d2_virtual_shove_guard`（v1.1.0）。

[返回项目首页](../README.md) · [English](../English/)

## 插件列表

| 插件 | 版本 | 状态 | 作用 |
|---|---|---|---|
| [l4d2_virtual_shove_guard](l4d2_virtual_shove_guard/) | 1.1.0 | **推荐 / 最终采用** | 在 `OnShovedBySurvivor` 入口拦截硬直期重复虚推；保留第一次虚推与实推；提供播报信号 forward；无 gamedata / DHook detour。 |
| [（没必要使用）l4d2_hunter_lunge_shove_fix](<../（没必要使用）l4d2_hunter_lunge_shove_fix/>) | 1.0.1 | 技术参考，不推荐 | DHook `OnLungedInto` 去重 + Post latch；需要 gamedata 与 DHook；本包仅验证 Linux gamedata。 |

## BUG 原理（简述）

1. Hunter 落地、`CLunge` 进入 `z_lunge_cooldown`（默认 0.1s）后，实际 `m_isLunging=false`、`m_isAttemptingToPounce=false`，但服务端 `CLunge::IsActive()` 仍返回 `true`，因此 `CTerrorPlayer::IsLunging()` 仍为 `true`；
2. `CTerrorGameMovement::HandleCustomCollision()` 因 `IsLunging()` 为真进入 Hunter 碰撞处理，又因 `attempting=0` 走非扑击分支，每移动 tick 调用 `OnLungedInto → OnShovedByLunge → OnShovedBySurvivor`；
3. `ProcessMovement` 每 tick 清空 `m_pushedPlayers`，128 tick 下 0.1s 内可累计约 12~13 次虚推；
4. `OnShovedBySurvivor` 没有 `IsStaggering()` 早退，持续累加 `m_shoveTimes`；当计数达到 `m_shoveMaxCount`（4~5，`z_exploding_shove_min/max`）时造成 250 `DMG_CLUB`，250 HP 的 Hunter 被直接击杀。

完整原理、源码位置和术语说明见[项目首页 README](../README.md)。

## 为什么常规播报插件不播报

常规 Hunter deadstop / 推停检测通常以 `player_shoved` 事件配合 `m_isAttemptingToPounce != 0`（扑击中/空中）或真实 `CTerrorWeapon::OnHit` 命中为判据；防推插件通常围绕 `ability_lunge`、离地/落地窗口或扑击状态建模。

本 BUG 的虚推发生在 `HandleCustomCollision` 的非扑击分支：`attempting=0`、真实 `m_isLunging=0`，只有 `IsLunging()` 因 cooldown 为真。它虽然仍会发 `player_shoved` 并执行 `OnShovedBySurvivor`，但不满足常规分类器的条件，因此大部分技能检测/播报插件不会播报，常规防推也未必覆盖这个 cooldown 尾部。

`l4d2_virtual_shove_guard` 在 `L4D_OnShovedBySurvivor` 入口处理，不依赖 `attempting` 或 `IsLunging()` 语义；同时提供**信号支持**：

```sourcepawn
forward void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim);
```

播报/检测插件可在收到信号后排队，并通过 `L4D_OnShovedBySurvivor_Post` 确认、`PostHandled` 取消后，再播报一次虚推 deadstop / 计分 / MVP。`All_round_record` v1.8.0+ 已实现该回调；guard 本身不强制任何播报插件，也不硬依赖 AR。

## 最终采用 guard 的原因

- 第一下虚推放行后由引擎进入硬直，后续虚推按 `IsVictimStaggered` 拦截，无法累计到 250；
- 实推/枪托由 `L4D2_OnEntityShoved` 标记并放行；营救放行；
- 不修改 `z_lunge_cooldown`、`IsLunging()`、动画与扑击控制逻辑；
- **无 gamedata、无 DHook detour**，只依赖 Left4DHooks，部署与维护成本最低；
- 参考插件 `l4d2_hunter_lunge_shove_fix` 外部效果几乎一致，但需要 gamedata + DHook，且只验证了 Linux gamedata，因此不推荐生产使用。

## 支持环境

- Left 4 Dead 2 专用服务器（Linux 已验证；Windows 未单独实测）
- SourceMod 1.11+（推荐 1.12+）
- MetaMod:Source 1.11+
- Left4DHooks（**必须**；guard 只使用其 `L4D_OnShovedBySurvivor` / `L4D2_OnEntityShoved` 系列 forward）
- 插件自身不使用 gamedata，也不直接使用 DHooks detour

## 安装

将本目录中的 `l4d2_virtual_shove_guard/left4dead2` 合并到服务器根目录：

```text
left4dead2/addons/sourcemod/plugins/l4d2_virtual_shove_guard.smx
left4dead2/addons/sourcemod/scripting/l4d2_virtual_shove_guard.sp
left4dead2/cfg/sourcemod/l4d2_virtual_shove_guard.cfg
```

详细配置、cvar、信号 API、调试方法见 [插件 README](l4d2_virtual_shove_guard/README.md)。

## License

本修复包随 `l4d2_fix` 仓库采用 **GPL-3.0-or-later**。第三方说明见 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。
