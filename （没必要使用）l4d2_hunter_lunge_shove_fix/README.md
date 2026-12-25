# （没必要使用）l4d2_hunter_lunge_shove_fix

> **技术参考实现，不推荐生产使用。**  
> 最终推荐方案是 [l4d2_virtual_shove_guard](../简体中文版/l4d2_virtual_shove_guard/README.md)：效果几乎一致，但不需要 gamedata 和 DHook detour。

- 插件：`l4d2_hunter_lunge_shove_fix.smx`
- 源码：`l4d2_hunter_lunge_shove_fix.sp`
- gamedata：`l4d2_hunter_lunge_shove_fix.txt`
- 版本：`1.0.1`
- 作者：`DeepSeek Harness`
- 依赖：DHooks、Left4DHooks、本插件 gamedata
- **平台验证：本包只验证了 Linux gamedata；Windows 签名未在该插件上单独验证，请勿直接用于 Windows 生产服务器。**

## 这个插件试图修复什么

本插件与 `l4d2_virtual_shove_guard` 针对同一个引擎 BUG：

Hunter 落地后 `CLunge` 的 `z_lunge_cooldown`（默认 0.1s）仍让服务端 `IsLunging()` 返回 `true`，即使实际 `m_isLunging=0`、`m_isAttemptingToPounce=0`。于是 `CTerrorGameMovement::HandleCustomCollision()` 的非扑击碰撞分支在每个移动 tick 调用：

```text
OnLungedInto → OnShovedByLunge → OnShovedBySurvivor
```

高 tick 下 0.1s 内可产生约 12~13 次虚推；`OnShovedBySurvivor` 持续累计 `m_shoveTimes`，达到 `m_shoveMaxCount`（4~5）时造成 250 `DMG_CLUB`，秒杀 Hunter。

完整原理见[项目首页 README](../README.md)。

## 它的修复方式

### 1. DHook pre-detour `CTerrorPlayer::OnLungedInto`

`OnLungedInto` 是非扑击碰撞路径的公共入口：

- 当 `m_isAttemptingToPounce=1`：属于排队扑击/扑击路径，始终放行并清空周期 latch；
- 当 `m_isAttemptingToPounce=0`：允许本周期第一条调用通过，后续重复调用直接 `MRES_Supercede`。

### 2. 用 Post 回调确认“一次 shove 真正发生”

插件不会在 `OnLungedInto` 预判时就提前消耗第一次机会，而是在 Left4DHooks 的：

```sourcepawn
public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
```

确认引擎实际执行了 shove 后，给该 Hunter 设置 latch：

- 如果第一次 `OnLungedInto` 时生还者尚未出推/不在 FOV，不会提前上锁；
- 第一次虚推实际执行后上锁；
- 同周期后续重复 `OnLungedInto` 在进入 `OnShovedByLunge` 之前就被跳过，因此：
  - 不重复触发 `player_shoved`；
  - 不重复累计 `m_shoveTimes`；
  - 不触发 250。

### 3. Latch 复位

- `ability_use(ability_lunge)` 新一轮 lunge/pounce；
- `round_start` / `round_end` / `map_transition`；
- `player_spawn` / `player_death`；
- 断线 / 地图开始；
- 1.0 秒兜底窗口。

### 4. 排队扑击安全

- `attempting=1` 的 `OnLungedInto` 始终放行；
- `UpdatePounce` 直接调用的 `OnShovedByLunge` 不经过本插件 detour；
- 因此排队扑击的反击虚推仍会设置硬直，`UpdatePounce` 不会误调 `OnPouncedOnSurvivor`，不会引入“Hunter 直接控制生还者”的回归。

## 实际日志

测试中观察到：

```text
[LungeShoveFix] ALLOW attempting | hunter=Hunter(2) actualLunge=1
[LungeShoveFix] ALLOW first | hunter=Hunter(2) attempting=0 actualLunge=0 age=0.00
[LungeShoveFix] latch set | hunter=Hunter(2) shover=Easy(1)
[LungeShoveFix] SKIP duplicate | hunter=Hunter(2) attempting=0 actualLunge=0 age=0.01
[LungeShoveFix] SKIP duplicate | hunter=Hunter(2) attempting=0 actualLunge=0 age=0.02
...
```

这说明去重已经生效：第一条允许，后续重复在 `OnLungedInto` 阶段被跳过。

但日志也确认了关键事实：

```text
attempting=0 actualLunge=0
```

第一条虚推仍然是 **cooldown 尾部的非扑击虚推**，并不是常规 `attempting=1` 扑击虚推。它没有让这个事件变成“常规播报插件能自动识别”的路径。

## 为什么没必要使用

### 1. 外部效果与 guard 几乎没差

`l4d2_virtual_shove_guard` 已经从 Shove 入口实现了完全相同的可观察结果：

| 行为 | guard | l4d2_hunter_lunge_shove_fix |
|---|---|---|
| 第一条虚推正常执行 | ✅ | ✅ |
| 第一条虚推产生硬直 | ✅（引擎执行） | ✅（引擎执行） |
| 后续重复虚推被阻止 | ✅（`IsVictimStaggered` 时 `Plugin_Handled`） | ✅（`OnLungedInto` 阶段 `MRES_Supercede`） |
| 不触发 250 | ✅ | ✅ |
| 实推/枪托/营救放行 | ✅ | ✅（本插件不拦 shove，只去重 `OnLungedInto`） |
| 给播报插件提供信号 | ✅（guard forward） | ❌（仍需 guard 或播报端另行适配） |
| 排队扑击反击/控制链不受影响 | ✅ | ✅ |
| 需要 gamedata | ❌ | ✅ |
| 需要 DHook detour | ❌ | ✅ |
| gamedata 平台验证 | 无 gamedata | 本包仅 Linux |

本插件唯一的额外收益是：

- 重复虚推不会被引擎进入 `OnShovedByLunge`，因此不会重复发 `player_shoved` / `lunge_shove` 事件；
- guard 日志不会再刷 `BLOCK`；
- 去重不依赖“首次虚推是否已建立硬直”。

但这些收益不足以抵消额外维护成本，而且外部结果（一次正常虚推、一次硬直、无 250、仍需信号检测）与 guard 一致。

### 2. 需要 gamedata 和更复杂的 DHook

guard 只使用 Left4DHooks 的高级 forward：

- `L4D_OnShovedBySurvivor` / `L4D_OnShovedBySurvivor_Post` / `PostHandled`
- `L4D2_OnEntityShoved`

不需要任何引擎函数地址或签名，也不需要直接操作引擎函数调用。

本插件需要：

- 为 `CTerrorPlayer::OnLungedInto` 维护 gamedata 签名；
- 通过 DHooks pre-detour 拦截一个服务端内部函数；
- 在 `OnLungedInto` 与 `L4D_OnShovedBySurvivor_Post` 之间维护跨回调的 latch 状态机；
- 处理“通过 SDKCall 调用被 detour 的函数”带来的边界情况。

例如，`All_round_record` 的 `CLunge::HandleCustomCollision` detour 会通过 `SDKCall` 再次调用 `OnLungedInto`。在这种路径下，DHooks 传入的 `hParams` / `hReturn` 可能是 `INVALID_HANDLE(0)`；v1.0.0 在 pre 回调中访问 `hParams.IsNull(1)` 时触发过：

```text
[SM] Exception reported: Invalid Handle 0
[SM] Call stack trace:
[SM]   [0] DHookParam.IsNull
[SM]   [1] l4d2_hunter_lunge_shove_fix.sp::OnLungedInto_Pre
[SM]   [3] SDKCall
[SM]   [4] All_round_record.sp::DA_DTR_CLunge_HandleCustomCollision
```

v1.0.1 通过完全不访问 pre 的 `hParams` / `hReturn`、且 skip 时不给 void 函数写返回值规避了该问题；但这说明额外的 detour 会引入更多的交互面和失效模式，也增加了排错成本。

另外，gamedata 绑定到具体服务端二进制的函数布局/签名；游戏更新或跨平台部署时需要重新验证，否则 `DynamicDetour.FromConf` 或 `Enable` 失败会导致插件 `SetFailState` 无法加载。guard 没有这类风险。

### 3. 本包只验证了 Linux gamedata

- 本包附带的 `l4d2_hunter_lunge_shove_fix.txt` **只验证了 Linux 签名**；
- Windows 签名未在该插件上单独验证，不应直接用于 Windows 生产服务器；
- guard 没有 gamedata，不存在这个问题。

### 4. 它仍然没有把 BUG 虚推变成“常规可播报虚推”

如日志所示，第一条虚推依然是 `attempting=0 / actualLunge=0`。这个插件的定位是**去重**，并没有把事件变成 `attempting=1` 的常规 Hunter deadstop；它仍依赖 guard 的 forward，或播报插件自行识别 cooldown 虚推。

因此它也无法替代 guard 的信号支持；如果目的是让播报插件播报，仍然需要 guard + 播报端适配。

## 结论

**生产环境请使用 `l4d2_virtual_shove_guard`。**

本插件仅在以下情况有参考价值：

- 研究 `OnLungedInto` 路径和 cooldown 尾部虚推的行为；
- 确实需要消除重复 `player_shoved` / `lunge_shove` 事件，并愿意承担 gamedata + DHook 的维护成本；
- 在 Linux 测试环境对比两种实现。

若决定测试本插件：

- 可与 guard 同时加载（本插件先去重，guard 只看到第一条 `ALLOW`，不再刷 `BLOCK`）；
- 不要替代 guard 的播报信号职责；
- 不要用于 Windows 生产服务器（gamedata 未验证）。

## 安装（仅测试/研究）

将本目录中的 `left4dead2` 合并到服务器根目录：

```text
left4dead2/addons/sourcemod/plugins/l4d2_hunter_lunge_shove_fix.smx
left4dead2/addons/sourcemod/scripting/l4d2_hunter_lunge_shove_fix.sp
left4dead2/addons/sourcemod/gamedata/l4d2_hunter_lunge_shove_fix.txt
left4dead2/cfg/sourcemod/l4d2_hunter_lunge_shove_fix.cfg
```

- 需要 DHooks 与 Left4DHooks；
- 仅 Linux gamedata 已验证；
- cvar：
  - `l4d2_hunter_lunge_shove_fix_enable`（默认 `1`）
  - `l4d2_hunter_lunge_shove_fix_debug`（默认 `0`）
  - `l4d2_hunter_lunge_shove_fix_version`（版本号）
- 配置文件由 `AutoExecConfig` 管理，使用 SourceMod 默认路径 `left4dead2/cfg/sourcemod/l4d2_hunter_lunge_shove_fix.cfg`；如果服务器仍有旧路径 `cfg/All_round_cfg/All_round_auto_cfg/Fix/` 下的配置，请移动或删除。

## 目录内容

```text
（没必要使用）l4d2_hunter_lunge_shove_fix/
├── README.md
└── left4dead2/
    ├── addons/sourcemod/
    │   ├── plugins/l4d2_hunter_lunge_shove_fix.smx
    │   ├── scripting/l4d2_hunter_lunge_shove_fix.sp
    │   └── gamedata/l4d2_hunter_lunge_shove_fix.txt
    └── cfg/sourcemod/l4d2_hunter_lunge_shove_fix.cfg
```

## English Summary

`l4d2_hunter_lunge_shove_fix` is a reference implementation that deduplicates repeated `OnLungedInto` calls with a DHook pre-detour and a Post-confirmed latch. It works, but it is **not recommended**:

- Its observable result is essentially the same as `l4d2_virtual_shove_guard` (first virtual shove allowed, repeats blocked, no 250 damage).
- It requires custom gamedata and a DHook detour for `CTerrorPlayer::OnLungedInto`, while the guard only uses Left4DHooks forwards.
- Only Linux gamedata was verified in this bundle; Windows is unverified.
- The first shove still has `attempting=0 / actualLunge=0`; it does not become a conventional pounce/deadstop event and still relies on the guard's signal for broadcast integration.
- The extra detour adds interaction and failure modes (e.g. DHooks callbacks invoked through `All_round_record`'s `SDKCall` had invalid `hParams` handles, fixed in v1.0.1).

Use `l4d2_virtual_shove_guard` for production.

## License

本插件随仓库采用 **GPL-3.0-or-later**；第三方说明见 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。
