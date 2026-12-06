# Bf 109 F-2 · 飞机配置示例 / Aircraft configuration sample

## 中文

从 [Sample-Bf109F2_FlightData.asset](Sample-Bf109F2_FlightData.asset) 开始。示例的配置与游戏内置的 Bf 109 F-2 一致：写实飞行数据（同时保留街机参数）、MG 17 与 MG 151 两组武器、完整的伤害盒与内部模块，以及使用游戏座舱着色器的第一人称座舱。机体和座舱各有一份可单独编辑的低模 FBX。示例飞机采用无挂载配置。

| 想学习的内容 | 在 Project 或 Inspector 中打开 | 可以尝试的改动 |
| --- | --- | --- |
| 外观和涂装 | [机体预制体](Art/BF-109F-2.prefab) · [机身底色](Art/Textures/Airframe.png) · [机身材质](Art/Materials/Airframe.mat) | 在底色副本上给一侧翼尖涂色，在预制体中检查方向。材质使用 `VehicleFullPBR`，底色、`Airframe_Mask`（金属度 / 遮蔽 / 光滑度）和 `Airframe_Normal` 三张贴图共用一套 UV。预制体记录了正常外观和备选状态的显隐。 |
| 舵面和起落架 | [气动预制体](BF-109F-2_DynamicsData.prefab) | 展开 **Dynamics**，查看 **Dynamic Reference Manager → Landing Gear** 与左右轮的节点引用。修改一侧放轮时间，重新打包后观察收放顺序。 |
| 写实飞行数据 | [Aircraft Profile](Data/Sample-Bf109F2_Profile.asset) · [Profile.json](Data/Profile.json) | **FlightTextData → Profile** 指向这份档案，它引用 Flight Model、Contact Table、Engine 与 Propeller 四份数据。比较 Engine 的 `powerHp` 与 Propeller 的 `pitchMaxDeg`。写实飞行模式只显示带写实数据的飞机；清空 **Profile** 后，飞机只用 **Causal Data** 中的街机参数。 |
| 武器和弹药 | [FlightTextData](Sample-Bf109F2_FlightTextData.asset) · [弹药](Bullets/) | 在 **Flight Fire Datas** 中查看两组武器的 `firePoints`、射速和弹药组合（`MG17-Assemble`、`MG151-15-Assemble`）。**Flight Module Guid → Gun Guids** 把每门炮绑定到伤害盒中的同名内部模块，模块损坏时对应武器停火。 |
| 伤害盒与内部模块 | [伤害盒预制体](Sample-Bf109F2_VehicleHitBox.prefab) · [网格](Damage/) · [X 光显示](Art/XRayModules.fbx) | 20 个外壳伤害盒覆盖机身、机翼、尾翼与舵面；36 个内部模块包括发动机、飞行员、油箱、散热器、操纵索和弹药。打包时 `Art/XRayModules.fbx` 中的网格按名称绑定到同名模块，用于 X 光视图。机体预制体上的 **Vehicle Damage Visual** 按模块名切换损伤外观并在撞击时分离部件。 |
| 座舱视点和仪表 | [Cockpit Data](Art/Cockpit/BF-109F-2_Cockpit.asset) · [座舱 FBX](Art/Cockpit/BF-109F-2_Cockpit.fbx) · [座舱材质](Art/Cockpit/Materials/) | 座舱材质使用游戏的 `VehicleCockpit` 着色器，带 Mask、Normal 与夜间自发光贴图。在 **Needles And Controls** 找到 `Z_Altimeter1`，查看 `Altitude` 通道、局部旋转轴和曲线。在 **Eye Position** 中将高度增加 0.03，重新打包，在座舱内比较仪表板位置。 |
| 指示灯和座舱遮挡 | 同一份 **Cockpit Data** | 在 **Lamps And Switched Parts** 找到 `Z_GearLGreen1` 的 `GearPosition` 区间。**Airframe Nodes Hidden From Inside** 控制进入座舱后隐藏的机体部件。 |

### 在 Unity 中检查修改

1. 用 Unity **2022.3.62f1** 打开 SDK 的 `UnityProject`。在 **FlightData → Dynamics Data** 中检查气动预制体，在 **Vehicle Hit Box** 中检查伤害盒，在 **Cockpit Data** 中检查座舱绑定。
2. 选中 **Sample-Bf109F2_FlightData**，点击 **打包资源 / Pack Asset**。Unity 根据配置生成外部和座舱两个运行时预制体，并把 X 光网格绑定到内部模块。要继续调整，请编辑表格中列出的源资源。
3. 使用 **试驾载具 / Drive Vehicle In Editor** 进入 SDK 的载具试验场。观察两侧副翼和起落架收放，试射两组武器，切入座舱后检查视点、指针和指示灯。
4. 制作可安装的模组时，在 Build Settings 中选择目标平台，然后选中 [Bf 109 打包流程](../ModManager/BuildPipline-Template-Bf109F2.asset)，点击 **Build Linked Objects to AssetBundle**。再选中[模组包配置](../ModManager/Template-Bf109F2.asset)，点击 **Package Mod Now**。Windows 输出在 `UnityProject/Build/Mod-Package/StandaloneWindows64/Template-Bf109F2/`。

制作自己的飞机时，为新载具和模组设置各自的标识。示例的写实数据与游戏内置的 Bf 109 F-2 相同，用来展示配置结构；你的飞机按自己的机型编写数据，流程见[从零导入一架飞机](https://doc.game.windyverse.net/manual/mod/aircraft-import.html)。

## English

Start from [Sample-Bf109F2_FlightData.asset](Sample-Bf109F2_FlightData.asset). The sample is configured like the Bf 109 F-2 built into the game: realistic flight data (with the arcade parameters kept), two weapon groups (MG 17 and MG 151), the complete hit boxes and internal modules, and a first-person cockpit on the game's cockpit shader. The airframe and the cockpit each have their own low-poly FBX that you can edit. The sample carries no stores.

| What to learn | Open in the Project window or Inspector | Change to try |
| --- | --- | --- |
| Exterior and paint | [Airframe prefab](Art/BF-109F-2.prefab) · [Airframe base color](Art/Textures/Airframe.png) · [Airframe material](Art/Materials/Airframe.mat) | Paint one wing tip on a copy of the base color and check its side in the prefab. The material uses `VehicleFullPBR`; the base color, `Airframe_Mask` (metallic / occlusion / smoothness) and `Airframe_Normal` share one UV layout. The prefab records which alternate meshes start visible. |
| Control surfaces and landing gear | [Dynamics prefab](BF-109F-2_DynamicsData.prefab) | Expand **Dynamics** and follow **Dynamic Reference Manager → Landing Gear** to the wheel nodes. Change the extension time of one side, pack again and watch the order. |
| Realistic flight data | [Aircraft Profile](Data/Sample-Bf109F2_Profile.asset) · [Profile.json](Data/Profile.json) | **FlightTextData → Profile** points at this profile, which references the Flight Model, Contact Table, Engine and Propeller data. Compare `powerHp` on the Engine with `pitchMaxDeg` on the Propeller. Realistic flight lists only aircraft with realistic data; with **Profile** cleared, the aircraft flies on the arcade parameters in **Causal Data** only. |
| Weapons and ammunition | [FlightTextData](Sample-Bf109F2_FlightTextData.asset) · [Ammunition](Bullets/) | In **Flight Fire Datas**, look at the `firePoints`, rate of fire and ammunition assembly (`MG17-Assemble`, `MG151-15-Assemble`) of both groups. **Flight Module Guid → Gun Guids** binds each gun to the internal module of the same name in the hit box; a destroyed module stops its gun. |
| Hit boxes and internal modules | [Hit box prefab](Sample-Bf109F2_VehicleHitBox.prefab) · [Meshes](Damage/) · [X-ray displays](Art/XRayModules.fbx) | 20 shell hit boxes cover the fuselage, wings, tail and control surfaces; 36 internal modules include the engine, pilot, fuel tank, radiators, control cables and ammunition. Pack binds the meshes in `Art/XRayModules.fbx` to the modules of the same name for the X-ray view. **Vehicle Damage Visual** on the airframe prefab switches damage states by module name and separates parts on impact. |
| Cockpit eye point and instruments | [Cockpit Data](Art/Cockpit/BF-109F-2_Cockpit.asset) · [Cockpit FBX](Art/Cockpit/BF-109F-2_Cockpit.fbx) · [Cockpit materials](Art/Cockpit/Materials/) | The cockpit materials use the game's `VehicleCockpit` shader with mask, normal and night emission maps. In **Needles And Controls**, find `Z_Altimeter1` and look at its `Altitude` channel, local rotation axis and curve. Raise **Eye Position** by 0.03, pack again and compare the instrument panel from the cockpit. |
| Lamps and cockpit occlusion | The same **Cockpit Data** | In **Lamps And Switched Parts**, find the `GearPosition` range of `Z_GearLGreen1`. **Airframe Nodes Hidden From Inside** lists the airframe parts hidden in the cockpit view. |

### Checking a change in Unity

1. Open the SDK's `UnityProject` with Unity **2022.3.62f1**. Check the dynamics prefab under **FlightData → Dynamics Data**, the hit boxes under **Vehicle Hit Box** and the cockpit bindings under **Cockpit Data**.
2. Select **Sample-Bf109F2_FlightData** and choose **打包资源 / Pack Asset**. Unity generates the exterior and cockpit runtime prefabs from the configuration and binds the X-ray meshes to the internal modules. To change the result, edit the source assets listed in the table.
3. Choose **试驾载具 / Drive Vehicle In Editor** to enter the SDK's vehicle playground. Watch both ailerons and the landing gear, fire both weapon groups, then switch to the cockpit and check the eye point, needles and lamps.
4. For an installable mod, choose the target platform in Build Settings, select the [Bf 109 build pipeline](../ModManager/BuildPipline-Template-Bf109F2.asset) and choose **Build Linked Objects to AssetBundle**. Then select the [mod package](../ModManager/Template-Bf109F2.asset) and choose **Package Mod Now**. The Windows output is in `UnityProject/Build/Mod-Package/StandaloneWindows64/Template-Bf109F2/`.

Give a new vehicle and mod their own identities when you start your own aircraft. The realistic data equals the Bf 109 F-2 built into the game and is there to show the structure; write the data for your own aircraft type as described in [Importing an aircraft from scratch](https://doc.game.windyverse.net/manual/en/mod/aircraft-import.html).

[Exterior preview](../../../Tutorials/Bf109F2/Exterior.jpg) · [Cockpit preview](../../../Tutorials/Bf109F2/Cockpit.jpg) · [Material sources and mesh measurements](../../../Tutorials/Bf109F2/MaterialSources/source.json)

本示例的低模机体、座舱和简化贴图改编自项目获授权使用的 IL-2 Bf 109 F-2 美术资源，已获准随公开模组 SDK 分发，供模组作者学习飞机配置。
