/**
 * l4d2_hunter_lunge_shove_fix.sp  (v1.0.1)
 *
 * 目的：修复 Hunter 落地/CLunge 冷却期（IsLunging() 仍为 true，但实际已不在 lunge/pounce）
 *       被高 tick 反复灌入虚推，最终累计 4~5 次 shove 触发 250 秒杀的引擎 BUG。
 *
 * 设计原则：
 *   - 不修改 z_lunge_cooldown，不修改引擎 IsLunging()/IsActive() 语义；
 *   - 不拦截/不删除第一次虚推：让 BUG 场景表现为一次普通的虚推
 *     （正常经过 player_shoved → OnShovedByLunge → OnShovedBySurvivor，产生一次硬直）；
 *   - 同一次 lunge/cooldown 周期内，第一次虚推实际生效后，后续重复的 OnLungedInto 直接跳过，
 *     不再重复触发 player_shoved、不再重复累计 m_shoveTimes、不触发 250；
 *   - 排队扑击（m_isAttemptingToPounce）路径完全放行；UpdatePounce 直接调用的
 *     OnShovedByLunge 不受影响，反击虚推/阻止控制链保持原样；
 *   - 只处理 Hunter，不影响 Jockey、实推、枪托、营救。
 *
 * 实现：
 *   1. DHook pre-detour CTerrorPlayer::OnLungedInto；
 *   2. 通过 Left4DHooks L4D_OnShovedBySurvivor_Post 确认“一次 Hunter shove 实际发生”后，
 *      给该 Hunter 上本周期 latch；
 *   3. latch 有效期内，后续非 attempting 的 OnLungedInto 直接 MRES_Supercede；
 *   4. 新一轮 lunge（ability_use）、重生/死亡/回合切换/断线、或超出兜底窗口时清空 latch。
 *
 * 与 l4d2_virtual_shove_guard 配合：
 *   - 第一条虚推仍会到达 guard 的 L4D_OnShovedBySurvivor：
 *     guard 调试日志应只出现一次 ALLOW virtual shove；
 *   - 后续每 tick 重复的 OnLungedInto 在本插件已被跳过，因此不会再到 guard，
 *     不应再出现连续的 BLOCK virtual shove；
 *   - AR 的虚推 deadstop 检测仍由 guard 的放行 forward 触发一次。
 *
 * 依赖：
 *   - DHooks（DynamicDetour，加载 gamedata/l4d2_hunter_lunge_shove_fix.txt）；
 *   - Left4DHooks（只用 L4D_OnShovedBySurvivor_Post 回调）；
 *   - 无 gamedata 时插件会 SetFailState，避免静默失效。
 *
 * 说明：
 *   - 本插件仅修复 OnLungedInto 这一条“非扑击碰撞”重复虚推路径；
 *     不改变 engine HandleCustomCollision 的推挤，不改变已有 guard/AR 行为；
 *   - 本轮仅编译到工作区，未部署服务器。
 *
 * v1.0.1 修复：
 *   - All_round_record 的 CLunge detour 会通过 SDKCall 调用
 *     CTerrorPlayer::OnLungedInto；此时 DHooks 传入的 hParams/hReturn 可能为
 *     INVALID_HANDLE(0)。v1.0.0 在 pre 中访问 hParams.IsNull(1) 会报
 *     "Invalid Handle 0"。
 *   - 去重判定只依赖 Hunter 自身状态与 Post 回调，不需要读取 pre 的 hParams；
 *     skip 时对 void 函数也不读取/写入 hReturn。这样 SDKCall 路径可安全放行。
 */

#pragma semicolon 1
#pragma tabsize 4
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <dhooks>
#include <left4dhooks>

#define PLUGIN_VERSION "1.0.1"

// 同一 lunge/cooldown 周期内，latch 的兜底有效期（正常情况下由 ability_use/事件复位）。
// 默认 z_lunge_cooldown=0.1，1.0 足以覆盖整段异常重复窗口。
#define LATCH_WINDOW 1.0

ConVar g_hEnable;
ConVar g_hDebug;

DynamicDetour g_hDetour;
bool g_bHookReady;

// 按 Hunter client 索引：
// g_bShoveLatched = 本周期已有一次虚推/推击实际发生（Post 确认）
bool  g_bShoveLatched[MAXPLAYERS + 1];
float g_fShoveLatchedAt[MAXPLAYERS + 1];

public Plugin myinfo =
{
    name        = "l4d2_hunter_lunge_shove_fix",
    author      = "DeepSeek Harness",
    description = "去重 Hunter 落地/冷却期重复虚推：保留第一次正常虚推，阻止后续数据累积",
    version     = PLUGIN_VERSION,
    url         = "https://xiaolinRM.com"
};

public void OnPluginStart()
{
    g_hEnable = CreateConVar(
        "l4d2_hunter_lunge_shove_fix_enable", "1",
        "=== 启用 Hunter 落地/冷却期重复虚推去重（0：禁用 | 1：启用） === ",
        FCVAR_NONE, true, 0.0, true, 1.0);
    g_hDebug = CreateConVar(
        "l4d2_hunter_lunge_shove_fix_debug", "0",
        "=== 输出去重调试日志到服务端控制台（0：关闭 | 1：开启） === ",
        FCVAR_NONE, true, 0.0, true, 1.0);
    CreateConVar(
        "l4d2_hunter_lunge_shove_fix_version", PLUGIN_VERSION,
        "l4d2_hunter_lunge_shove_fix 版本号.",
        FCVAR_NOTIFY | FCVAR_DONTRECORD);

    AutoExecConfig(true, "l4d2_hunter_lunge_shove_fix");

    HookEvent("ability_use", Event_AbilityUse, EventHookMode_Post);
    HookEvent("round_start", Event_RoundReset, EventHookMode_PostNoCopy);
    HookEvent("round_end", Event_RoundReset, EventHookMode_PostNoCopy);
    HookEvent("map_transition", Event_RoundReset, EventHookMode_PostNoCopy);
    HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
    HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);

    LoadDetour();
}

public void OnMapStart()
{
    ResetAllState();
}

public void OnClientDisconnect(int client)
{
    ClearClient(client);
}

void LoadDetour()
{
    g_bHookReady = false;

    GameData hData = new GameData("l4d2_hunter_lunge_shove_fix");
    if (!hData)
    {
        SetFailState("Missing gamedata: l4d2_hunter_lunge_shove_fix.txt");
    }

    g_hDetour = DynamicDetour.FromConf(hData, "CTerrorPlayer::OnLungedInto");
    if (!g_hDetour || !g_hDetour.Enable(Hook_Pre, OnLungedInto_Pre))
    {
        delete hData;
        SetFailState("Failed to enable detour CTerrorPlayer::OnLungedInto");
    }

    delete hData;
    g_bHookReady = true;
}

// ============================================================================
// 状态/事件
// ============================================================================

void ClearClient(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_bShoveLatched[client] = false;
    g_fShoveLatchedAt[client] = 0.0;
}

void ResetAllState()
{
    for (int i = 0; i <= MaxClients; i++)
    {
        ClearClient(i);
    }
}

void Event_AbilityUse(Event event, const char[] name, bool dontBroadcast)
{
    char ability[64];
    event.GetString("ability", ability, sizeof(ability));

    if (strcmp(ability, "ability_lunge", false) != 0)
        return;

    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client < 1 || client > MaxClients)
        return;

    // 新一轮 lunge/pounce 开始：清空上一周期 latch。
    ClearClient(client);
}

void Event_RoundReset(Event event, const char[] name, bool dontBroadcast)
{
    ResetAllState();
}

void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    ClearClient(GetClientOfUserId(event.GetInt("userid")));
}

void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    ClearClient(GetClientOfUserId(event.GetInt("userid")));
}

// ============================================================================
// Left4DHooks：引擎实际执行完 Hunter shove 后，给该 Hunter 上 latch
// ============================================================================
// 只有引擎真正执行了 OnShovedBySurvivor 才会到 Post（被 guard 等拦截时走 PostHandled）。
// 第一次虚推正常执行后在这里上锁；后续重复 OnLungedInto 才会被跳过。
public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
    if (!g_hEnable.BoolValue || !g_bHookReady)
        return;

    if (client < 1 || client > MaxClients || victim < 1 || victim > MaxClients)
        return;
    if (!IsClientInGame(victim) || !IsPlayerAlive(victim) || GetClientTeam(victim) != 3)
        return;
    if (GetEntProp(victim, Prop_Send, "m_zombieClass") != 3)
        return;
    if (GetEntPropEnt(victim, Prop_Send, "m_pounceVictim") > 0)
        return;

    g_bShoveLatched[victim] = true;
    g_fShoveLatchedAt[victim] = GetGameTime();

    if (g_hDebug.BoolValue)
    {
        PrintToServer(
            "[LungeShoveFix] latch set | hunter=%N(%d) shover=%N(%d)",
            victim, victim, client, client);
    }
}

// ============================================================================
// DHook：CTerrorPlayer::OnLungedInto pre
// ============================================================================
// 正常放行所有 attempting=1 的排队扑击路径和第一条非 attempting 虚推；
// 仅当一个周期内已经有实际 shove 发生（latch）时，跳过后续重复 OnLungedInto。
//
// 注意：AR 的 CLunge detour 会通过 SDKCall 调用本函数；该路径下 DHooks 传入的
// hParams/hReturn 可能是 INVALID_HANDLE(0)，因此这里绝不访问它们，只读取 hunter。
MRESReturn OnLungedInto_Pre(int hunter, DHookReturn hReturn, DHookParam hParams)
{
    if (!g_bHookReady || !g_hEnable.BoolValue)
        return MRES_Ignored;

    if (hunter < 1 || hunter > MaxClients)
        return MRES_Ignored;
    if (!IsClientInGame(hunter) || !IsPlayerAlive(hunter) || GetClientTeam(hunter) != 3)
        return MRES_Ignored;
    if (GetEntProp(hunter, Prop_Send, "m_zombieClass") != 3)
        return MRES_Ignored;

    bool attempting = GetEntProp(hunter, Prop_Send, "m_isAttemptingToPounce") != 0;
    float now = GetGameTime();
    int actualLunge = ReadActualLunge(hunter);

    // 排队扑击路径：始终放行，并清空上一周期 latch。
    if (attempting)
    {
        g_bShoveLatched[hunter] = false;
        g_fShoveLatchedAt[hunter] = 0.0;

        if (g_hDebug.BoolValue)
        {
            PrintToServer(
                "[LungeShoveFix] ALLOW attempting | hunter=%N(%d) actualLunge=%d",
                hunter, hunter, actualLunge);
        }
        return MRES_Ignored;
    }

    float age = (g_fShoveLatchedAt[hunter] > 0.0) ? (now - g_fShoveLatchedAt[hunter]) : 0.0;

    // 本周期已经发生过一次实际 shove：跳过后续重复 OnLungedInto。
    if (g_bShoveLatched[hunter] && age >= 0.0 && age <= LATCH_WINDOW)
    {
        if (g_hDebug.BoolValue)
        {
            PrintToServer(
                "[LungeShoveFix] SKIP duplicate | hunter=%N(%d) attempting=0 actualLunge=%d age=%.2f",
                hunter, hunter, actualLunge, age);
        }

        // void 函数，无需设置 hReturn；SDKCall 路径下 hReturn 可能是无效句柄。
        return MRES_Supercede;
    }

    // 第一条（或 latch 已过期的）非 attempting 调用：放行，由引擎正常执行。
    // latch 不在这里设置，而是在 OnShovedBySurvivor_Post 确认 shove 实际发生后设置，
    // 避免“存活者尚未出推/未命中”时提前消耗第一次机会。
    if (g_hDebug.BoolValue)
    {
        PrintToServer(
            "[LungeShoveFix] ALLOW first | hunter=%N(%d) attempting=0 actualLunge=%d age=%.2f",
            hunter, hunter, actualLunge, age);
    }

    return MRES_Ignored;
}

// 仅用于调试日志：读取技能实体上的实际 m_isLunging。
// 返回 1=真实 lunge，0=仅 cooldown/未 lunge，-1=无法读取。
int ReadActualLunge(int hunter)
{
    int ability = GetEntPropEnt(hunter, Prop_Send, "m_customAbility");
    if (ability <= 0 || !IsValidEntity(ability))
        return -1;

    if (!HasEntProp(ability, Prop_Send, "m_isLunging"))
        return -1;

    return GetEntProp(ability, Prop_Send, "m_isLunging") ? 1 : 0;
}
