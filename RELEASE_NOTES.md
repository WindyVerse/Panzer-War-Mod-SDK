装甲纷争用户模组工程，使用 Unity **2022.3.62f1**。

- 下载 `Panzer-War-Mod-SDK-sdk-*.zip`，完整解压后打开其中的 `UnityProject`。
- ZIP 包含实际 DLL 和全部本地依赖；Git 克隆用户需要安装 Git LFS 并运行 `git lfs pull`。
- 保留载具、地图、瞄具、涂装、贴花等用户示例，SDK 与官方模组工程同步。
- 新增飞机离线仿真 `aero_sim`：在编辑器里改飞行数据做 A/B 对比（极速、爬升、盘旋、失速、滚转、加速），不用进 Play，也不改任何资产。通过 MCP 桥调用，或访问 `http://localhost:19840/aero_sim`。重量字段是 `airframe.mass.modelKg`，单改 `emptyKg` 无效。
- New: `aero_sim`, offline A/B testing of aircraft flight data in the editor (top speed, climb, turn, stall, roll, acceleration) without Play and without writing any asset. Call it through the MCP bridge or at `http://localhost:19840/aero_sim`. The weight field is `airframe.mass.modelKg`; changing `emptyKg` alone has no effect.
- Bf 109 F-2 飞机示例是完整配置：座舱、伤害盒与内部模块、破损、武器和拟真飞行数据，发行流程会构建它的模组包。
- 飞机导入工具（`Packages/Tools/com.windyverse.aircraftimport`，编辑器 DLL 不混淆、附 `.pdb`）和编辑器调试服务器的 MCP 桥（`.mcp.json`，首次在 `Packages/Sdk/com.shanghaiwindy.middlelayer/Tools~/mcp-unity-debug` 运行 `npm ci`）随工程提供，用法见 README 第 5 节。
- The Bf 109 F-2 sample is a complete aircraft (cockpit, hitboxes and modules, breakup, weapons, realistic flight data). The aircraft import tools (editor DLLs, not obfuscated, with `.pdb`) and the MCP bridge to the editor's debug server now ship with the project; see README section 5.
- `SHA256SUMS.txt` 提供下载校验；`release.json` 记录发行提交、SDK 来源与 Unity 版本。
- 升级：删除旧 SDK 文件夹里的 `Packages`，再复制新版 ZIP 里的 `Packages`；`UnityProject` 里是你的模组和设置，保留不动（新版若改动了 `UnityProject` 的文件，对照 ZIP 里的同名文件合并）。不要把 ZIP 直接解压覆盖旧文件夹：新版删除的旧文件会残留，可能导致工程编译失败。
- Upgrade: delete your SDK's `Packages` folder and copy in the one from the new ZIP; keep your `UnityProject` (merge any of its files the release changed). Do not extract the ZIP over the old folder: files the new SDK removed stay behind and can break compilation.
