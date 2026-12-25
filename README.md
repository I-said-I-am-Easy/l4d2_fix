# l4d2_fix

**Left 4 Dead 2 SourcePawn 修复插件合集 / SourcePawn fix plugins for Left 4 Dead 2**

[简体中文](#简体中文) · [English](#english)

---

## 简体中文

本仓库是面向 Left 4 Dead 2 专用服务器的 **SourcePawn** 修复插件合集。每个修复以独立子目录维护，包含自己的 `left4dead2` 部署结构、源码、编译产物、配置模板、文档和必要的 gamedata；后续新增修复按同一结构追加即可，不需要改动已有修复。

### 修复插件

| 修复包 | 版本 / 状态 | 说明 |
|---|---|---|
| [修复 Hunter 被虚推秒杀的 BUG](<修复Hunter被虚推秒杀的BUG/>) | 1.1.0 / 推荐 | `l4d2_virtual_shove_guard`：修复高 tick 下 Hunter 落地/CLunge 冷却期重复虚推导致 250 秒杀；不需要 gamedata；提供播报信号 forward。 |

> 每个修复目录下的 `README.md` 提供该修复的完整原理、安装、配置、信号 API 与已知边界。

### 目录约定

```text
l4d2_fix/
├── README.md
├── LICENSE
├── THIRD_PARTY_NOTICES.md
├── .gitattributes
└── <修复名称>/
    ├── README.md
    ├── LICENSE
    ├── THIRD_PARTY_NOTICES.md
    ├── English/
    ├── 简体中文版/
    └── （可选参考实现或附加目录）...
```

- 每个修复独立、自包含，可单独将其 `left4dead2` 目录合并到服务器根目录；
- 源码语言为 **SourcePawn**（`.sp` / `.inc`）；
- 新修复沿用相同结构，并在上面的插件表中登记；
- 仓库不强制各修复共享依赖或框架。

### 支持环境

- Left 4 Dead 2 专用服务器
- SourceMod 1.11+（推荐 1.12+）
- MetaMod:Source 1.11+
- 各修复的额外依赖（如 Left4DHooks、DHooks、gamedata 等）以其自身 README 为准

### License

本仓库采用 **GPL-3.0-or-later**。SourceMod 插件组件按 GPLv3 兼容衍生作品处理；第三方说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## English

This repository is a collection of **SourcePawn** fix plugins for Left 4 Dead 2 dedicated servers. Each fix lives in its own self-contained subdirectory with its `left4dead2` deployment tree, source, compiled plugin, config template, documentation, and any required gamedata.

### Fix packages

| Package | Version / status | Description |
|---|---|---|
| [Hunter Virtual-Shove 250 Damage Fix](<修复Hunter被虚推秒杀的BUG/>) | 1.1.0 / recommended | `l4d2_virtual_shove_guard`: fixes the high-tick Hunter landing/CLunge cooldown repeated virtual-shove 250 damage bug; no gamedata; exposes a broadcast signal forward. |

### Repository conventions

```text
l4d2_fix/
├── README.md
├── LICENSE
├── THIRD_PARTY_NOTICES.md
├── .gitattributes
└── <fix-name>/
    ├── README.md
    ├── LICENSE
    ├── THIRD_PARTY_NOTICES.md
    ├── English/
    ├── 简体中文版/
    └── (optional reference implementation or extra folders)...
```

- Each fix is independent and self-contained; its `left4dead2` folder can be merged into a server root on its own.
- Plugin source is **SourcePawn** (`.sp` / `.inc`).
- New fixes follow the same package layout and are listed in the table above.
- No shared framework or dependency bundle is imposed on fixes.

### Requirements

- Left 4 Dead 2 dedicated server
- SourceMod 1.11+ (1.12+ recommended)
- MetaMod:Source 1.11+
- Additional dependencies (Left4DHooks, DHooks, gamedata, etc.) are documented in each fix's README.

### License

This repository is licensed under **GPL-3.0-or-later**. SourceMod plugin components are treated as GPLv3-compatible derivative works; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
